!> Unit tests for the wire-format primitives.
program test_wire
    use pb_runtime
    use pb_assert
    use, intrinsic :: ieee_arithmetic, only: ieee_value, ieee_quiet_nan, ieee_positive_inf, &
        ieee_negative_inf, ieee_is_nan
    implicit none

    call test_varint()
    call test_int32_uint32()
    call test_zigzag()
    call test_fixed()
    call test_float()
    call test_tags()
    call test_length_delimited()
    call test_errors()
    call test_skip()
    call test_sizes()
    call test_utf8()
    call test_repeated()
    call assert_summary()

contains

    function b(list) result(r)
        integer, intent(in) :: list(:)
        integer(int8), allocatable :: r(:)
        r = pb_to_byte(int(list, int64))
    end function b

    function varint_bytes(v) result(r)
        integer(int64), intent(in) :: v
        integer(int8), allocatable :: r(:)
        type(pb_output) :: out
        call pb_write_varint(out, v)
        r = out%bytes()
    end function varint_bytes

    subroutine roundtrip_varint(v, want, name)
        integer(int64), intent(in) :: v
        integer, intent(in) :: want(:)
        character(len=*), intent(in) :: name
        type(pb_input) :: in
        integer(int64) :: got
        integer :: stat
        call assert_equal(varint_bytes(v), b(want), 'encode ' // name)
        call assert_equal(pb_varint_size(v), size(want), 'size ' // name)
        call in%init(b(want))
        call pb_read_varint(in, got, stat)
        call assert_equal(stat, PB_OK, 'decode stat ' // name)
        call assert_equal(got, v, 'decode ' // name)
        call check(in%at_end(), 'consumed ' // name)
    end subroutine roundtrip_varint

    subroutine test_varint()
        call roundtrip_varint(0_int64, [0], '0')
        call roundtrip_varint(1_int64, [1], '1')
        call roundtrip_varint(127_int64, [127], '127')
        call roundtrip_varint(128_int64, [128, 1], '128')
        call roundtrip_varint(300_int64, [172, 2], '300')
        call roundtrip_varint(16383_int64, [255, 127], '16383')
        call roundtrip_varint(16384_int64, [128, 128, 1], '16384')
        call roundtrip_varint(huge(0_int64), [255, 255, 255, 255, 255, 255, 255, 255, 127], 'int64 max')
        call roundtrip_varint(-1_int64, [255, 255, 255, 255, 255, 255, 255, 255, 255, 1], '-1')
        call roundtrip_varint(-huge(0_int64) - 1, [128, 128, 128, 128, 128, 128, 128, 128, 128, 1], 'int64 min')
    end subroutine test_varint

    subroutine test_int32_uint32()
        type(pb_output) :: out
        type(pb_input) :: in
        integer(int32) :: i32
        integer(int64) :: u
        integer :: stat

        ! negative int32 is sign-extended to 10 bytes
        call pb_write_int32(out, -1_int32)
        call assert_equal(out%bytes(), b([255, 255, 255, 255, 255, 255, 255, 255, 255, 1]), 'int32 -1')
        call assert_equal(pb_int32_size(-1_int32), 10, 'int32 -1 size')
        call in%init(out%bytes())
        call pb_read_int32(in, i32, stat)
        call assert_equal(i32, -1_int32, 'int32 -1 decode')

        ! int32 min
        call out%clear()
        call pb_write_int32(out, -huge(0_int32) - 1)
        call in%init(out%bytes())
        call pb_read_int32(in, i32, stat)
        call assert_equal(i32, -huge(0_int32) - 1, 'int32 min round trip')

        ! a 64-bit value read as int32 keeps the low 32 bits (upstream behaviour)
        call in%init(varint_bytes(4294967297_int64))   ! 2**32 + 1
        call pb_read_int32(in, i32, stat)
        call assert_equal(i32, 1_int32, 'int32 truncation')

        ! uint32 max
        call out%clear()
        call pb_write_uint32(out, 4294967295_int64)
        call assert_equal(out%bytes(), b([255, 255, 255, 255, 15]), 'uint32 max')
        call in%init(out%bytes())
        call pb_read_uint32(in, u, stat)
        call assert_equal(u, 4294967295_int64, 'uint32 max decode')

        ! uint32 read of a 10-byte varint keeps the low 32 bits
        call in%init(varint_bytes(-1_int64))
        call pb_read_uint32(in, u, stat)
        call assert_equal(u, 4294967295_int64, 'uint32 from -1')

        call assert_equal(pb_u32(-1_int32), 4294967295_int64, 'pb_u32')
        call assert_equal(pb_low32(4294967295_int64), -1_int32, 'pb_low32')
        call assert_equal(pb_low32(2147483648_int64), -huge(0_int32) - 1, 'pb_low32 min')
    end subroutine test_int32_uint32

    subroutine test_zigzag()
        integer(int32), parameter :: i32min = -huge(0_int32) - 1
        integer(int64), parameter :: i64min = -huge(0_int64) - 1
        type(pb_output) :: out
        type(pb_input) :: in
        integer(int32) :: v32
        integer(int64) :: v64
        integer :: stat

        call assert_equal(pb_zigzag32(0_int32), 0_int32, 'zz32 0')
        call assert_equal(pb_zigzag32(-1_int32), 1_int32, 'zz32 -1')
        call assert_equal(pb_zigzag32(1_int32), 2_int32, 'zz32 1')
        call assert_equal(pb_zigzag32(-2_int32), 3_int32, 'zz32 -2')
        call assert_equal(pb_zigzag32(huge(0_int32)), -2_int32, 'zz32 max')   ! 0xFFFFFFFE
        call assert_equal(pb_zigzag32(i32min), -1_int32, 'zz32 min')          ! 0xFFFFFFFF
        call assert_equal(pb_zigzag64(-1_int64), 1_int64, 'zz64 -1')
        call assert_equal(pb_zigzag64(huge(0_int64)), -2_int64, 'zz64 max')
        call assert_equal(pb_zigzag64(i64min), -1_int64, 'zz64 min')
        call assert_equal(pb_unzigzag32(-1_int32), i32min, 'unzz32 min')
        call assert_equal(pb_unzigzag32(-2_int32), huge(0_int32), 'unzz32 max')
        call assert_equal(pb_unzigzag64(-1_int64), i64min, 'unzz64 min')
        call assert_equal(pb_unzigzag64(3_int64), -2_int64, 'unzz64 3')

        call pb_write_sint32(out, i32min)
        call assert_equal(out%bytes(), b([255, 255, 255, 255, 15]), 'sint32 min bytes')
        call in%init(out%bytes())
        call pb_read_sint32(in, v32, stat)
        call assert_equal(v32, i32min, 'sint32 min round trip')

        call out%clear()
        call pb_write_sint64(out, i64min)
        call in%init(out%bytes())
        call pb_read_sint64(in, v64, stat)
        call assert_equal(v64, i64min, 'sint64 min round trip')
        call assert_equal(pb_sint64_size(i64min), 10, 'sint64 min size')
        call assert_equal(pb_sint32_size(-1_int32), 1, 'sint32 -1 size')
    end subroutine test_zigzag

    subroutine test_fixed()
        type(pb_output) :: out
        type(pb_input) :: in
        integer(int32) :: v32
        integer(int64) :: v64
        integer :: stat

        call pb_write_fixed32(out, 1_int32)
        call pb_write_fixed32(out, -1_int32)
        call pb_write_fixed32(out, int(z'12345678', int32))
        call assert_equal(out%bytes(), b([1,0,0,0, 255,255,255,255, 120,86,52,18]), 'fixed32 bytes')
        call in%init(out%bytes())
        call pb_read_fixed32(in, v32, stat); call assert_equal(v32, 1_int32, 'fixed32 1')
        call pb_read_fixed32(in, v32, stat); call assert_equal(v32, -1_int32, 'fixed32 -1')
        call pb_read_fixed32(in, v32, stat); call assert_equal(v32, int(z'12345678', int32), 'fixed32 pattern')

        call out%clear()
        call pb_write_fixed64(out, int(z'0102030405060708', int64))
        call pb_write_fixed64(out, -huge(0_int64) - 1)
        call assert_equal(out%bytes(), b([8,7,6,5,4,3,2,1, 0,0,0,0,0,0,0,128]), 'fixed64 bytes')
        call in%init(out%bytes())
        call pb_read_fixed64(in, v64, stat)
        call assert_equal(v64, int(z'0102030405060708', int64), 'fixed64 pattern')
        call pb_read_fixed64(in, v64, stat)
        call assert_equal(v64, -huge(0_int64) - 1, 'fixed64 min')
    end subroutine test_fixed

    subroutine test_float()
        type(pb_output) :: out
        type(pb_input) :: in
        real(real32) :: f
        real(real64) :: d
        integer :: stat

        call pb_write_float(out, 1.0_real32)
        call assert_equal(out%bytes(), b([0, 0, 128, 63]), 'float 1.0')
        call out%clear()
        call pb_write_double(out, 1.0_real64)
        call assert_equal(out%bytes(), b([0, 0, 0, 0, 0, 0, 240, 63]), 'double 1.0')

        call out%clear()
        call pb_write_float(out, ieee_value(f, ieee_quiet_nan))
        call pb_write_float(out, ieee_value(f, ieee_positive_inf))
        call pb_write_float(out, -0.0_real32)
        call pb_write_double(out, ieee_value(d, ieee_quiet_nan))
        call pb_write_double(out, ieee_value(d, ieee_negative_inf))
        call pb_write_double(out, huge(d))
        call in%init(out%bytes())
        call pb_read_float(in, f, stat);  call check(ieee_is_nan(f), 'float NaN')
        call pb_read_float(in, f, stat);  call check(f == ieee_value(f, ieee_positive_inf), 'float +Inf')
        call pb_read_float(in, f, stat);  call check(transfer(f, 0_int32) == ibset(0_int32, 31), 'float -0')
        call pb_read_double(in, d, stat); call check(ieee_is_nan(d), 'double NaN')
        call pb_read_double(in, d, stat); call check(d == ieee_value(d, ieee_negative_inf), 'double -Inf')
        call pb_read_double(in, d, stat); call check(d == huge(d), 'double max')
        call check(in%at_end(), 'float/double consumed')
    end subroutine test_float

    subroutine test_tags()
        type(pb_output) :: out
        type(pb_input) :: in
        integer(int32) :: field
        integer :: wt, stat

        call pb_write_tag(out, 1_int32, PB_WT_VARINT)
        call assert_equal(out%bytes(), b([8]), 'tag 1/varint')
        call out%clear()
        call pb_write_tag(out, PB_FIELD_MAX, PB_WT_LEN)
        call assert_equal(out%bytes(), b([250, 255, 255, 255, 15]), 'tag max/len')
        call assert_equal(pb_tag_size(PB_FIELD_MAX), 5, 'tag max size')
        call assert_equal(pb_tag_size(15_int32), 1, 'tag 15 size')
        call assert_equal(pb_tag_size(16_int32), 2, 'tag 16 size')
        call in%init(out%bytes())
        call pb_read_tag(in, field, wt, stat)
        call assert_equal(stat, PB_OK, 'tag max stat')
        call assert_equal(field, PB_FIELD_MAX, 'tag max field')
        call assert_equal(wt, PB_WT_LEN, 'tag max wire type')

        call in%init(b([0]))
        call pb_read_tag(in, field, wt, stat)
        call assert_equal(stat, PB_ERR_TAG, 'field 0 rejected')
        call in%init(b([14]))    ! field 1, wire type 6
        call pb_read_tag(in, field, wt, stat)
        call assert_equal(stat, PB_ERR_WIRE_TYPE, 'wire type 6 rejected')
        call in%init(b([15]))    ! field 1, wire type 7
        call pb_read_tag(in, field, wt, stat)
        call assert_equal(stat, PB_ERR_WIRE_TYPE, 'wire type 7 rejected')
        call in%init(varint_bytes(ishft(1_int64, 32) + 8))
        call pb_read_tag(in, field, wt, stat)
        call assert_equal(stat, PB_ERR_TAG, 'tag above 32 bits rejected')
        call in%init(b([136, 128, 128, 128, 128, 128, 128, 128, 0]))   ! field 1 varint, padded to 9 bytes
        call pb_read_tag(in, field, wt, stat)
        call assert_equal(stat, PB_ERR_TAG, 'overlong tag rejected')
        call in%init(b([136, 128, 128, 128, 0]))                       ! padded to 5 bytes: allowed
        call pb_read_tag(in, field, wt, stat)
        call assert_equal(stat, PB_OK, '5-byte tag accepted')
        call assert_equal(field, 1_int32, '5-byte tag field')

        call check(pb_valid_field_number(1_int32), 'field 1 valid')
        call check(pb_valid_field_number(PB_FIELD_MAX), 'field max valid')
        call check(.not. pb_valid_field_number(0_int32), 'field 0 invalid')
        call check(.not. pb_valid_field_number(PB_FIELD_MAX + 1), 'field max+1 invalid')
        call check(.not. pb_valid_field_number(19000_int32), 'field 19000 reserved')
        call check(.not. pb_valid_field_number(19999_int32), 'field 19999 reserved')
        call check(pb_valid_field_number(20000_int32), 'field 20000 valid')
    end subroutine test_tags

    subroutine test_length_delimited()
        type(pb_output) :: out
        type(pb_input) :: in
        character(len=:), allocatable :: s
        integer(int8), allocatable :: raw(:)
        integer :: stat

        call pb_write_string(out, 'testing')
        call pb_write_string(out, '')
        call pb_write_bytes(out, b([0, 255, 128]))
        call assert_equal(out%bytes(), &
            b([7, 116, 101, 115, 116, 105, 110, 103, 0, 3, 0, 255, 128]), 'string/bytes encoding')
        call assert_equal(pb_string_size('testing'), 8, 'string size')
        call in%init(out%bytes())
        call pb_read_string(in, s, stat, check_utf8=.true.)
        call assert_equal(s, 'testing', 'string decode')
        call pb_read_string(in, s, stat)
        call assert_equal(s, '', 'empty string decode')
        call pb_read_bytes(in, raw, stat)
        call assert_equal(raw, b([0, 255, 128]), 'bytes decode')
        call check(in%at_end(), 'length-delimited consumed')

        ! invalid UTF-8 is rejected only when asked
        call in%init(b([2, 192, 128]))
        call pb_read_string(in, s, stat, check_utf8=.true.)
        call check(stat /= PB_OK, 'invalid utf-8 rejected')
        call in%init(b([2, 192, 128]))
        call pb_read_string(in, s, stat)
        call assert_equal(stat, PB_OK, 'invalid utf-8 accepted without check')
    end subroutine test_length_delimited

    subroutine test_errors()
        type(pb_input) :: in
        integer(int64) :: v
        integer(int32) :: v32
        integer :: stat, n, old

        call in%init(b([128]))
        call pb_read_varint(in, v, stat)
        call assert_equal(stat, PB_ERR_TRUNCATED, 'truncated varint')

        call in%init([integer(int8) ::])
        call pb_read_varint(in, v, stat)
        call assert_equal(stat, PB_ERR_TRUNCATED, 'empty varint')

        call in%init(b([128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 1]))
        call pb_read_varint(in, v, stat)
        call assert_equal(stat, PB_ERR_VARINT, 'overlong varint (11 bytes)')

        ! 10th byte with high bits set beyond 64: upstream discards them
        call in%init(b([255, 255, 255, 255, 255, 255, 255, 255, 255, 127]))
        call pb_read_varint(in, v, stat)
        call assert_equal(stat, PB_OK, '10-byte varint with extra bits')
        call assert_equal(v, -1_int64, '10-byte varint value')

        ! non-minimal encodings are valid
        call in%init(b([128, 0]))
        call pb_read_varint(in, v, stat)
        call assert_equal(v, 0_int64, 'non-minimal zero')

        call in%init(b([1, 2, 3]))
        call pb_read_fixed32(in, v32, stat)
        call assert_equal(stat, PB_ERR_TRUNCATED, 'truncated fixed32')
        call in%init(b([1, 2, 3, 4, 5, 6, 7]))
        call pb_read_fixed64(in, v, stat)
        call assert_equal(stat, PB_ERR_TRUNCATED, 'truncated fixed64')

        call in%init(b([5, 1, 2]))
        call pb_read_length(in, n, stat)
        call assert_equal(stat, PB_ERR_TRUNCATED, 'length beyond input')

        call in%init(varint_bytes(-1_int64))
        call pb_read_length(in, n, stat)
        call assert_equal(stat, PB_ERR_LENGTH, 'negative length')

        ! limits confine reads
        call in%init(b([1, 2, 3, 4]))
        call in%push_limit(2, old, stat)
        call assert_equal(in%remaining(), 2, 'remaining under limit')
        call pb_read_fixed32(in, v32, stat)
        call assert_equal(stat, PB_ERR_TRUNCATED, 'read past pushed limit')
        call in%pop_limit(old)
        call assert_equal(in%remaining(), 4, 'remaining after pop')
        call in%push_limit(5, old, stat)
        call assert_equal(stat, PB_ERR_TRUNCATED, 'push limit beyond input')
    end subroutine test_errors

    subroutine skip_one(bytes, want_stat, want_pos, name)
        integer, intent(in) :: bytes(:)
        integer, intent(in) :: want_stat, want_pos
        character(len=*), intent(in) :: name
        type(pb_input) :: in
        integer(int32) :: field
        integer :: wt, stat
        call in%init(b(bytes))
        call pb_read_tag(in, field, wt, stat)
        if (stat == PB_OK) call pb_skip_field(in, field, wt, stat)
        call assert_equal(stat, want_stat, 'skip stat ' // name)
        if (want_stat == PB_OK) call assert_equal(in%pos, want_pos, 'skip pos ' // name)
    end subroutine skip_one

    subroutine test_skip()
        integer :: i
        integer, allocatable :: deep(:)
        call skip_one([8, 150, 1, 99], PB_OK, 4, 'varint')
        call skip_one([9, 1, 2, 3, 4, 5, 6, 7, 8, 99], PB_OK, 10, 'i64')
        call skip_one([13, 1, 2, 3, 4, 99], PB_OK, 6, 'i32')
        call skip_one([10, 2, 1, 2, 99], PB_OK, 5, 'len')
        ! group 1 containing varint field 2 and a nested group 3, then end group 1
        call skip_one([11, 16, 1, 27, 8, 5, 28, 12, 99], PB_OK, 9, 'group')
        call skip_one([11, 16, 1, 20], PB_ERR_GROUP, 0, 'mismatched end group')
        call skip_one([11, 16, 1], PB_ERR_TRUNCATED, 0, 'unterminated group')
        call skip_one([12], PB_ERR_GROUP, 0, 'unexpected end group')
        call skip_one([9, 1, 2], PB_ERR_TRUNCATED, 0, 'truncated i64')
        call skip_one([10, 5, 1], PB_ERR_TRUNCATED, 0, 'truncated len')

        ! 101 nested groups exceeds the default recursion limit of 100
        deep = [(11, i = 1, 101), (12, i = 1, 101)]
        call skip_one(deep, PB_ERR_RECURSION, 0, 'recursion limit')
        deep = [(11, i = 1, 100), (12, i = 1, 100)]
        call skip_one(deep, PB_OK, 201, 'recursion at limit')
    end subroutine test_skip

    subroutine test_sizes()
        integer(int64), parameter :: vals(*) = [0_int64, 1_int64, 127_int64, 128_int64, &
            2097151_int64, 2097152_int64, huge(0_int64), -1_int64, -huge(0_int64) - 1]
        integer :: i
        do i = 1, size(vals)
            call assert_equal(pb_varint_size(vals(i)), size(varint_bytes(vals(i))), 'varint size matches')
        end do
        call assert_equal(pb_bytes_size(127), 128, 'bytes size 127')
        call assert_equal(pb_bytes_size(128), 130, 'bytes size 128')
    end subroutine test_sizes

    subroutine test_utf8()
        call check(pb_valid_utf8(b([104, 105])), 'utf8 ascii')
        call check(pb_valid_utf8([integer(int8) ::]), 'utf8 empty')
        call check(pb_valid_utf8(b([195, 169])), 'utf8 2-byte')
        call check(pb_valid_utf8(b([226, 130, 172])), 'utf8 3-byte')
        call check(pb_valid_utf8(b([240, 159, 152, 128])), 'utf8 4-byte')
        call check(.not. pb_valid_utf8(b([192, 128])), 'utf8 overlong 2-byte')
        call check(.not. pb_valid_utf8(b([224, 128, 128])), 'utf8 overlong 3-byte')
        call check(.not. pb_valid_utf8(b([237, 160, 128])), 'utf8 surrogate')
        call check(.not. pb_valid_utf8(b([244, 144, 128, 128])), 'utf8 above U+10FFFF')
        call check(.not. pb_valid_utf8(b([226, 130])), 'utf8 truncated')
        call check(.not. pb_valid_utf8(b([128])), 'utf8 lone continuation')
        call check(.not. pb_valid_utf8(b([255])), 'utf8 0xFF')
    end subroutine test_utf8

    subroutine test_repeated()
        integer(int32), allocatable :: a(:)
        type(pb_output) :: out
        integer :: n, i
        n = 0
        do i = 1, 1000
            call pb_push(a, n, int(i, int32))
        end do
        call pb_shrink(a, n)
        call assert_equal(size(a), 1000, 'push 1000 size')
        call check(all(a == [(int(i, int32), i = 1, 1000)]), 'push 1000 values')

        ! output buffer growth
        do i = 1, 10000
            call pb_write_varint(out, 300_int64)
        end do
        call assert_equal(out%n, 20000, 'output growth')
        call check(all(out%data(1:out%n:2) == pb_to_byte(172_int64)), 'output growth content')
    end subroutine test_repeated

end program test_wire
