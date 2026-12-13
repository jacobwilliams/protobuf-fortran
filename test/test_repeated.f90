!> Repeated scalars of every type, packed and unpacked (test/protos/repeated_test.proto),
!> large maps with repeated keys, and runtime helpers not reached through
!> generated code (pb_push / pb_shrink / pb_reserve on every element type,
!> pb_error_message, string/bytes conversion).
program test_repeated
    use pb_runtime
    use pb_assert
    use pbrep_repeated_test_pb, only: packed, unpacked, maps, maps_by_id_entry, maps_by_name_entry, &
        maps_blobs_entry, maps_flags_entry, E_ZERO, E_ONE, E_BIG
    implicit none

    integer(int32), parameter :: I32MIN = -huge(0_int32) - 1
    integer(int64), parameter :: I64MIN = -huge(0_int64) - 1

    call test_golden_packed()
    call test_golden_unpacked()
    call test_cross_parse()
    call test_empty()
    call test_truncated_packed()
    call test_large_int_map()
    call test_large_string_map()
    call test_colliding_keys()
    call test_small_maps()
    call test_push_shrink()
    call test_reserve()
    call test_error_messages()
    call test_string_bytes()
    call test_sizes()
    call assert_summary()

contains

    !> The values in test/data/{packed,unpacked}_full.txtpb.
    subroutine fill_packed(m)
        type(packed), intent(out) :: m
        m%i32 = [0_int32, 1_int32, -1_int32, 127_int32, 128_int32, huge(0_int32), I32MIN]
        m%i64 = [0_int64, -1_int64, huge(0_int64), I64MIN]
        m%u32 = [0_int64, 1_int64, 4294967295_int64]
        m%u64 = [0_int64, 1_int64, -1_int64]
        m%s32 = [0_int32, -1_int32, 1_int32, huge(0_int32), I32MIN]
        m%s64 = [0_int64, -1_int64, 1_int64, huge(0_int64), I64MIN]
        m%f32 = [0_int64, 1_int64, 4294967295_int64]
        m%f64 = [0_int64, 1_int64, -1_int64]
        m%sf32 = [0_int32, -1_int32, huge(0_int32), I32MIN]
        m%sf64 = [0_int64, -1_int64, huge(0_int64), I64MIN]
        m%flt = [0.0_real32, 1.5_real32, -0.25_real32, 1e30_real32]
        m%dbl = [0.0_real64, 1.5_real64, -0.25_real64, 1e300_real64]
        m%b = [.true., .false., .true.]
        m%e = [E_ZERO, E_ONE, E_BIG]
    end subroutine fill_packed

    subroutine fill_unpacked(m)
        type(unpacked), intent(out) :: m
        type(packed) :: p
        call fill_packed(p)
        m%i32 = p%i32;  m%i64 = p%i64;  m%u32 = p%u32;  m%u64 = p%u64
        m%s32 = p%s32;  m%s64 = p%s64;  m%f32 = p%f32;  m%f64 = p%f64
        m%sf32 = p%sf32; m%sf64 = p%sf64; m%flt = p%flt; m%dbl = p%dbl
        m%b = p%b;      m%e = p%e
    end subroutine fill_unpacked

    !> Every field of a parsed message (packed or unpacked type) equals fill_packed.
    subroutine check_values(i32, i64, u32, u64, s32, s64, f32, f64, sf32, sf64, flt, dbl, b, e, name)
        integer(int32), intent(in) :: i32(:), s32(:), sf32(:), e(:)
        integer(int64), intent(in) :: i64(:), u32(:), u64(:), s64(:), f32(:), f64(:), sf64(:)
        real(real32), intent(in) :: flt(:)
        real(real64), intent(in) :: dbl(:)
        logical, intent(in) :: b(:)
        character(len=*), intent(in) :: name
        type(packed) :: w
        call fill_packed(w)
        call check(same32(i32, w%i32), name // ' int32')
        call check(same64(i64, w%i64), name // ' int64')
        call check(same64(u32, w%u32), name // ' uint32')
        call check(same64(u64, w%u64), name // ' uint64')
        call check(same32(s32, w%s32), name // ' sint32')
        call check(same64(s64, w%s64), name // ' sint64')
        call check(same64(f32, w%f32), name // ' fixed32')
        call check(same64(f64, w%f64), name // ' fixed64')
        call check(same32(sf32, w%sf32), name // ' sfixed32')
        call check(same64(sf64, w%sf64), name // ' sfixed64')
        call check(size(flt) == size(w%flt), name // ' float size')
        if (size(flt) == size(w%flt)) call check(all(flt == w%flt), name // ' float')
        call check(size(dbl) == size(w%dbl), name // ' double size')
        if (size(dbl) == size(w%dbl)) call check(all(dbl == w%dbl), name // ' double')
        call check(size(b) == size(w%b), name // ' bool size')
        if (size(b) == size(w%b)) call check(all(b .eqv. w%b), name // ' bool')
        call check(same32(e, w%e), name // ' enum')
    end subroutine check_values

    logical function same32(a, b)
        integer(int32), intent(in) :: a(:), b(:)
        same32 = size(a) == size(b)
        if (same32) same32 = all(a == b)
    end function same32

    logical function same64(a, b)
        integer(int64), intent(in) :: a(:), b(:)
        same64 = size(a) == size(b)
        if (same64) same64 = all(a == b)
    end function same64

    subroutine test_golden_packed()
        type(packed) :: m, back
        integer(int8), allocatable :: want(:)
        integer :: stat
        call read_file_bytes('test/data/packed_full.bin', want)
        call fill_packed(m)
        call assert_equal(m%serialize(), want, 'packed: serialize matches protoc')
        call assert_equal(m%byte_size(), size(want), 'packed: byte_size')
        call back%parse(want, stat)
        call assert_equal(stat, PB_OK, 'packed: parse protoc bytes')
        call check_values(back%i32, back%i64, back%u32, back%u64, back%s32, back%s64, back%f32, back%f64, &
            back%sf32, back%sf64, back%flt, back%dbl, back%b, back%e, 'packed')
    end subroutine test_golden_packed

    subroutine test_golden_unpacked()
        type(unpacked) :: m, back
        integer(int8), allocatable :: want(:)
        integer :: stat
        call read_file_bytes('test/data/unpacked_full.bin', want)
        call fill_unpacked(m)
        call assert_equal(m%serialize(), want, 'unpacked: serialize matches protoc')
        call assert_equal(m%byte_size(), size(want), 'unpacked: byte_size')
        call back%parse(want, stat)
        call assert_equal(stat, PB_OK, 'unpacked: parse protoc bytes')
        call check_values(back%i32, back%i64, back%u32, back%u64, back%s32, back%s64, back%f32, back%f64, &
            back%sf32, back%sf64, back%flt, back%dbl, back%b, back%e, 'unpacked')
    end subroutine test_golden_unpacked

    !> Parsers accept both encodings, whichever the field declares.
    subroutine test_cross_parse()
        type(packed) :: p
        type(unpacked) :: u
        integer(int8), allocatable :: bytes(:)
        integer :: stat
        call read_file_bytes('test/data/unpacked_full.bin', bytes)
        call p%parse(bytes, stat)
        call assert_equal(stat, PB_OK, 'packed field reads unpacked')
        call check_values(p%i32, p%i64, p%u32, p%u64, p%s32, p%s64, p%f32, p%f64, &
            p%sf32, p%sf64, p%flt, p%dbl, p%b, p%e, 'packed<-unpacked')
        call read_file_bytes('test/data/packed_full.bin', bytes)
        call u%parse(bytes, stat)
        call assert_equal(stat, PB_OK, 'unpacked field reads packed')
        call check_values(u%i32, u%i64, u%u32, u%u64, u%s32, u%s64, u%f32, u%f64, &
            u%sf32, u%sf64, u%flt, u%dbl, u%b, u%e, 'unpacked<-packed')

        ! Both encodings of the same field in one message: values are concatenated.
        bytes = [p%serialize(), u%serialize()]
        call p%parse(bytes, stat)
        call assert_equal(stat, PB_OK, 'mixed encodings')
        call assert_equal(size(p%i32), 14, 'mixed encodings: int32 count')
        call assert_equal(size(p%dbl), 8, 'mixed encodings: double count')
        call assert_equal(size(p%b), 6, 'mixed encodings: bool count')
    end subroutine test_cross_parse

    subroutine test_empty()
        type(packed) :: p
        type(unpacked) :: u
        integer(int8), allocatable :: bytes(:)
        integer :: stat
        bytes = p%serialize()
        call assert_equal(size(bytes), 0, 'empty packed message')
        bytes = u%serialize()
        call assert_equal(size(bytes), 0, 'empty unpacked message')
        ! a packed field with length 0 is valid and adds nothing
        call p%parse([int(z'0A', int8), 0_int8, int(z'5A', int8), 0_int8], stat)
        call assert_equal(stat, PB_OK, 'zero-length packed run')
        call assert_equal(size(p%i32), 0, 'zero-length packed run: int32')
        call assert_equal(size(p%flt), 0, 'zero-length packed run: float')
    end subroutine test_empty

    !> Packed runs that end inside a value, or claim more bytes than exist.
    subroutine test_truncated_packed()
        type(packed) :: p
        integer :: field, stat
        integer(int8), allocatable :: bytes(:)
        character(len=8) :: tag
        integer, parameter :: fixed4(*) = [7, 9, 11], fixed8(*) = [8, 10, 12]
        do field = 1, 14
            write(tag, '(i0)') field
            if (any(field == fixed4) .or. any(field == fixed8)) then
                ! length 3: not a whole number of 4- or 8-byte values
                bytes = [key(field), 3_int8, 1_int8, 2_int8, 3_int8]
            else
                ! a varint whose last byte still has the continuation bit
                bytes = [key(field), 2_int8, 1_int8, int(z'80', int8)]
            end if
            call p%parse(bytes, stat)
            call check(stat /= PB_OK, 'truncated packed value, field ' // trim(tag))
            ! length prefix larger than the input
            bytes = [key(field), 9_int8, 1_int8]
            call p%parse(bytes, stat)
            call check(stat /= PB_OK, 'packed length past the end, field ' // trim(tag))
        end do
        ! 7 bytes for doubles: one whole value and three left over
        call p%parse([key(12), 7_int8, 0_int8, 0_int8, 0_int8, 0_int8, 0_int8, 0_int8, 0_int8], stat)
        call assert_equal(stat, PB_ERR_TRUNCATED, 'packed double: partial trailing value')
    end subroutine test_truncated_packed

    !> Tag byte for a length-delimited field (1..15).
    integer(int8) function key(field)
        integer, intent(in) :: field
        key = int(field*8 + PB_WT_LEN, int8)
    end function key

    !> More than 16 entries takes the sorting path; repeated keys keep the last value.
    subroutine test_large_int_map()
        type(maps) :: m, back
        integer :: i, stat, n
        character(len=8) :: v
        allocate(m%by_id(60))
        do i = 1, 50
            write(v, '(a,i0)') 'v', i
            m%by_id(i) = maps_by_id_entry(key=int(51 - i, int32), value=trim(v))   ! keys 50..1
        end do
        do i = 51, 60
            m%by_id(i) = maps_by_id_entry(key=int(2*(i - 50), int32), value='new')  ! 2, 4, .., 20 again
        end do
        allocate(m%blobs(40))
        do i = 1, 40
            m%blobs(i)%key = merge(I64MIN + i, huge(0_int64) - mod(i, 20), i <= 20)   ! 20 repeated keys
            m%blobs(i)%value = [int(i, int8)]
        end do
        call back%parse(m%serialize(), stat)
        call assert_equal(stat, PB_OK, 'large int map: parse')
        call assert_equal(size(back%by_id), 50, 'large int map: one entry per key')
        n = 0
        do i = 1, size(back%by_id)
            associate (e => back%by_id(i))
                write(v, '(a,i0)') 'v', 51 - e%key
                if (e%key <= 20 .and. mod(e%key, 2) == 0) then
                    if (e%value == 'new') n = n + 1
                else
                    if (e%value == trim(v)) n = n + 1
                end if
            end associate
        end do
        call assert_equal(n, 50, 'large int map: last value wins')
        call assert_equal(size(back%blobs), 40, 'large int64 map: distinct keys kept')

        do i = 21, 40
            m%blobs(i)%key = m%blobs(i - 20)%key        ! now every key appears twice
        end do
        call back%parse(m%serialize(), stat)
        call assert_equal(size(back%blobs), 20, 'large int64 map: repeated keys removed')
        n = 0
        do i = 1, size(back%blobs)
            if (back%blobs(i)%value(1) == int(back%blobs(i)%key - I64MIN + 20, int8)) n = n + 1
        end do
        call assert_equal(n, 20, 'large int64 map: last value wins')
    end subroutine test_large_int_map

    subroutine test_large_string_map()
        type(maps) :: m, back
        integer :: i, stat, n
        character(len=8) :: k
        allocate(m%by_name(45))
        do i = 1, 40
            write(k, '(a,i2.2)') 'k', mod(i * 7, 40)   ! all 40 keys, out of order
            m%by_name(i) = maps_by_name_entry(key=trim(k), value=int(i, int32))
        end do
        m%by_name(41) = maps_by_name_entry(key='k05', value=-1_int32)
        m%by_name(42) = maps_by_name_entry(key='k05 ', value=-2_int32)   ! differs only by a blank
        m%by_name(43) = maps_by_name_entry(key='', value=-3_int32)
        m%by_name(44) = maps_by_name_entry(key='k05', value=-4_int32)
        m%by_name(45) = maps_by_name_entry(key='', value=-5_int32)
        call back%parse(m%serialize(), stat)
        call assert_equal(stat, PB_OK, 'large string map: parse')
        call assert_equal(size(back%by_name), 42, 'large string map: one entry per key')
        n = 0
        do i = 1, size(back%by_name)
            select case (back%by_name(i)%key)
            case ('k05')
                ! Fortran's == ignores trailing blanks, so check the length too
                if (len(back%by_name(i)%key) == 3) then
                    call assert_equal(back%by_name(i)%value, -4_int32, 'large string map: k05 last value')
                else
                    call assert_equal(back%by_name(i)%value, -2_int32, 'large string map: "k05 " kept apart')
                end if
                n = n + 1
            case ('')
                call assert_equal(back%by_name(i)%value, -5_int32, 'large string map: empty key last value')
            end select
        end do
        call assert_equal(n, 2, 'large string map: k05 and "k05 " both present')
    end subroutine test_large_string_map

    !> String keys whose hashes are equal (pb_string_hash is FNV-1a, so pairs
    !> that collide from the same state combine into 2**k colliding keys). A
    !> few are told apart by comparing them; many make dedupe sort instead.
    subroutine test_colliding_keys()
        character(len=4), parameter :: a(4) = ['l9On', 'mCCn', 'lCCn', 'lCCn']
        character(len=4), parameter :: b(4) = ['H8aa', 'q2aa', 'p2aa', 'p2aa']
        character(len=16) :: keys(16)
        character(len=8) :: k
        type(maps) :: m, back
        character(len=:), allocatable :: k1, ki
        integer :: i, stat
        logical :: same
        do i = 0, 15
            keys(i + 1) = merge(a(1), b(1), btest(i, 0)) // merge(a(2), b(2), btest(i, 1)) // &
                merge(a(3), b(3), btest(i, 2)) // merge(a(4), b(4), btest(i, 3))
        end do
        k1 = keys(1)
        same = .true.
        do i = 2, 16
            ki = keys(i)
            if (pb_string_hash(ki) /= pb_string_hash(k1)) same = .false.
        end do
        call check(same, 'colliding keys: equal hashes')

        ! two colliding keys among others: compared, both kept
        allocate(m%by_name(23))
        do i = 1, 20
            write(k, '(a,i2.2)') 'k', i
            m%by_name(i) = maps_by_name_entry(key=trim(k), value=int(i, int32))
        end do
        m%by_name(21) = maps_by_name_entry(key=keys(1), value=-1_int32)
        m%by_name(22) = maps_by_name_entry(key=keys(2), value=-2_int32)
        m%by_name(23) = maps_by_name_entry(key='k03', value=-3_int32)
        call back%parse(m%serialize(), stat)
        call assert_equal(stat, PB_OK, 'colliding keys, few: parse')
        call assert_equal(size(back%by_name), 22, 'colliding keys, few: one entry per key')
        ! the later entry of a repeated key is the one kept, so k03 moves to the end
        call assert_equal(back%by_name(20)%key, keys(1), 'colliding keys, few: first kept')
        call assert_equal(back%by_name(21)%key, keys(2), 'colliding keys, few: second kept')
        call assert_equal(back%by_name(21)%value, -2_int32, 'colliding keys, few: value')
        call assert_equal(back%by_name(22)%key, 'k03', 'colliding keys, few: repeated key')
        call assert_equal(back%by_name(22)%value, -3_int32, 'colliding keys, few: repeated key has its last value')

        ! sixteen colliding keys, two of them repeated: dedupe falls back to sorting
        deallocate(m%by_name)
        allocate(m%by_name(18))
        do i = 1, 16
            m%by_name(i) = maps_by_name_entry(key=keys(i), value=int(i, int32))
        end do
        m%by_name(17) = maps_by_name_entry(key=keys(1), value=100_int32)
        m%by_name(18) = maps_by_name_entry(key=keys(16), value=200_int32)
        call back%parse(m%serialize(), stat)
        call assert_equal(stat, PB_OK, 'colliding keys, many: parse')
        call assert_equal(size(back%by_name), 16, 'colliding keys, many: one entry per key')
        do i = 1, size(back%by_name)
            if (back%by_name(i)%key == keys(1)) call assert_equal(back%by_name(i)%value, 100_int32, &
                'colliding keys, many: last value of a repeated key')
            if (back%by_name(i)%key == keys(16)) call assert_equal(back%by_name(i)%value, 200_int32, &
                'colliding keys, many: last value of another repeated key')
        end do
    end subroutine test_colliding_keys

    subroutine test_small_maps()
        type(maps) :: m, back
        integer :: stat
        m%flags = [maps_flags_entry(key=.true., value=1.0_real64), maps_flags_entry(key=.false., value=2.0_real64), &
                   maps_flags_entry(key=.true., value=3.0_real64)]
        call back%parse(m%serialize(), stat)
        call assert_equal(stat, PB_OK, 'bool map: parse')
        call assert_equal(size(back%flags), 2, 'bool map: two keys')
        call check(all(merge(back%flags%value == 3.0_real64, back%flags%value == 2.0_real64, back%flags%key)), &
            'bool map: last value wins')
    end subroutine test_small_maps

    subroutine test_push_shrink()
        integer(int32), allocatable :: a32(:)
        integer(int64), allocatable :: a64(:)
        real(real32), allocatable :: r32(:)
        real(real64), allocatable :: r64(:)
        logical, allocatable :: l(:)
        type(pb_string), allocatable :: s(:)
        type(pb_bytes), allocatable :: b(:)
        integer :: i, n32, n64, nr32, nr64, nl, ns, nb
        character(len=4) :: t

        n32 = 0; n64 = 0; nr32 = 0; nr64 = 0; nl = 0; ns = 0; nb = 0
        do i = 1, 20          ! past the initial 8 elements, so storage grows twice
            write(t, '(i0)') i
            call pb_push(a32, n32, int(i, int32))
            call pb_push(a64, n64, int(-i, int64))
            call pb_push(r32, nr32, real(i, real32))
            call pb_push(r64, nr64, real(i, real64) / 2)
            call pb_push(l, nl, mod(i, 2) == 0)
            call pb_push(s, ns, trim(t))
            call pb_push(b, nb, [int(i, int8), int(i, int8)])
        end do
        call check(size(a32) >= 20 .and. size(s) >= 20, 'push: storage grew')
        call pb_shrink(a32, n32);  call pb_shrink(a64, n64)
        call pb_shrink(r32, nr32); call pb_shrink(r64, nr64)
        call pb_shrink(l, nl);     call pb_shrink(s, ns);  call pb_shrink(b, nb)
        call check(size(a32) == 20 .and. size(a64) == 20 .and. size(r32) == 20 .and. size(r64) == 20 &
            .and. size(l) == 20 .and. size(s) == 20 .and. size(b) == 20, 'shrink: exact sizes')
        call check(all(a32 == [(int(i, int32), i = 1, 20)]), 'push/shrink int32')
        call check(all(a64 == [(int(-i, int64), i = 1, 20)]), 'push/shrink int64')
        call check(all(r32 == [(real(i, real32), i = 1, 20)]), 'push/shrink real32')
        call check(all(r64 == [(real(i, real64) / 2, i = 1, 20)]), 'push/shrink real64')
        call check(count(l) == 10 .and. l(2) .and. .not. l(1), 'push/shrink logical')
        call check(s(1)%s == '1' .and. s(20)%s == '20', 'push/shrink string')
        call check(all(b(20)%b == 20_int8) .and. size(b(7)%b) == 2, 'push/shrink bytes')

        ! shrinking to zero, and of an unallocated array
        n32 = 0
        call pb_shrink(a32, n32)
        call check(allocated(a32) .and. size(a32) == 0, 'shrink to zero')
        deallocate(s)
        ns = 0
        call pb_shrink(s, ns)
        call check(allocated(s), 'shrink unallocated string array')
        if (allocated(s)) call assert_equal(size(s), 0, 'shrink unallocated string array: size')
    end subroutine test_push_shrink

    subroutine test_reserve()
        type(pb_string), allocatable :: s(:)
        type(pb_bytes), allocatable :: b(:)
        call pb_reserve(s, 0, 3)
        call assert_equal(size(s), 3, 'reserve string: first allocation')
        s(1)%s = 'a'; s(2)%s = 'bc'
        call pb_reserve(s, 2, 5)
        call check(size(s) >= 7 .and. s(1)%s == 'a' .and. s(2)%s == 'bc', 'reserve string: grow keeps elements')
        call pb_reserve(s, 2, 1)
        call check(size(s) >= 7, 'reserve string: no shrink')
        call pb_reserve(b, 0, 2)
        call assert_equal(size(b), 2, 'reserve bytes: first allocation')
        b(1)%b = [1_int8, 2_int8]
        call pb_reserve(b, 1, 4)
        call check(size(b) >= 5 .and. size(b(1)%b) == 2, 'reserve bytes: grow keeps elements')
    end subroutine test_reserve

    subroutine test_error_messages()
        character(len=:), allocatable :: msg(:)
        integer, parameter :: codes(*) = [PB_OK, PB_ERR_TRUNCATED, PB_ERR_VARINT, PB_ERR_TAG, PB_ERR_WIRE_TYPE, &
            PB_ERR_LENGTH, PB_ERR_GROUP, PB_ERR_RECURSION, PB_ERR_MISSING_REQUIRED, PB_ERR_IO]
        integer :: i, j
        logical :: distinct
        allocate(character(len=64) :: msg(size(codes)))
        do i = 1, size(codes)
            msg(i) = pb_error_message(codes(i))
            call check(len_trim(msg(i)) > 0, 'error message present')
        end do
        distinct = .true.
        do i = 1, size(codes)
            do j = i + 1, size(codes)
                if (msg(i) == msg(j)) distinct = .false.
            end do
        end do
        call check(distinct, 'error messages distinct')
        call check(len(pb_error_message(12345)) > 0, 'unknown error code has a message')
    end subroutine test_error_messages

    subroutine test_string_bytes()
        integer(int8), allocatable :: b(:)
        character(len=:), allocatable :: s
        b = pb_string_to_bytes('abc')
        call check(all(b == [97_int8, 98_int8, 99_int8]), 'string to bytes')
        s = pb_bytes_to_string(b)
        call check(s == 'abc' .and. len(s) == 3, 'bytes to string')
        b = pb_string_to_bytes('')
        call assert_equal(size(b), 0, 'empty string to bytes')
        s = pb_bytes_to_string(b)
        call assert_equal(len(s), 0, 'empty bytes to string')
        s = pb_bytes_to_string([int(z'C3', int8), int(z'A9', int8)])
        call check(len(s) == 2 .and. pb_valid_utf8(pb_string_to_bytes(s)), 'non-ASCII bytes round trip')
    end subroutine test_string_bytes

    subroutine test_sizes()
        call assert_equal(pb_uint32_size(0_int64), 1, 'uint32 size 0')
        call assert_equal(pb_uint32_size(127_int64), 1, 'uint32 size 127')
        call assert_equal(pb_uint32_size(128_int64), 2, 'uint32 size 128')
        call assert_equal(pb_uint32_size(4294967295_int64), 5, 'uint32 size max')
        call assert_equal(pb_uint32_size(-1_int64), 5, 'uint32 size: only the low 32 bits count')
        call assert_equal(pb_int32_size(-1_int32), 10, 'int32 size negative')
        call assert_equal(pb_sint32_size(-1_int32), 1, 'sint32 size -1')
        call assert_equal(pb_sint64_size(I64MIN), 10, 'sint64 size min')
        call assert_equal(pb_string_size('abc'), 4, 'string field size')
        call assert_equal(pb_tag_size(16_int32), 2, 'tag size field 16')
    end subroutine test_sizes

end program test_repeated
