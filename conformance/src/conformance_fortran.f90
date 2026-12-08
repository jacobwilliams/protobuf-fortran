!> Testee for protobuf's conformance_test_runner.
!>
!> Protocol: the runner writes a 4-byte little-endian length followed by a
!> serialized ConformanceRequest; the testee answers the same way with a
!> ConformanceResponse, until end of input. Only the binary wire format is
!> implemented: JSON and text format requests are answered with `skipped`.
program conformance_fortran
    use pb_runtime
    use conformance_conformance_pb, only: conformance_request, conformance_response, PROTOBUF, &
        CONFORMANCE_REQUEST_PAYLOAD_PROTOBUF_PAYLOAD, CONFORMANCE_RESPONSE_RESULT_PARSE_ERROR, &
        CONFORMANCE_RESPONSE_RESULT_PROTOBUF_PAYLOAD, CONFORMANCE_RESPONSE_RESULT_SKIPPED
    use protobuf_test_messages_proto3_test_messages_proto3_pb, only: test_all_types_proto3
    use protobuf_test_messages_proto2_test_messages_proto2_pb, only: test_all_types_proto2
    implicit none

    type(conformance_request) :: req
    type(conformance_response) :: resp
    integer(int8), allocatable :: header(:), bytes(:)
    integer :: stat, n
    logical :: eof

    do
        call pb_read_stdin_exact(4, header, stat, eof)
        if (eof) exit
        if (stat /= PB_OK) error stop 'conformance-fortran: cannot read request length'
        n = int(read_u32le(header))
        call pb_read_stdin_exact(n, bytes, stat)
        if (stat /= PB_OK) error stop 'conformance-fortran: cannot read request'
        call req%parse(bytes, stat)
        if (stat /= PB_OK) error stop 'conformance-fortran: invalid ConformanceRequest'

        call handle(req, resp)

        bytes = resp%serialize()
        call pb_write_stdout([u32le(size(bytes)), bytes], stat)
        if (stat /= PB_OK) error stop 'conformance-fortran: cannot write response'
    end do

contains

    subroutine handle(req, resp)
        type(conformance_request), intent(in) :: req
        type(conformance_response), intent(out) :: resp
        class(pb_message), allocatable :: msg
        character(len=:), allocatable :: errmsg
        integer :: stat

        select case (pb_str(req%message_type))
        case ('conformance.FailureSet')
            ! Older runners ask for the testee's failure list; ours is passed with --failure_list.
            call set_payload(resp, [integer(int8) ::])
            return
        case ('protobuf_test_messages.proto3.TestAllTypesProto3')
            allocate(test_all_types_proto3 :: msg)
        case ('protobuf_test_messages.proto2.TestAllTypesProto2')
            allocate(test_all_types_proto2 :: msg)
        case default
            call skip(resp, 'message type not supported: ' // pb_str(req%message_type))
            return
        end select

        if (req%payload_case /= CONFORMANCE_REQUEST_PAYLOAD_PROTOBUF_PAYLOAD) then
            call skip(resp, 'only binary input is supported')
            return
        end if
        if (req%requested_output_format /= PROTOBUF) then
            call skip(resp, 'only binary output is supported')
            return
        end if

        call msg%parse(pb_bytes_of(req%protobuf_payload), stat, errmsg)
        if (stat /= PB_OK) then
            resp%result_case = CONFORMANCE_RESPONSE_RESULT_PARSE_ERROR
            resp%parse_error = errmsg
            return
        end if
        call set_payload(resp, msg%serialize())
    end subroutine handle

    subroutine set_payload(resp, b)
        type(conformance_response), intent(inout) :: resp
        integer(int8), intent(in) :: b(:)
        resp%result_case = CONFORMANCE_RESPONSE_RESULT_PROTOBUF_PAYLOAD
        resp%protobuf_payload = b
    end subroutine set_payload

    subroutine skip(resp, why)
        type(conformance_response), intent(inout) :: resp
        character(len=*), intent(in) :: why
        resp%result_case = CONFORMANCE_RESPONSE_RESULT_SKIPPED
        resp%skipped = why
    end subroutine skip

    integer(int64) function read_u32le(b) result(v)
        integer(int8), intent(in) :: b(4)
        integer :: k
        v = 0
        do k = 4, 1, -1
            v = ior(ishft(v, 8), pb_from_byte(b(k)))
        end do
    end function read_u32le

    function u32le(n) result(b)
        integer, intent(in) :: n
        integer(int8) :: b(4)
        integer :: k
        do k = 1, 4
            b(k) = pb_to_byte(int(ibits(n, 8*(k-1), 8), int64))
        end do
    end function u32le

end program conformance_fortran
