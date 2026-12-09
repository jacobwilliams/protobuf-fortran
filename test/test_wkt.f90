!> The shipped generated modules: every well-known type against protoc --encode
!> (test/data/wkt_full.bin, from test/protos/wkt_test.proto), and the descriptor
!> types round-tripping protoc's FileDescriptorSet for the test protos
!> (test/data/descriptor_set.bin, with source info).
program test_wkt
    use pb_runtime
    use pb_assert
    use pbwkt_wkt_test_pb, only: all_wkt
    use google_protobuf_struct_pb, only: struct, struct_fields_entry, value, list_value, NULL_VALUE, &
        VALUE_KIND_NULL_VALUE, VALUE_KIND_NUMBER_VALUE, VALUE_KIND_STRING_VALUE, VALUE_KIND_BOOL_VALUE, &
        VALUE_KIND_STRUCT_VALUE, VALUE_KIND_LIST_VALUE
    use google_protobuf_duration_pb, only: duration
    use google_protobuf_descriptor_pb, only: file_descriptor_set, generated_code_info, generated_code_info_annotation
    use google_protobuf_compiler_plugin_pb, only: code_generator_request, code_generator_response, &
        code_generator_response_file, version
    implicit none

    call test_golden()
    call test_struct_tree()
    call test_copy_struct()
    call test_descriptor_set()
    call test_plugin_messages()
    call assert_summary()

contains

    subroutine test_golden()
        type(all_wkt) :: m
        type(duration) :: inner
        integer(int8), allocatable :: want(:)
        integer :: stat
        character(len=:), allocatable :: errmsg

        call read_file_bytes('test/data/wkt_full.bin', want)
        call m%parse(want, stat, errmsg)
        call assert_equal(stat, PB_OK, 'wkt: parse protoc bytes')
        if (stat /= PB_OK) return

        call assert_equal(m%serialize(), want, 'wkt: serialize matches protoc')
        call assert_equal(m%byte_size(), size(want), 'wkt: byte_size')

        ! Any: a Duration packed by type URL
        call assert_equal(m%any%type_url, 'type.googleapis.com/google.protobuf.Duration', 'any: type_url')
        call inner%parse(m%any%value, stat)
        call check(stat == PB_OK .and. inner%seconds == 1, 'any: unpack Duration')

        call check(m%duration%seconds == -315576000000_int64 .and. m%duration%nanos == -999999999, 'duration')
        call check(allocated(m%empty), 'empty present')
        call check(size(m%mask%paths) == 2, 'field mask: two paths')
        if (size(m%mask%paths) == 2) call check(m%mask%paths(1)%s == 'a.b' .and. m%mask%paths(2)%s == 'c', &
            'field mask: paths')
        call check(m%time%seconds == 253402300799_int64 .and. m%time%nanos == 999999999, 'timestamp')

        ! wrappers
        call check(m%d%value == -1e300_real64, 'DoubleValue')
        call check(m%f%value == 0.5_real32, 'FloatValue')
        call check(m%i64%value == -huge(0_int64) - 1, 'Int64Value')
        call check(m%u64%value == -1_int64, 'UInt64Value (bit pattern)')
        call check(m%i32%value == -huge(0_int32) - 1, 'Int32Value')
        call check(m%u32%value == 4294967295_int64, 'UInt32Value')
        call check(m%b%value, 'BoolValue')
        call assert_equal(m%s%value, 'h' // char(195) // char(169) // 'llo', 'StringValue')
        call check(size(m%raw%value) == 3, 'BytesValue size')
        if (size(m%raw%value) == 3) call check(all(m%raw%value == [0_int8, 1_int8, -1_int8]), 'BytesValue')

        ! api / type / enum
        call assert_equal(m%api%name, 'pkg.Svc', 'api name')
        call check(size(m%api%methods) == 1, 'api: one method')
        if (size(m%api%methods) == 1) then
            call check(m%api%methods(1)%request_streaming .and. .not. m%api%methods(1)%response_streaming, &
                'api method streaming flags')
            call check(size(m%api%methods(1)%options) == 1, 'api method option')
        end if
        call check(size(m%ty%fields) == 2 .and. size(m%ty%oneofs) == 1, 'type: fields and oneofs')
        if (size(m%ty%fields) == 2) call check(m%ty%fields(1)%packed .and. m%ty%fields(2)%oneof_index == 1, &
            'type: field details')
        call check(size(m%en%enumvalue) == 2, 'enum: values')
        if (size(m%en%enumvalue) == 2) call assert_equal(m%en%enumvalue(2)%number, -1_int32, 'enum: negative value')
        call assert_equal(m%ctx%file_name, 'a.proto', 'source context')

        ! struct: st.a = [1.5, "x", true, null, {d: -2}, []]
        call check(size(m%st%fields) == 1, 'struct: one field')
        if (size(m%st%fields) /= 1) return
        associate (a => m%st%fields(1))
            call assert_equal(a%key, 'a', 'struct key')
            call assert_equal(a%value%kind_case, VALUE_KIND_LIST_VALUE, 'struct value is a list')
            associate (l => a%value%list_value%values)
                call assert_equal(size(l), 6, 'list length')
                if (size(l) == 6) then
                    call check(l(1)%kind_case == VALUE_KIND_NUMBER_VALUE .and. l(1)%number_value == 1.5_real64, &
                        'list[1] number')
                    call check(l(2)%kind_case == VALUE_KIND_STRING_VALUE .and. l(2)%string_value == 'x', &
                        'list[2] string')
                    call check(l(3)%kind_case == VALUE_KIND_BOOL_VALUE .and. l(3)%bool_value, 'list[3] bool')
                    call check(l(4)%kind_case == VALUE_KIND_NULL_VALUE .and. l(4)%null_value == NULL_VALUE, &
                        'list[4] null')
                    call check(l(5)%kind_case == VALUE_KIND_STRUCT_VALUE, 'list[5] struct')
                    if (l(5)%kind_case == VALUE_KIND_STRUCT_VALUE) then
                        call check(l(5)%struct_value%fields(1)%key == 'd' .and. &
                            l(5)%struct_value%fields(1)%value%number_value == -2.0_real64, 'list[5].d')
                    end if
                    call check(l(6)%kind_case == VALUE_KIND_LIST_VALUE, 'list[6] empty list present')
                    if (l(6)%kind_case == VALUE_KIND_LIST_VALUE) &
                        call assert_equal(size(l(6)%list_value%values), 0, 'list[6] empty')
                end if
            end associate
        end associate
        call check(size(m%values) == 2, 'repeated Value')
        if (size(m%values) == 2) call check(m%values(1)%kind_case == VALUE_KIND_NULL_VALUE .and. &
            m%values(2)%number_value == 3.0_real64, 'repeated Value contents')
    end subroutine test_golden

    !> Build a nested Struct in Fortran and round-trip it.
    subroutine test_struct_tree()
        type(struct) :: s, back
        integer :: stat, depth
        call build(s, 30)
        call back%parse(s%serialize(), stat)
        call assert_equal(stat, PB_OK, 'deep struct: parse')
        call assert_equal(back%serialize(), s%serialize(), 'deep struct: same bytes')
        depth = count_depth(back)
        call assert_equal(depth, 30, 'deep struct: depth')
        call back%clear()
        if (allocated(back%fields)) then      ! (.or. doesn't short-circuit)
            call assert_equal(size(back%fields), 0, 'struct clear')
        else
            call check(.true., 'struct clear')
        end if
    end subroutine test_struct_tree

    !> s = {"n": depth, "next": {...}} nested `depth` levels.
    recursive subroutine build(s, depth)
        type(struct), intent(out) :: s
        integer, intent(in) :: depth
        if (depth > 1) then
            allocate(s%fields(2))
        else
            allocate(s%fields(1))
        end if
        s%fields(1)%key = 'n'
        allocate(s%fields(1)%value)
        s%fields(1)%value%kind_case = VALUE_KIND_NUMBER_VALUE
        s%fields(1)%value%number_value = depth
        if (depth > 1) then
            s%fields(2)%key = 'next'
            allocate(s%fields(2)%value)
            s%fields(2)%value%kind_case = VALUE_KIND_STRUCT_VALUE
            allocate(s%fields(2)%value%struct_value)
            call build(s%fields(2)%value%struct_value, depth - 1)
        end if
    end subroutine build

    recursive integer function count_depth(s) result(d)
        class(struct), intent(in) :: s
        integer :: i
        d = 1
        do i = 1, size(s%fields)
            if (s%fields(i)%value%kind_case == VALUE_KIND_STRUCT_VALUE) &
                d = 1 + count_depth(s%fields(i)%value%struct_value)
        end do
    end function count_depth

    !> Assignment of the mutually recursive Struct/Value copies deeply
    !> (the class(T) components that work around the gfortran 16 bug).
    subroutine test_copy_struct()
        type(struct) :: a, b
        call build(a, 3)
        b = a
        a%fields(2)%value%struct_value%fields(1)%value%number_value = 99
        call check(b%fields(2)%value%struct_value%fields(1)%value%number_value == 2.0_real64, &
            'struct copy is deep')
        call a%clear()
        call assert_equal(count_depth(b), 3, 'copy survives clearing the original')
    end subroutine test_copy_struct

    subroutine test_descriptor_set()
        type(file_descriptor_set) :: ds
        integer(int8), allocatable :: want(:)
        integer :: stat, i, n_loc
        character(len=:), allocatable :: missing
        logical :: found

        call read_file_bytes('test/data/descriptor_set.bin', want)
        call ds%parse(want, stat)
        call assert_equal(stat, PB_OK, 'descriptor set: parse')
        if (stat /= PB_OK) return
        call check(ds%is_initialized(missing), 'descriptor set: initialized')
        call check(size(ds%file) >= 15, 'descriptor set: files')

        found = .false.
        n_loc = 0
        do i = 1, size(ds%file)
            if (ds%file(i)%name == 'google/protobuf/descriptor.proto') found = .true.
            if (allocated(ds%file(i)%source_code_info)) n_loc = n_loc + size(ds%file(i)%source_code_info%location)
        end do
        call check(found, 'descriptor set: has descriptor.proto')
        call check(n_loc > 1000, 'descriptor set: source locations')

        call assert_equal(ds%serialize(), want, 'descriptor set: serialize matches protoc')
        call assert_equal(ds%byte_size(), size(want), 'descriptor set: byte_size')
    end subroutine test_descriptor_set

    !> CodeGeneratorRequest/Response with every field set, round-tripped.
    subroutine test_plugin_messages()
        type(file_descriptor_set) :: ds
        type(code_generator_request) :: req, req2
        type(code_generator_response) :: res, res2
        integer(int8), allocatable :: bytes(:)
        integer :: stat
        character(len=:), allocatable :: missing

        call read_file_bytes('test/data/descriptor_set.bin', bytes)
        call ds%parse(bytes, stat)
        if (stat /= PB_OK) return
        req%file_to_generate = [pb_string('sample.proto'), pb_string('wkt_test.proto')]
        req%parameter = 'module_prefix=x_'
        req%has_parameter = .true.
        req%proto_file = ds%file
        req%source_file_descriptors = ds%file(1:2)
        allocate(req%compiler_version)
        req%compiler_version = version(major=7, has_major=.true., minor=36, has_minor=.true., &
            patch=2, has_patch=.true., suffix='rc1', has_suffix=.true.)
        bytes = req%serialize()
        call assert_equal(req%byte_size(), size(bytes), 'request: byte_size')
        call req2%parse(bytes, stat)
        call assert_equal(stat, PB_OK, 'request: parse')
        call assert_equal(req2%serialize(), bytes, 'request: round trip')
        call check(req2%is_initialized(missing), 'request: initialized')
        call check(req2%compiler_version%suffix == 'rc1' .and. req2%compiler_version%patch == 2, 'request: version')
        call assert_equal(size(req2%proto_file), size(ds%file), 'request: proto files')

        res%error = 'oops'
        res%has_error = .true.
        res%supported_features = 3
        res%has_supported_features = .true.
        res%minimum_edition = 998
        res%has_minimum_edition = .true.
        res%maximum_edition = 1001
        res%has_maximum_edition = .true.
        allocate(res%file(2))
        res%file(1) = code_generator_response_file(name='a_pb.f90', has_name=.true., content='module a', &
            has_content=.true.)
        res%file(2) = code_generator_response_file(name='a_pb.f90', has_name=.true., insertion_point='p', &
            has_insertion_point=.true., content='! inserted', has_content=.true.)
        allocate(res%file(1)%generated_code_info)
        allocate(res%file(1)%generated_code_info%annotation(1))
        res%file(1)%generated_code_info%annotation(1) = generated_code_info_annotation(path=[4_int32, 0_int32], &
            source_file='a.proto', has_source_file=.true., begin=1, has_begin=.true., end=5, has_end=.true.)
        bytes = res%serialize()
        call assert_equal(res%byte_size(), size(bytes), 'response: byte_size')
        call res2%parse(bytes, stat)
        call assert_equal(stat, PB_OK, 'response: parse')
        call assert_equal(res2%serialize(), bytes, 'response: round trip')
        call check(res2%error == 'oops' .and. res2%maximum_edition == 1001 .and. size(res2%file) == 2, &
            'response: fields')
        call res2%clear()
        call check(.not. res2%has_error .and. .not. allocated(res2%error), 'response: clear')
    end subroutine test_plugin_messages

end program test_wkt
