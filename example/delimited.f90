!> Many messages in one stream.
!>
!> The protobuf encoding has no end marker, so a stream of messages needs a
!> separator. The usual one (C++ `SerializeDelimitedTo`, Java
!> `writeDelimitedTo`) is each message's length as a varint, then the message.
!> This program writes readings that way and reads them back.
!>
!> Run with `fpm run --example delimited`.
program delimited
    use pb_runtime, only: int8, int64, real64, pb_output, pb_input, &
        pb_write_length, pb_read_length, PB_OK, pb_error_message
    use weather_weather_pb, only: reading, CLOUDY
    implicit none

    type(pb_output) :: out
    type(pb_input) :: in
    type(reading) :: r
    integer(int8), allocatable :: stream(:)
    integer :: i, n, stat, count

    ! ---- write: length, then message, for each reading -------------------------
    do i = 1, 5
        call r%clear()
        r%time = 1767225600_int64 + 600*i
        r%temperature = 10.0_real64 + 0.5_real64*i
        r%sky = CLOUDY
        if (mod(i, 2) == 0) then
            r%wind = real(i, real64)
            r%has_wind = .true.
        end if
        call pb_write_length(out, r%byte_size())
        call r%serialize_to(out)          ! appends to the same buffer, no copy
    end do
    stream = out%bytes()
    print '(a,i0,a)', 'stream: ', size(stream), ' bytes'

    ! ---- read until the input ends ---------------------------------------------
    call in%init(stream)
    count = 0
    do while (.not. in%at_end())
        call pb_read_length(in, n, stat)
        if (stat /= PB_OK) error stop 'bad length: ' // pb_error_message(stat)
        call r%parse(in%data(in%pos:in%pos + n - 1), stat)
        if (stat /= PB_OK) error stop 'bad reading: ' // pb_error_message(stat)
        in%pos = in%pos + n
        count = count + 1
        if (r%has_wind) then
            print '(a,i0,a,f0.1,a,f0.1)', 't=', r%time, '  T=', r%temperature, '  wind=', r%wind
        else
            print '(a,i0,a,f0.1)', 't=', r%time, '  T=', r%temperature
        end if
    end do
    print '(i0,a)', count, ' readings'

end program delimited
