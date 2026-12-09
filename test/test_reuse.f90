!> `parse` into an object that already holds a message reuses its storage
!> (in%reuse). Whatever it held before, the result must equal a parse into a
!> new object: every ordered pair of inputs is parsed in turn into one object
!> and compared with a fresh parse of the second, for each fixture type.
program test_reuse
    use pb_runtime
    use pb_assert
    use pbtest_sample_pb, only: sample, sample_counts_entry, SAMPLE_PICK_A
    use pbtest2_proto2_test_pb, only: defaults, string_defaults, with_group
    use pbrep_repeated_test_pb, only: packed, unpacked, maps, maps_by_name_entry
    use pbwkt_wkt_test_pb, only: all_wkt
    use google_protobuf_descriptor_pb, only: file_descriptor_set
    implicit none

    call test_sample_pairs()
    call test_proto2_pairs()
    call test_repeated_pairs()
    call test_wkt_pairs()
    call test_descriptor_pairs()
    call test_cleared_fields()
    call test_singular_merge()
    call test_merge_unchanged()
    call assert_summary()

contains

    !> For all ordered pairs (x, y): parse x then y into `a`; parse y into a
    !> cleared `b`; same status and same encoding.
    subroutine check_pairs(a, b, inputs, name)
        class(pb_message), intent(inout) :: a, b
        type(pb_bytes), intent(in) :: inputs(:)
        character(len=*), intent(in) :: name
        integer :: i, j, sa, sb, bad
        integer(int8), allocatable :: ea(:), eb(:)
        bad = 0
        do i = 1, size(inputs)
            do j = 1, size(inputs)
                call a%parse(inputs(i)%b, sa, partial=.true.)
                call a%parse(inputs(j)%b, sa, partial=.true.)
                call b%clear()
                call b%parse(inputs(j)%b, sb, partial=.true.)
                ea = a%serialize()
                eb = b%serialize()
                if (sa /= sb .or. size(ea) /= size(eb)) then
                    bad = bad + 1
                else if (any(ea /= eb)) then
                    bad = bad + 1
                end if
                if (a%byte_size() /= size(eb)) bad = bad + 1
            end do
        end do
        call assert_equal(bad, 0, name // ': reused parse equals fresh parse, all pairs')
    end subroutine check_pairs

    function file(path) result(r)
        character(len=*), intent(in) :: path
        type(pb_bytes) :: r
        call read_file_bytes(path, r%b)
    end function file

    function empty() result(r)
        type(pb_bytes) :: r
        allocate(r%b(0))
    end function empty

    !> An unknown varint field 1000 = 7.
    function unknown_field() result(r)
        type(pb_bytes) :: r
        r%b = [int(z'C0', int8), int(z'3E', int8), 7_int8]
    end function unknown_field

    subroutine test_sample_pairs()
        type(sample) :: a, b, m
        type(pb_bytes), allocatable :: in(:)
        type(pb_bytes) :: full, unk
        integer :: i
        ! a nested message with repeated and map fields at two levels
        m%s = 'outer'
        allocate(m%child)
        m%child%s = 'inner'
        m%child%tags = [pb_string('a'), pb_string('bb'), pb_string('ccc')]
        m%child%counts = [sample_counts_entry(key='x', value=1), sample_counts_entry(key='y', value=2)]
        allocate(m%child%child)
        m%child%child%nums = [1, 2, 3]
        m%nums = [(i, i = 1, 40)]
        m%pick_case = SAMPLE_PICK_A
        m%a = 'pick'
        full = file('test/data/sample_full.bin')
        unk = unknown_field()
        in = [file('test/data/sample_empty.bin'), full, &
              file('test/data/sample_map.bin'), file('test/data/sample_oneof.bin'), &
              pb_bytes(m%serialize()), unknown_field(), &
              pb_bytes([full%b, unk%b])]
        call check_pairs(a, b, in, 'sample')
    end subroutine test_sample_pairs

    subroutine test_proto2_pairs()
        type(defaults) :: a, b
        type(string_defaults) :: sa, sb, s
        type(with_group) :: ga, gb
        type(pb_bytes), allocatable :: in(:)
        in = [empty(), file('test/data/proto2_full.bin'), unknown_field()]
        call check_pairs(a, b, in, 'proto2 defaults')
        s%s = 'set'
        s%has_s = .true.
        s%b = [1_int8]
        s%has_b = .true.
        in = [empty(), pb_bytes(s%serialize())]
        call check_pairs(sa, sb, in, 'proto2 string defaults')
        in = [empty(), file('test/data/group_full.bin')]
        call check_pairs(ga, gb, in, 'proto2 groups')
    end subroutine test_proto2_pairs

    subroutine test_repeated_pairs()
        type(packed) :: pa, pb
        type(unpacked) :: ua, ub
        type(maps) :: ma, mb, m
        type(pb_bytes), allocatable :: in(:)
        integer :: i
        character(len=8) :: k
        in = [empty(), file('test/data/packed_full.bin'), file('test/data/unpacked_full.bin')]
        call check_pairs(pa, pb, in, 'packed')
        call check_pairs(ua, ub, in, 'unpacked')
        allocate(m%by_name(30))
        do i = 1, 30
            write(k, '(a,i0)') 'key', mod(i, 25)          ! 5 repeated keys
            m%by_name(i) = maps_by_name_entry(key=trim(k), value=i)
        end do
        in = [empty(), pb_bytes(m%serialize())]
        m%by_name = m%by_name(1:3)
        in = [in, pb_bytes(m%serialize())]
        call check_pairs(ma, mb, in, 'maps')
    end subroutine test_repeated_pairs

    subroutine test_wkt_pairs()
        type(all_wkt) :: a, b
        type(pb_bytes), allocatable :: in(:)
        in = [empty(), file('test/data/wkt_full.bin')]
        call check_pairs(a, b, in, 'well-known types')
    end subroutine test_wkt_pairs

    subroutine test_descriptor_pairs()
        type(file_descriptor_set) :: a, b, small
        type(pb_bytes), allocatable :: in(:)
        integer :: stat
        in = [empty(), file('test/data/descriptor_set.bin')]
        call small%parse(in(2)%b, stat)
        small%file = small%file(size(small%file) - 1:)          ! the last two files only
        in = [in, pb_bytes(small%serialize())]
        call check_pairs(a, b, in, 'descriptor set')
    end subroutine test_descriptor_pairs

    !> Fields the new input lacks don't keep the old values or storage.
    subroutine test_cleared_fields()
        type(sample) :: m
        type(string_defaults) :: s
        integer(int8), allocatable :: bytes(:)
        integer :: stat
        call read_file_bytes('test/data/sample_full.bin', bytes)
        call m%parse(bytes, stat)
        call check(allocated(m%s) .and. allocated(m%child), 'full sample has s and child')
        call read_file_bytes('test/data/sample_oneof.bin', bytes)
        call m%parse(bytes, stat)
        call check(.not. allocated(m%s), 'reuse: absent string deallocated')
        call check(.not. allocated(m%child), 'reuse: absent message deallocated')
        call assert_equal(size(m%tags), 0, 'reuse: absent repeated field is empty')
        call assert_equal(size(m%counts), 0, 'reuse: absent map is empty')
        call check(.not. allocated(m%unknown_fields), 'reuse: no unknown fields')

        s%s = 'changed'
        s%has_s = .true.
        call s%parse(s%serialize(), stat)
        call s%parse([integer(int8) ::], stat)
        call check(.not. s%has_s, 'reuse: has_ flag reset')
        call check(allocated(s%s), 'reuse: string default restored')
        if (allocated(s%s)) call check(s%s /= 'changed', 'reuse: string default, not the old value')
    end subroutine test_cleared_fields

    !> A singular message field that occurs twice is merged, as protobuf
    !> requires, even when the object is reused; the old contents are gone.
    subroutine test_singular_merge()
        type(sample) :: m, p1, p2
        integer :: stat
        allocate(m%child)
        m%child%d = 5
        m%child%tags = [pb_string('old')]
        call m%parse(m%serialize(), stat)
        allocate(p1%child, p2%child)
        p1%child%i32 = 1
        p1%child%tags = [pb_string('first')]
        p2%child%s = 'x'
        p2%child%tags = [pb_string('second')]
        call m%parse([p1%serialize(), p2%serialize()], stat)
        call assert_equal(stat, PB_OK, 'merge: parse')
        call check(allocated(m%child), 'merge: child present')
        if (.not. allocated(m%child)) return
        call check(m%child%i32 == 1 .and. m%child%s == 'x', 'merge: fields of both occurrences')
        call check(m%child%d == 0.0_real64, 'merge: old value gone')
        call assert_equal(size(m%child%tags), 2, 'merge: repeated field appended')
        if (size(m%child%tags) == 2) call check(m%child%tags(1)%s == 'first' .and. m%child%tags(2)%s == 'second', &
            'merge: repeated field order')
    end subroutine test_singular_merge

    !> parse_from still merges into what the object holds.
    subroutine test_merge_unchanged()
        type(sample) :: m, more
        type(pb_input) :: in
        integer :: stat
        m%s = 'kept'
        m%tags = [pb_string('a')]
        allocate(m%child)
        m%child%i32 = 3
        more%tags = [pb_string('b')]
        allocate(more%child)
        more%child%d = 2
        call in%init(more%serialize())
        call m%parse_from(in, stat)
        call assert_equal(stat, PB_OK, 'parse_from: merge')
        call check(m%s == 'kept', 'parse_from: absent string kept')
        call assert_equal(size(m%tags), 2, 'parse_from: repeated appended')
        call check(m%child%i32 == 3 .and. m%child%d == 2.0_real64, 'parse_from: message merged')
    end subroutine test_merge_unchanged

end program test_reuse
