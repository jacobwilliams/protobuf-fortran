!> Compare hand-driven encoding with bytes produced by `protoc --encode`
!> (test/data/*.bin, regenerate with `pixi run test-data`), and decode them back.
program test_golden
    use pb_runtime
    use pb_assert
    use, intrinsic :: ieee_arithmetic, only: ieee_value, ieee_negative_inf
    implicit none

    integer(int32), parameter :: I32MIN = -huge(0_int32) - 1
    integer(int64), parameter :: I64MIN = -huge(0_int64) - 1
    character(len=*), parameter :: UTF8_STR = 'h' // char(195) // char(169) // 'llo ' // &
        char(226) // char(130) // char(172)

    !> Decoded pbtest.Scalars (see test/protos/wire_test.proto)
    type :: scalars
        integer(int32) :: i32 = 0
        integer(int64) :: i64 = 0, u32 = 0, u64 = 0
        integer(int32) :: s32 = 0
        integer(int64) :: s64 = 0, f32 = 0, f64 = 0
        integer(int32) :: sf32 = 0
        integer(int64) :: sf64 = 0
        real(real32) :: flt = 0
        real(real64) :: dbl = 0
        logical :: b = .false.
        character(len=:), allocatable :: str
        integer(int8), allocatable :: raw(:)
        integer(int32), allocatable :: packed(:)
        integer(int64), allocatable :: unpacked(:)
        integer(int32) :: big_field = 0
    end type scalars

    call test_max()
    call test_min()
    call test_packed_and_unpacked_accepted()
    call test_unknown_roundtrip('test/data/scalars_max.bin')
    call test_unknown_roundtrip('test/data/scalars_min.bin')
    call assert_summary()

contains

    subroutine test_max()
        type(pb_output) :: out
        integer(int8), allocatable :: want(:)
        type(scalars) :: m
        integer(int32), parameter :: packed(*) = [0_int32, 1_int32, 127_int32, 128_int32, -1_int32]
        integer(int64), parameter :: unpacked(*) = [0_int64, -1_int64, 1_int64]
        integer :: i, stat

        call pb_write_tag(out, 1_int32, PB_WT_VARINT);  call pb_write_int32(out, huge(0_int32))
        call pb_write_tag(out, 2_int32, PB_WT_VARINT);  call pb_write_int64(out, huge(0_int64))
        call pb_write_tag(out, 3_int32, PB_WT_VARINT);  call pb_write_uint32(out, 4294967295_int64)
        call pb_write_tag(out, 4_int32, PB_WT_VARINT);  call pb_write_uint64(out, -1_int64)
        call pb_write_tag(out, 5_int32, PB_WT_VARINT);  call pb_write_sint32(out, huge(0_int32))
        call pb_write_tag(out, 6_int32, PB_WT_VARINT);  call pb_write_sint64(out, huge(0_int64))
        call pb_write_tag(out, 7_int32, PB_WT_I32);     call pb_write_fixed32(out, pb_low32(4294967295_int64))
        call pb_write_tag(out, 8_int32, PB_WT_I64);     call pb_write_fixed64(out, -1_int64)
        call pb_write_tag(out, 9_int32, PB_WT_I32);     call pb_write_fixed32(out, huge(0_int32))
        call pb_write_tag(out, 10_int32, PB_WT_I64);    call pb_write_fixed64(out, huge(0_int64))
        call pb_write_tag(out, 11_int32, PB_WT_I32);    call pb_write_float(out, huge(0.0_real32))
        call pb_write_tag(out, 12_int32, PB_WT_I64);    call pb_write_double(out, huge(0.0_real64))
        call pb_write_tag(out, 13_int32, PB_WT_VARINT); call pb_write_bool(out, .true.)
        call pb_write_tag(out, 14_int32, PB_WT_LEN);    call pb_write_string(out, UTF8_STR)
        call pb_write_tag(out, 15_int32, PB_WT_LEN)
        call pb_write_bytes(out, pb_to_byte([0_int64, 1_int64, 255_int64]))
        call pb_write_tag(out, 16_int32, PB_WT_LEN)
        call pb_write_length(out, sum(pb_int32_size(packed)))
        do i = 1, size(packed)
            call pb_write_int32(out, packed(i))
        end do
        do i = 1, size(unpacked)
            call pb_write_tag(out, 17_int32, PB_WT_VARINT)
            call pb_write_sint64(out, unpacked(i))
        end do
        call pb_write_tag(out, PB_FIELD_MAX, PB_WT_VARINT); call pb_write_int32(out, 300_int32)

        call read_file_bytes('test/data/scalars_max.bin', want)
        call assert_equal(out%bytes(), want, 'max: encoding matches protoc')

        call decode(want, m, stat)
        call assert_equal(stat, PB_OK, 'max: decode stat')
        call assert_equal(m%i32, huge(0_int32), 'max: i32')
        call assert_equal(m%i64, huge(0_int64), 'max: i64')
        call assert_equal(m%u32, 4294967295_int64, 'max: u32')
        call assert_equal(m%u64, -1_int64, 'max: u64 bit pattern')
        call assert_equal(m%s32, huge(0_int32), 'max: s32')
        call assert_equal(m%s64, huge(0_int64), 'max: s64')
        call assert_equal(m%f32, 4294967295_int64, 'max: f32')
        call assert_equal(m%f64, -1_int64, 'max: f64 bit pattern')
        call assert_equal(m%sf32, huge(0_int32), 'max: sf32')
        call assert_equal(m%sf64, huge(0_int64), 'max: sf64')
        call check(m%flt == huge(0.0_real32), 'max: flt')
        call check(m%dbl == huge(0.0_real64), 'max: dbl')
        call assert_equal(m%b, .true., 'max: b')
        call assert_equal(m%str, UTF8_STR, 'max: str')
        call assert_equal(m%raw, pb_to_byte([0_int64, 1_int64, 255_int64]), 'max: raw')
        call check(size(m%packed) == size(packed), 'max: packed count')
        if (size(m%packed) == size(packed)) call check(all(m%packed == packed), 'max: packed values')
        call check(size(m%unpacked) == size(unpacked), 'max: unpacked count')
        if (size(m%unpacked) == size(unpacked)) call check(all(m%unpacked == unpacked), 'max: unpacked values')
        call assert_equal(m%big_field, 300_int32, 'max: big_field')
    end subroutine test_max

    subroutine test_min()
        type(pb_output) :: out
        integer(int8), allocatable :: want(:)
        type(scalars) :: m
        integer :: stat

        ! proto3 omits fields that hold their default value (b=false, str="")
        call pb_write_tag(out, 1_int32, PB_WT_VARINT);  call pb_write_int32(out, I32MIN)
        call pb_write_tag(out, 2_int32, PB_WT_VARINT);  call pb_write_int64(out, I64MIN)
        call pb_write_tag(out, 3_int32, PB_WT_VARINT);  call pb_write_uint32(out, 1_int64)
        call pb_write_tag(out, 4_int32, PB_WT_VARINT);  call pb_write_uint64(out, 1_int64)
        call pb_write_tag(out, 5_int32, PB_WT_VARINT);  call pb_write_sint32(out, I32MIN)
        call pb_write_tag(out, 6_int32, PB_WT_VARINT);  call pb_write_sint64(out, I64MIN)
        call pb_write_tag(out, 7_int32, PB_WT_I32);     call pb_write_fixed32(out, 1_int32)
        call pb_write_tag(out, 8_int32, PB_WT_I64);     call pb_write_fixed64(out, 1_int64)
        call pb_write_tag(out, 9_int32, PB_WT_I32);     call pb_write_fixed32(out, I32MIN)
        call pb_write_tag(out, 10_int32, PB_WT_I64);    call pb_write_fixed64(out, I64MIN)
        call pb_write_tag(out, 11_int32, PB_WT_I32)
        call pb_write_float(out, ieee_value(0.0_real32, ieee_negative_inf))
        call pb_write_tag(out, 12_int32, PB_WT_I64);    call pb_write_double(out, -1.5_real64)

        call read_file_bytes('test/data/scalars_min.bin', want)
        call assert_equal(out%bytes(), want, 'min: encoding matches protoc')

        call decode(want, m, stat)
        call assert_equal(stat, PB_OK, 'min: decode stat')
        call assert_equal(m%i32, I32MIN, 'min: i32')
        call assert_equal(m%i64, I64MIN, 'min: i64')
        call assert_equal(m%s32, I32MIN, 'min: s32')
        call assert_equal(m%s64, I64MIN, 'min: s64')
        call assert_equal(m%sf32, I32MIN, 'min: sf32')
        call assert_equal(m%sf64, I64MIN, 'min: sf64')
        call check(m%flt == ieee_value(0.0_real32, ieee_negative_inf), 'min: flt')
        call check(m%dbl == -1.5_real64, 'min: dbl')
        call assert_equal(m%str, '', 'min: str default')
        call assert_equal(size(m%packed), 0, 'min: packed empty')
    end subroutine test_min

    !> Both repeated fields must decode from either the packed or unpacked form.
    subroutine test_packed_and_unpacked_accepted()
        type(pb_output) :: out
        type(scalars) :: m
        integer :: stat

        call pb_write_tag(out, 16_int32, PB_WT_VARINT); call pb_write_int32(out, 7_int32)   ! unpacked
        call pb_write_tag(out, 16_int32, PB_WT_LEN)                                          ! packed
        call pb_write_length(out, 2)
        call pb_write_int32(out, 8_int32); call pb_write_int32(out, 9_int32)
        call pb_write_tag(out, 17_int32, PB_WT_LEN)                                          ! packed
        call pb_write_length(out, 2)
        call pb_write_sint64(out, -1_int64); call pb_write_sint64(out, 1_int64)
        call pb_write_tag(out, 17_int32, PB_WT_VARINT); call pb_write_sint64(out, -2_int64)  ! unpacked

        call decode(out%bytes(), m, stat)
        call assert_equal(stat, PB_OK, 'mixed packing: stat')
        call check(size(m%packed) == 3, 'mixed packing: int32 count')
        if (size(m%packed) == 3) call check(all(m%packed == [7, 8, 9]), 'mixed packing: int32 values')
        call check(size(m%unpacked) == 3, 'mixed packing: sint64 count')
        if (size(m%unpacked) == 3) call check(all(m%unpacked == [-1, 1, -2]), 'mixed packing: sint64 values')
    end subroutine test_packed_and_unpacked_accepted

    !> Parse keeping only field 1, store the rest as unknown fields, and check that
    !> writing field 1 followed by the unknown bytes reproduces the input exactly.
    subroutine test_unknown_roundtrip(path)
        character(len=*), intent(in) :: path
        integer(int8), allocatable :: bytes(:), unknown(:)
        type(pb_input) :: in
        type(pb_output) :: out
        integer(int32) :: field, i32
        integer :: wt, stat, start
        logical :: has_i32

        call read_file_bytes(path, bytes)
        call in%init(bytes)
        allocate(unknown(0))
        has_i32 = .false.
        do while (.not. in%at_end())
            start = in%pos
            call pb_read_tag(in, field, wt, stat)
            if (stat /= PB_OK) exit
            if (field == 1 .and. wt == PB_WT_VARINT) then
                call pb_read_int32(in, i32, stat)
                has_i32 = .true.
            else
                call pb_keep_unknown(in, start, field, wt, unknown, stat)
            end if
            if (stat /= PB_OK) exit
        end do
        call assert_equal(stat, PB_OK, 'unknown round trip stat: ' // path)
        if (has_i32) then
            call pb_write_tag(out, 1_int32, PB_WT_VARINT)
            call pb_write_int32(out, i32)
        end if
        call out%put_bytes(unknown)
        call assert_equal(out%bytes(), bytes, 'unknown round trip: ' // path)
    end subroutine test_unknown_roundtrip

    !> Hand-written decoder for pbtest.Scalars, the shape generated code will take.
    subroutine decode(bytes, m, stat)
        integer(int8), intent(in) :: bytes(:)
        type(scalars), intent(out) :: m
        integer, intent(out) :: stat
        type(pb_input) :: in
        integer(int32) :: field, t32
        integer(int64) :: t64
        integer :: wt, n_packed, n_unpacked, n, old_limit

        m%str = ''
        allocate(m%raw(0))
        n_packed = 0
        n_unpacked = 0
        stat = PB_OK
        call in%init(bytes)
        do while (.not. in%at_end())
            call pb_read_tag(in, field, wt, stat)
            if (stat /= PB_OK) return
            select case (field)
            case (1);  call pb_read_int32(in, m%i32, stat)
            case (2);  call pb_read_int64(in, m%i64, stat)
            case (3);  call pb_read_uint32(in, m%u32, stat)
            case (4);  call pb_read_uint64(in, m%u64, stat)
            case (5);  call pb_read_sint32(in, m%s32, stat)
            case (6);  call pb_read_sint64(in, m%s64, stat)
            case (7);  call pb_read_fixed32(in, t32, stat); m%f32 = pb_u32(t32)
            case (8);  call pb_read_fixed64(in, m%f64, stat)
            case (9);  call pb_read_fixed32(in, m%sf32, stat)
            case (10); call pb_read_fixed64(in, m%sf64, stat)
            case (11); call pb_read_float(in, m%flt, stat)
            case (12); call pb_read_double(in, m%dbl, stat)
            case (13); call pb_read_bool(in, m%b, stat)
            case (14); call pb_read_string(in, m%str, stat, check_utf8=.true.)
            case (15); call pb_read_bytes(in, m%raw, stat)
            case (16)
                if (wt == PB_WT_LEN) then
                    call pb_read_length(in, n, stat)
                    if (stat /= PB_OK) return
                    call in%push_limit(n, old_limit, stat)
                    do while (stat == PB_OK .and. .not. in%at_end())
                        call pb_read_int32(in, t32, stat)
                        call pb_push(m%packed, n_packed, t32)
                    end do
                    call in%pop_limit(old_limit)
                else
                    call pb_read_int32(in, t32, stat)
                    call pb_push(m%packed, n_packed, t32)
                end if
            case (17)
                if (wt == PB_WT_LEN) then
                    call pb_read_length(in, n, stat)
                    if (stat /= PB_OK) return
                    call in%push_limit(n, old_limit, stat)
                    do while (stat == PB_OK .and. .not. in%at_end())
                        call pb_read_sint64(in, t64, stat)
                        call pb_push(m%unpacked, n_unpacked, t64)
                    end do
                    call in%pop_limit(old_limit)
                else
                    call pb_read_sint64(in, t64, stat)
                    call pb_push(m%unpacked, n_unpacked, t64)
                end if
            case (PB_FIELD_MAX); call pb_read_int32(in, m%big_field, stat)
            case default; call pb_skip_field(in, field, wt, stat)
            end select
            if (stat /= PB_OK) return
        end do
        call pb_shrink(m%packed, n_packed)
        call pb_shrink(m%unpacked, n_unpacked)
    end subroutine decode

end program test_golden
