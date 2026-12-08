!> Round-trip tests for the generated pbtest.Sample (test/generated/sample_pb.f90)
!> against bytes produced by protoc (test/data/sample_*.bin).
program test_sample
    use pb_runtime
    use pb_assert
    use pbtest_sample_pb
    implicit none

    call test_build_full()
    call test_golden_roundtrip('test/data/sample_full.bin')
    call test_golden_roundtrip('test/data/sample_oneof.bin')
    call test_golden_roundtrip('test/data/sample_empty.bin')
    call test_decode_full()
    call test_decode_oneof()
    call test_map()
    call test_presence()
    call test_oneof_switch()
    call test_merge()
    call test_unknown_fields()
    call test_wrong_wire_type()
    call test_errors()
    call test_recursion_limit()
    call test_copy()
    call test_long_nested()
    call assert_summary()

contains

    function full_sample() result(m)
        type(sample) :: m
        m%i32 = -42
        m%s64 = -1234567890123_int64
        m%f32 = 4000000000_int64
        m%d = 3.5_real64
        m%b = .true.
        m%s = 'hello'
        m%raw = pb_to_byte([1_int64, 2_int64, 255_int64])
        m%color = RED
        allocate(m%child)
        m%child%i32 = 7
        m%child%s = 'child'
        m%child%nums = [1, 2]
        m%nums = [1, -1, 300]
        m%tags = [pb_string('x'), pb_string(''), pb_string('zeta')]
        m%maybe = 0
        m%has_maybe = .true.
        m%pick_case = SAMPLE_PICK_A
        m%a = 'picked'
        allocate(m%counts(1))
        m%counts(1)%key = 'k'
        m%counts(1)%value = 5
    end function full_sample

    !> Fortran -> bytes must equal protoc's encoding of sample_full.txtpb.
    subroutine test_build_full()
        type(sample) :: m
        integer(int8), allocatable :: want(:), got(:)
        m = full_sample()
        got = m%serialize()
        call read_file_bytes('test/data/sample_full.bin', want)
        call assert_equal(got, want, 'full: Fortran encoding matches protoc')
        call assert_equal(m%byte_size(), size(got), 'full: byte_size')
    end subroutine test_build_full

    !> protoc bytes -> Fortran -> bytes is the identity.
    subroutine test_golden_roundtrip(path)
        character(len=*), intent(in) :: path
        type(sample) :: m
        integer(int8), allocatable :: bytes(:), again(:)
        integer :: stat
        call read_file_bytes(path, bytes)
        call m%parse(bytes, stat)
        call assert_equal(stat, PB_OK, 'parse: ' // path)
        again = m%serialize()
        call assert_equal(again, bytes, 'round trip: ' // path)
        call assert_equal(m%byte_size(), size(again), 'byte_size: ' // path)
    end subroutine test_golden_roundtrip

    subroutine test_decode_full()
        type(sample) :: m
        integer(int8), allocatable :: bytes(:)
        integer :: stat
        call read_file_bytes('test/data/sample_full.bin', bytes)
        call m%parse(bytes, stat)
        call assert_equal(m%i32, -42_int32, 'full: i32')
        call assert_equal(m%s64, -1234567890123_int64, 'full: s64')
        call assert_equal(m%f32, 4000000000_int64, 'full: f32 unsigned')
        call check(m%d == 3.5_real64, 'full: d')
        call assert_equal(m%b, .true., 'full: b')
        call assert_equal(m%s, 'hello', 'full: s')
        call assert_equal(m%raw, pb_to_byte([1_int64, 2_int64, 255_int64]), 'full: raw')
        call assert_equal(m%color, RED, 'full: color')
        call check(allocated(m%child), 'full: child present')
        if (allocated(m%child)) then
            call assert_equal(m%child%i32, 7_int32, 'full: child%i32')
            call assert_equal(m%child%s, 'child', 'full: child%s')
            call check(all(m%child%nums == [1, 2]), 'full: child%nums')
            call check(.not. allocated(m%child%child), 'full: grandchild absent')
        end if
        call assert_equal(size(m%nums), 3, 'full: nums size')
        call check(all(m%nums == [1, -1, 300]), 'full: nums')
        call assert_equal(size(m%tags), 3, 'full: tags size')
        if (size(m%tags) == 3) then
            call assert_equal(m%tags(1)%s, 'x', 'full: tags(1)')
            call assert_equal(m%tags(2)%s, '', 'full: tags(2) empty')
            call assert_equal(m%tags(3)%s, 'zeta', 'full: tags(3)')
        end if
        call assert_equal(m%has_maybe, .true., 'full: has_maybe')
        call assert_equal(m%maybe, 0_int64, 'full: maybe')
        call assert_equal(m%pick_case, SAMPLE_PICK_A, 'full: pick_case')
        call assert_equal(m%a, 'picked', 'full: a')
        call assert_equal(size(m%counts), 1, 'full: counts size')
        call assert_equal(m%counts(1)%key, 'k', 'full: counts key')
        call assert_equal(m%counts(1)%value, 5_int32, 'full: counts value')
    end subroutine test_decode_full

    subroutine test_decode_oneof()
        type(sample) :: m
        integer(int8), allocatable :: bytes(:)
        integer :: stat
        call read_file_bytes('test/data/sample_oneof.bin', bytes)
        call m%parse(bytes, stat)
        call assert_equal(m%color, 5_int32, 'oneof: unknown enum value kept')
        call assert_equal(m%pick_case, SAMPLE_PICK_B_MSG, 'oneof: pick_case')
        call check(allocated(m%b_msg), 'oneof: b_msg present')
        if (allocated(m%b_msg)) then
            call assert_equal(m%b_msg%pick_case, SAMPLE_PICK_A, 'oneof: nested pick_case')
            call assert_equal(m%b_msg%a, 'inner', 'oneof: nested a')
            call check(allocated(m%b_msg%child), 'oneof: nested child')
            if (allocated(m%b_msg%child)) call assert_equal(m%b_msg%child%b, .true., 'oneof: nested child%b')
        end if
        call assert_equal(m%has_maybe, .false., 'oneof: maybe absent')
        call assert_equal(size(m%nums), 0, 'oneof: nums empty')
    end subroutine test_decode_oneof

    integer(int32) function lookup(m, key) result(v)
        type(sample), intent(in) :: m
        character(len=*), intent(in) :: key
        integer :: i
        v = -999
        do i = 1, size(m%counts)
            if (pb_str(m%counts(i)%key) == key .and. pb_len(m%counts(i)%key) == len(key)) v = m%counts(i)%value
        end do
    end function lookup

    subroutine test_map()
        type(sample) :: m
        type(pb_output) :: out
        integer(int8), allocatable :: bytes(:)
        integer :: stat

        ! map order is unspecified upstream, so compare by key
        call read_file_bytes('test/data/sample_map.bin', bytes)
        call m%parse(bytes, stat)
        call assert_equal(stat, PB_OK, 'map: stat')
        call assert_equal(size(m%counts), 3, 'map: size')
        call assert_equal(lookup(m, 'a'), 1_int32, 'map: a')
        call assert_equal(lookup(m, 'b'), -2_int32, 'map: b')
        call assert_equal(lookup(m, ''), 0_int32, 'map: empty key')

        ! duplicate key: last one wins; entry with missing key/value gets defaults
        call pb_write_tag(out, 15_int32, PB_WT_LEN)
        call pb_write_bytes(out, pb_to_byte([10_int64, 1_int64, 120_int64, 16_int64, 1_int64]))  ! x: 1
        call pb_write_tag(out, 15_int32, PB_WT_LEN)
        call pb_write_bytes(out, pb_to_byte([16_int64, 9_int64, 10_int64, 1_int64, 120_int64]))  ! value first, x: 9
        call pb_write_tag(out, 15_int32, PB_WT_LEN)
        call pb_write_bytes(out, [integer(int8) ::])                                            ! "": 0
        call m%parse(out%bytes(), stat)
        call assert_equal(stat, PB_OK, 'map dup: stat')
        call assert_equal(size(m%counts), 2, 'map dup: size')
        call assert_equal(lookup(m, 'x'), 9_int32, 'map dup: last wins')
        call assert_equal(lookup(m, ''), 0_int32, 'map dup: empty entry')

        ! keys equal except for trailing blanks are different keys
        call m%clear()
        allocate(m%counts(4))
        m%counts(1)%key = 'a';  m%counts(1)%value = 1
        m%counts(2)%key = 'a '; m%counts(2)%value = 2
        m%counts(3)%key = 'a';  m%counts(3)%value = 3
        m%counts(4)%key = 'b';  m%counts(4)%value = 4
        bytes = m%serialize()
        call m%parse(bytes, stat)
        call assert_equal(size(m%counts), 3, 'map blanks: size')
        call assert_equal(lookup(m, 'a'), 3_int32, 'map blanks: a')
        call assert_equal(lookup(m, 'a '), 2_int32, 'map blanks: a with blank')

        ! merging (parse_from without clear) replaces existing keys
        block
            type(sample) :: extra
            type(pb_input) :: in
            allocate(extra%counts(2))
            extra%counts(1)%key = 'b'; extra%counts(1)%value = 40
            extra%counts(2)%key = 'c'; extra%counts(2)%value = 50
            call in%init(extra%serialize())
            call m%parse_from(in, stat)
            call assert_equal(size(m%counts), 4, 'map merge: size')
            call assert_equal(lookup(m, 'b'), 40_int32, 'map merge: replaced')
            call assert_equal(lookup(m, 'c'), 50_int32, 'map merge: added')
            call assert_equal(lookup(m, 'a'), 3_int32, 'map merge: kept')
        end block
    end subroutine test_map

    subroutine test_presence()
        type(sample) :: m
        integer(int8), allocatable :: bytes(:)
        integer :: stat

        bytes = m%serialize()
        call assert_equal(size(bytes), 0, 'default message is empty')
        call assert_equal(m%byte_size(), 0, 'default byte_size')

        ! optional scalar set to its default is still written
        m%has_maybe = .true.
        call assert_equal(m%serialize(), pb_to_byte([96_int64, 0_int64]), 'optional zero written')

        ! -0.0 is not the default for a double
        m%has_maybe = .false.
        m%d = -0.0_real64
        call assert_equal(size(m%serialize()), 9, 'negative zero written')

        ! unset vs empty message
        call m%clear()
        allocate(m%child)
        call assert_equal(m%serialize(), pb_to_byte([74_int64, 0_int64]), 'empty child written')
        call m%parse(m%serialize(), stat)
        call check(allocated(m%child), 'empty child present after parse')

        ! oneof member set to its default is still written
        call m%clear()
        m%pick_case = SAMPLE_PICK_A
        call assert_equal(m%serialize(), pb_to_byte([106_int64, 0_int64]), 'oneof empty string written')
        m%pick_case = SAMPLE_PICK_B_MSG
        call assert_equal(m%serialize(), pb_to_byte([114_int64, 0_int64]), 'oneof unallocated message written')
        call m%parse(m%serialize(), stat)
        call assert_equal(m%pick_case, SAMPLE_PICK_B_MSG, 'oneof empty message parsed')
    end subroutine test_presence

    !> The last oneof member on the wire wins and the others are released.
    subroutine test_oneof_switch()
        type(sample) :: m
        type(pb_output) :: out
        integer :: stat
        call pb_write_tag(out, 14_int32, PB_WT_LEN)
        call pb_write_bytes(out, pb_to_byte([8_int64, 1_int64]))   ! b_msg { i32: 1 }
        call pb_write_tag(out, 13_int32, PB_WT_LEN)
        call pb_write_string(out, 'last')
        call m%parse(out%bytes(), stat)
        call assert_equal(m%pick_case, SAMPLE_PICK_A, 'oneof switch: case')
        call assert_equal(m%a, 'last', 'oneof switch: value')
        call check(.not. allocated(m%b_msg), 'oneof switch: other member released')
    end subroutine test_oneof_switch

    !> Parsing two messages in a row merges them, as upstream MergeFrom does.
    subroutine test_merge()
        type(sample) :: m, a, b
        type(pb_input) :: in
        integer :: stat

        a%i32 = 1
        a%nums = [1, 2]
        a%tags = [pb_string('a')]
        allocate(a%child); a%child%i32 = 10; a%child%s = 'keep'
        b%i32 = 2
        b%nums = [3]
        b%tags = [pb_string('b')]
        allocate(b%child); b%child%i32 = 20

        call in%init([a%serialize(), b%serialize()])
        call m%parse_from(in, stat)
        call assert_equal(stat, PB_OK, 'merge: stat')
        call assert_equal(m%i32, 2_int32, 'merge: scalar overwritten')
        call check(size(m%nums) == 3, 'merge: repeated appended')
        if (size(m%nums) == 3) call check(all(m%nums == [1, 2, 3]), 'merge: repeated values')
        call assert_equal(size(m%tags), 2, 'merge: repeated strings appended')
        call assert_equal(m%child%i32, 20_int32, 'merge: child scalar overwritten')
        call assert_equal(m%child%s, 'keep', 'merge: child fields merged')

        ! parse() clears first
        call m%parse(b%serialize(), stat)
        call assert_equal(size(m%nums), 1, 'parse clears first')
    end subroutine test_merge

    subroutine test_unknown_fields()
        type(sample) :: m
        type(pb_output) :: out
        integer(int8), allocatable :: bytes(:)
        integer :: stat
        call pb_write_tag(out, 1_int32, PB_WT_VARINT);   call pb_write_int32(out, 5_int32)
        call pb_write_tag(out, 100_int32, PB_WT_LEN);    call pb_write_string(out, 'future')
        call pb_write_tag(out, 101_int32, PB_WT_I32);    call pb_write_fixed32(out, 7_int32)
        call pb_write_tag(out, 102_int32, PB_WT_SGROUP)
        call pb_write_tag(out, 1_int32, PB_WT_VARINT);   call pb_write_int32(out, 1_int32)
        call pb_write_tag(out, 102_int32, PB_WT_EGROUP)
        bytes = out%bytes()
        call m%parse(bytes, stat)
        call assert_equal(stat, PB_OK, 'unknown: stat')
        call assert_equal(m%i32, 5_int32, 'unknown: known field')
        call assert_equal(m%serialize(), bytes, 'unknown: preserved on round trip')
        call m%clear()
        call check(.not. allocated(m%unknown_fields), 'unknown: cleared')
    end subroutine test_unknown_fields

    subroutine test_wrong_wire_type()
        type(sample) :: m
        type(pb_output) :: out
        integer :: stat
        call pb_write_tag(out, 1_int32, PB_WT_I64)      ! i32 is a varint field
        call pb_write_fixed64(out, 7_int64)
        call m%parse(out%bytes(), stat)
        call assert_equal(stat, PB_OK, 'wrong wire type: stat')
        call assert_equal(m%i32, 0_int32, 'wrong wire type: field untouched')
        call assert_equal(m%serialize(), out%bytes(), 'wrong wire type: kept as unknown')
    end subroutine test_wrong_wire_type

    subroutine test_errors()
        type(sample) :: m
        integer(int8), allocatable :: bytes(:)
        character(len=:), allocatable :: msg
        integer :: stat, k

        ! every proper prefix of a valid message is either valid or an error, never a crash
        call read_file_bytes('test/data/sample_full.bin', bytes)
        do k = 0, size(bytes) - 1
            call m%parse(bytes(1:k), stat)
        end do
        call m%parse(bytes(1:size(bytes) - 1), stat, msg)
        call assert_equal(stat, PB_ERR_TRUNCATED, 'truncated message')
        call assert_equal(msg, 'truncated input', 'errmsg')

        ! invalid UTF-8 in a proto3 string
        call m%parse(pb_to_byte([50_int64, 2_int64, 192_int64, 128_int64]), stat)
        call check(stat /= PB_OK, 'invalid utf-8 rejected')

        ! submessage length runs past its parent
        call m%parse(pb_to_byte([74_int64, 5_int64, 8_int64, 1_int64]), stat)
        call assert_equal(stat, PB_ERR_TRUNCATED, 'submessage too long')

        ! field inside a submessage that crosses the submessage boundary
        call m%parse(pb_to_byte([74_int64, 1_int64, 8_int64, 1_int64]), stat)
        call check(stat /= PB_OK, 'field crosses submessage boundary')
    end subroutine test_errors

    function nested(depth) result(bytes)
        integer, intent(in) :: depth
        integer(int8), allocatable :: bytes(:)
        type(pb_output) :: out
        integer :: i
        allocate(bytes(0))
        do i = 1, depth
            call out%clear()
            call pb_write_tag(out, 9_int32, PB_WT_LEN)
            call pb_write_bytes(out, bytes)
            bytes = out%bytes()
        end do
    end function nested

    subroutine test_recursion_limit()
        type(sample) :: m
        integer :: stat
        call m%parse(nested(100), stat)
        call assert_equal(stat, PB_OK, 'nesting 100 accepted')
        call m%parse(nested(101), stat)
        call assert_equal(stat, PB_ERR_RECURSION, 'nesting 101 rejected')
    end subroutine test_recursion_limit

    !> Copies of a recursive message are independent. (gfortran 16 shares the
    !> contents of a scalar recursive `type(T)` component between copies; the
    !> generator declares such components `class(T)` to avoid it.)
    subroutine test_copy()
        type(sample) :: a, b
        type(sample), allocatable :: arr(:)
        a = full_sample()
        allocate(a%child%child)
        a%child%child%nums = [9]
        b = a
        b%child%s = 'CHILD'                 ! same length: no reallocation
        b%child%child%nums(1) = 0
        call assert_equal(a%child%s, 'child', 'copy: child contents not shared')
        call assert_equal(a%child%child%nums(1), 9_int32, 'copy: grandchild contents not shared')
        arr = [a, b, a]
        arr(2)%child%nums(1) = -5
        call assert_equal(b%child%nums(1), 1_int32, 'copy: array element not shared')
        deallocate(arr)
        call b%clear()
        call assert_equal(a%serialize(), a%serialize(), 'copy: original intact after freeing copies')
        call assert_equal(a%child%child%nums(1), 9_int32, 'copy: grandchild intact after freeing copies')
    end subroutine test_copy

    !> Nested messages whose lengths need 2 and 3 bytes (the writer moves the
    !> body after writing it), checked against byte_size and a parse.
    subroutine test_long_nested()
        type(sample) :: m, back
        integer(int8), allocatable :: bytes(:)
        integer :: stat
        allocate(m%child)
        m%child%s = repeat('x', 200)
        allocate(m%child%child)
        m%child%child%s = repeat('y', 70000)
        m%child%child%i32 = 5
        m%i32 = 1
        bytes = m%serialize()
        call assert_equal(size(bytes), m%byte_size(), 'long nested: size matches byte_size')
        call back%parse(bytes, stat)
        call assert_equal(stat, PB_OK, 'long nested: parse')
        call assert_equal(len(back%child%s), 200, 'long nested: 2-byte length')
        call assert_equal(len(back%child%child%s), 70000, 'long nested: 3-byte length')
        call assert_equal(back%child%child%i32, 5_int32, 'long nested: field after long string')
        call assert_equal(back%serialize(), bytes, 'long nested: round trip')
    end subroutine test_long_nested

end program test_sample
