!> Generated code for test/protos/proto2_test.proto: proto2 presence, defaults,
!> closed enums, maps, imports and awkward names.
program test_proto2
    use pb_runtime
    use pb_assert
    use pbtest_sample_pb, only: pbtest_sample => sample
    use pbtest2_proto2_test_pb
    use, intrinsic :: ieee_arithmetic, only: ieee_is_nan, ieee_value, ieee_positive_inf, ieee_negative_inf
    implicit none

    call test_defaults()
    call test_build_matches_protoc()
    call test_golden_roundtrip()
    call test_closed_enum_unknown()
    call test_presence()
    call test_names()
    call test_groups()
    call test_group_errors()
    call test_required()
    call test_string_defaults()
    call test_closed_enum_map()
    call test_flat_fallback()
    call assert_summary()

contains

    subroutine check_defaults(m, label)
        type(defaults), intent(in) :: m
        character(len=*), intent(in) :: label
        call assert_equal(m%i32, -huge(0_int32) - 1, label // ': i32 default')
        call assert_equal(m%i64, -huge(0_int64) - 1, label // ': i64 default')
        call assert_equal(m%u64, -1_int64, label // ': u64 default (all bits set)')
        call assert_equal(m%u32, 4294967295_int64, label // ': u32 default')
        call check(m%d_inf == ieee_value(m%d_inf, ieee_positive_inf), label // ': +inf default')
        call check(m%f_ninf == ieee_value(m%f_ninf, ieee_negative_inf), label // ': -inf default')
        call check(ieee_is_nan(m%d_nan), label // ': nan default')
        call check(m%f == 1.5, label // ': float default')
        call check(m%d_int == 3, label // ': integer-valued double default')
        call assert_equal(m%b, .true., label // ': bool default')
        call assert_equal(m%kind, KIND_B, label // ': enum default')
        call assert_equal(m%kind_first, KIND_A, label // ': closed enum defaults to first value')
        call assert_equal(m%ck, KIND_A, label // ': oneof enum default')
        call assert_equal(m%has_i32 .or. m%has_kind .or. m%has_req .or. m%has_s, .false., label // ': nothing present')
    end subroutine check_defaults

    subroutine test_defaults()
        type(defaults) :: m
        integer :: stat
        call check_defaults(m, 'fresh')
        call assert_equal(size(m%serialize()), 0, 'fresh: empty encoding')
        m%i32 = 1; m%has_i32 = .true.; m%kind = KIND_A; m%has_kind = .true.
        call m%clear()
        call check_defaults(m, 'clear')
        call m%parse([integer(int8) ::], stat, partial=.true.)
        call check_defaults(m, 'parse empty')
    end subroutine test_defaults

    function full() result(m)
        type(defaults) :: m
        m%i32 = 5;             m%has_i32 = .true.
        m%u64 = -1;            m%has_u64 = .true.
        m%d_inf = 2.5_real64;  m%has_d_inf = .true.
        m%b = .false.;         m%has_b = .true.
        m%kind = KIND_NEG;     m%has_kind = .true.
        m%s = '';              m%has_s = .true.
        m%req = 7;             m%has_req = .true.
        m%kinds = [KIND_A, KIND_B]
        m%packed_kinds = [KIND_B, KIND_NEG]
        allocate(m%other); m%other%i32 = 3
        allocate(m%local); m%local%x = 4; m%local%has_x = .true.
        m%nums = [1, 2, 3]
        m%choice_case = DEFAULTS_CHOICE_CS; m%cs = 'c'
        allocate(m%imap(1)); m%imap(1)%key = -1; m%imap(1)%value = 9
        allocate(m%bmap(1)); m%bmap(1)%key = .true.
        allocate(m%bmap(1)%value); m%bmap(1)%value%s = 'v'
        allocate(m%raw(0));    m%has_raw = .true.
    end function full

    subroutine test_build_matches_protoc()
        type(defaults) :: m
        integer(int8), allocatable :: want(:), got(:)
        m = full()
        got = m%serialize()
        call read_file_bytes('test/data/proto2_full.bin', want)
        call assert_equal(got, want, 'proto2: Fortran encoding matches protoc')
        call assert_equal(m%byte_size(), size(got), 'proto2: byte_size')
    end subroutine test_build_matches_protoc

    subroutine test_golden_roundtrip()
        type(defaults) :: m
        integer(int8), allocatable :: bytes(:)
        integer :: stat
        call read_file_bytes('test/data/proto2_full.bin', bytes)
        call m%parse(bytes, stat)
        call assert_equal(stat, PB_OK, 'proto2 golden: stat')
        call assert_equal(m%serialize(), bytes, 'proto2 golden: round trip')
        call assert_equal(m%kind, KIND_NEG, 'proto2 golden: negative enum')
        call assert_equal(m%u64, -1_int64, 'proto2 golden: uint64 max')
        call check(all(m%packed_kinds == [KIND_B, KIND_NEG]), 'proto2 golden: packed enums')
        call check(all(m%kinds == [KIND_A, KIND_B]), 'proto2 golden: unpacked enums')
        call assert_equal(m%other%i32, 3_int32, 'proto2 golden: imported message')
        call assert_equal(m%local%x, 4_int32, 'proto2 golden: local message of the same name')
        call assert_equal(m%bmap(1)%value%s, 'v', 'proto2 golden: map with imported message value')
        call assert_equal(m%has_s .and. len(m%s) == 0, .true., 'proto2 golden: empty string present')
        call assert_equal(m%f == 1.5, .true., 'proto2 golden: absent field keeps default')
    end subroutine test_golden_roundtrip

    !> Closed enums: unknown values are kept as unknown fields, not stored.
    subroutine test_closed_enum_unknown()
        type(defaults) :: m
        type(pb_output) :: out
        integer :: stat
        call pb_write_tag(out, 11_int32, PB_WT_VARINT); call pb_write_int32(out, 5_int32)      ! kind: 5 (unknown)
        call pb_write_tag(out, 15_int32, PB_WT_VARINT); call pb_write_int32(out, 1_int32)      ! kinds: A
        call pb_write_tag(out, 15_int32, PB_WT_VARINT); call pb_write_int32(out, 9_int32)      ! kinds: 9 (unknown)
        call pb_write_tag(out, 20_int32, PB_WT_VARINT); call pb_write_int32(out, 7_int32)      ! ck: 7 (unknown)
        call m%parse(out%bytes(), stat, partial=.true.)    ! required req is not set
        call assert_equal(stat, PB_OK, 'closed enum: stat')
        call assert_equal(m%has_kind, .false., 'closed enum: unknown value not stored')
        call assert_equal(m%kind, KIND_B, 'closed enum: default kept')
        call assert_equal(size(m%kinds), 1, 'closed enum: repeated keeps known values')
        call assert_equal(m%choice_case, DEFAULTS_CHOICE_NOT_SET, 'closed enum: oneof not set by unknown value')
        call check(allocated(m%unknown_fields), 'closed enum: kept as unknown fields')
        if (allocated(m%unknown_fields)) call assert_equal(size(m%unknown_fields), 7, 'closed enum: three unknown varints (tags 1+1+2 bytes)')
    end subroutine test_closed_enum_unknown

    subroutine test_presence()
        type(defaults) :: m
        integer(int8), allocatable :: bytes(:)
        integer :: stat
        m%i32 = 0
        m%has_i32 = .true.     ! proto2: explicitly set to 0 is still written
        bytes = m%serialize()
        call assert_equal(bytes, pb_to_byte([8_int64, 0_int64]), 'proto2 presence: zero written')
        call m%parse(bytes, stat)
        call assert_equal(m%has_i32, .true., 'proto2 presence: has_ set by parse')
        m%has_i32 = .false.
        m%i32 = 42             ! value without has_ is not written
        call assert_equal(size(m%serialize()), 0, 'proto2 presence: has_ false not written')
    end subroutine test_presence

    subroutine test_names()
        type(names) :: n, back
        type(int32_2) :: i
        integer :: stat
        n%type = 1; n%has_type = .true.
        n%self = 2; n%has_self = .true.
        n%clear_2 = 3; n%has_clear_2 = .true.
        n%has_x = 4; n%has_has_x = .true.
        n%x = 5; n%has_x_2 = .true.
        n%foobar = 6; n%has_foobar = .true.
        n%foobar_2 = 7; n%has_foobar_2 = .true.
        n%in = 9; n%has_in = .true.
        n%stat = 10; n%has_stat = .true.
        allocate(n%long); n%long%v = 12; n%long%has_v = .true.
        n%mode = NAMES_MODE_Y; n%has_mode = .true.
        n%unknown_fields_2 = 14; n%has_unknown_fields_2 = .true.
        call back%parse(n%serialize(), stat)
        call assert_equal(stat, PB_OK, 'names: stat')
        call assert_equal(back%serialize(), n%serialize(), 'names: round trip')
        call assert_equal(back%has_x, 4_int32, 'names: field named has_x')
        call assert_equal(back%x, 5_int32, 'names: field x')
        call assert_equal(back%foobar_2, 7_int32, 'names: case collision renamed')
        call assert_equal(back%long%v, 12_int32, 'names: long nested type name')
        call assert_equal(back%unknown_fields_2, 14_int32, 'names: field named unknown_fields')
        allocate(i%s); i%s%v = 1; i%s%has_v = .true.
        call assert_equal(size(i%serialize()), 4, 'names: types named Int32 and Stat')
    end subroutine test_names

    subroutine test_groups()
        type(with_group) :: m, back
        integer(int8), allocatable :: want(:)
        integer :: stat
        allocate(m%data); m%data%a = 1; m%data%has_a = .true.
        allocate(m%data%nested)
        allocate(m%data%nested%data); m%data%nested%data%a = 7; m%data%nested%data%has_a = .true.
        m%data%nested%after = 2; m%data%nested%has_after = .true.
        allocate(m%item(2)); m%item(1)%s = 'x'; m%item(1)%has_s = .true.
        m%after = 3; m%has_after = .true.
        call read_file_bytes('test/data/group_full.bin', want)
        call assert_equal(m%serialize(), want, 'groups: Fortran encoding matches protoc')
        call assert_equal(m%byte_size(), size(want), 'groups: byte_size')
        call back%parse(want, stat)
        call assert_equal(stat, PB_OK, 'groups: parse stat')
        call assert_equal(back%serialize(), want, 'groups: round trip')
        call assert_equal(back%data%nested%data%a, 7_int32, 'groups: nested group value')
        call assert_equal(size(back%item), 2, 'groups: repeated group count')
        call assert_equal(back%after, 3_int32, 'groups: field after groups')
    end subroutine test_groups

    subroutine expect_error(bytes, name)
        integer, intent(in) :: bytes(:)
        character(len=*), intent(in) :: name
        type(with_group) :: m
        integer :: stat
        call m%parse(pb_to_byte(int(bytes, int64)), stat)
        call check(stat /= PB_OK, 'group error: ' // name)
    end subroutine expect_error

    subroutine test_group_errors()
        call expect_error([11, 16, 1, 36], 'mismatched end tag')            ! Data { a: 1 } closed as Item
        call expect_error([11, 16, 1], 'unterminated group')
        call expect_error([48, 3, 12], 'stray end group at top level')
        call expect_error([11, 26, 1, 12, 12], 'end group inside a length-delimited message')
    end subroutine test_group_errors

    !> Required fields: parse reports the first missing one unless partial.
    subroutine test_required()
        type(required) :: r, back
        type(holds_required) :: h, hback
        character(len=:), allocatable :: missing, errmsg
        integer :: stat

        call check(.not. r%is_initialized(missing), 'required: empty message not initialized')
        call assert_equal(missing, 'a', 'required: first missing field')
        r%a = 1; r%has_a = .true.
        call check(.not. r%is_initialized(missing), 'required: message field missing')
        call assert_equal(missing, 'leaf', 'required: required message field')
        allocate(r%leaf); r%leaf%name = 'x'; r%leaf%has_name = .true.
        call check(r%is_initialized(missing), 'required: all set')
        call assert_equal(missing, '', 'required: nothing missing')

        allocate(r%child)                  ! child lacks a and leaf
        call check(.not. r%is_initialized(missing), 'required: child checked')
        call assert_equal(missing, 'child.a', 'required: path into child')

        ! parse: an error naming the field, but the fields read are kept
        call back%parse(r%serialize(), stat, errmsg)
        call assert_equal(stat, PB_ERR_MISSING_REQUIRED, 'required: parse stat')
        call assert_equal(errmsg, 'required field missing: child.a', 'required: parse errmsg')
        call assert_equal(back%a, 1_int32, 'required: fields kept after error')
        call back%parse(r%serialize(), stat, partial=.true.)
        call assert_equal(stat, PB_OK, 'required: partial parse')

        r%child%a = 2; r%child%has_a = .true.
        allocate(r%child%leaf); r%child%leaf%has_name = .true.
        allocate(r%items(2)); r%items(1) = r%child; r%items(2) = r%child
        deallocate(r%items(2)%leaf)
        call check(.not. r%is_initialized(missing), 'required: repeated checked')
        call assert_equal(missing, 'items.leaf', 'required: path into repeated')
        allocate(r%items(2)%leaf); r%items(2)%leaf%has_name = .true.
        call back%parse(r%serialize(), stat)
        call assert_equal(stat, PB_OK, 'required: complete message parses')
        call assert_equal(back%serialize(), r%serialize(), 'required: round trip')

        r%pick_case = REQUIRED_PICK_ONE
        allocate(r%one)
        call check(.not. r%is_initialized(missing), 'required: oneof member checked')
        call assert_equal(missing, 'one.a', 'required: path into oneof')
        r%pick_case = REQUIRED_PICK_NONE   ! another member selected: one is ignored
        call check(r%is_initialized(), 'required: inactive oneof member ignored')

        ! a message with required fields only inside a map value
        allocate(h%m(1)); h%m(1)%key = 3
        call check(.not. h%is_initialized(missing), 'required: absent map value is empty')
        call assert_equal(missing, 'm.value', 'required: path to absent map value')
        allocate(h%m(1)%value); h%m(1)%value = back
        call check(h%is_initialized(), 'required: map value complete')
        h%m(1)%value%has_a = .false.
        call hback%parse(h%serialize(), stat, errmsg)
        call assert_equal(errmsg, 'required field missing: m.value.a', 'required: path through map')
    end subroutine test_required

    !> String and bytes defaults are assigned by clear(), and so by parse().
    subroutine test_string_defaults()
        type(string_defaults) :: m
        integer :: stat
        call check(.not. allocated(m%s), 'string defaults: fresh variable is unallocated')
        call m%clear()
        call assert_equal(m%s, 'it''s "quoted"', 'string defaults: quotes')
        call assert_equal(m%b, [integer(int8) :: 0, 1, -1, 97, 98, 10], 'string defaults: escaped bytes')
        call assert_equal(m%u, 'h' // char(195) // char(169) // 'llo', 'string defaults: UTF-8')
        call check(allocated(m%empty), 'string defaults: empty default is allocated')
        call assert_equal(len(m%long), 80, 'string defaults: long literal')
        call assert_equal(m%has_s .or. m%has_b, .false., 'string defaults: not present')
        call assert_equal(size(m%serialize()), 0, 'string defaults: nothing written')
        m%s = 'x'; m%has_s = .true.
        call m%parse(m%serialize(), stat)
        call assert_equal(m%s, 'x', 'string defaults: parsed value replaces default')
        call assert_equal(m%b, [integer(int8) :: 0, 1, -1, 97, 98, 10], 'string defaults: set by parse')
    end subroutine test_string_defaults

    !> A map entry with an unknown closed-enum value goes to unknown_fields whole.
    subroutine test_closed_enum_map()
        type(defaults) :: m
        type(defaults_kmap_entry) :: e
        type(pb_output) :: out
        integer(int8), allocatable :: known(:), unknown(:)
        integer :: stat
        e%key = 1; e%value = LEVEL_ONE
        call pb_write_message(out, 25_int32, e)
        known = out%bytes()
        call out%clear()
        e%key = 2; e%value = 7               ! not a Level
        call pb_write_message(out, 25_int32, e)
        unknown = out%bytes()
        call m%parse([known, unknown], stat, partial=.true.)
        call assert_equal(stat, PB_OK, 'closed enum map: stat')
        call assert_equal(size(m%kmap), 1, 'closed enum map: known entry kept')
        call assert_equal(m%kmap(1)%value, LEVEL_ONE, 'closed enum map: known value')
        call assert_equal(m%unknown_fields, unknown, 'closed enum map: whole entry is an unknown field')
        call assert_equal(m%serialize(), [known, unknown], 'closed enum map: round trip')
    end subroutine test_closed_enum_map

    !> Defaults.local (field 18) is a flat message: parsed by the generated fast
    !> path, which hands anything unusual to the general parse_from.
    subroutine test_flat_fallback()
        type(defaults) :: m
        integer :: stat

        call parse_local(m, [8, 5], stat)
        call assert_equal(stat, PB_OK, 'flat: stat')
        call assert_equal(m%local%x, 5_int32, 'flat: value')
        call assert_equal(m%local%has_x, .true., 'flat: presence')
        call check(.not. allocated(m%local%unknown_fields), 'flat: no unknown fields')

        call parse_local(m, [8, 255, 255, 255, 255, 255, 255, 255, 255, 255, 1], stat)
        call assert_equal(stat, PB_OK, 'flat: 10-byte varint: stat')
        call assert_equal(m%local%x, -1_int32, 'flat: 10-byte varint: value')

        call parse_local(m, [8, 5, 24, 7], stat)
        call assert_equal(stat, PB_OK, 'flat: unknown field: stat')
        call assert_equal(m%local%x, 5_int32, 'flat: unknown field: known value')
        call assert_equal(m%local%unknown_fields, pb_to_byte([24_int64, 7_int64]), 'flat: unknown field kept')

        ! parse into the same object: the unknown field and the value go
        call parse_local(m, [integer ::], stat)
        call assert_equal(stat, PB_OK, 'flat: reuse: stat')
        call check(allocated(m%local), 'flat: reuse: empty message present')
        call assert_equal(m%local%has_x, .false., 'flat: reuse: value cleared')
        call check(.not. allocated(m%local%unknown_fields), 'flat: reuse: unknown fields cleared')

        call parse_local(m, [13, 1, 0, 0, 0], stat)     ! field 1 with the wrong wire type
        call assert_equal(stat, PB_OK, 'flat: wrong wire type: stat')
        call assert_equal(m%local%has_x, .false., 'flat: wrong wire type: not stored')
        call assert_equal(m%local%unknown_fields, pb_to_byte(int([13, 1, 0, 0, 0], int64)), &
            'flat: wrong wire type: kept as unknown')

        call parse_local(m, [8, 128], stat)
        call check(stat /= PB_OK, 'flat: truncated varint is an error')
        call parse_local(m, [8, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 1], stat)
        call check(stat /= PB_OK, 'flat: 11-byte varint is an error')
        call parse_local(m, [9, 1, 2, 3], stat)          ! fixed64 cut short
        call check(stat /= PB_OK, 'flat: truncated fixed64 is an error')

        ! a repeated singular message field merges
        call m%parse(pb_to_byte(int([146, 1, 2, 8, 5, 146, 1, 0], int64)), stat, partial=.true.)
        call assert_equal(stat, PB_OK, 'flat: merge: stat')
        call assert_equal(m%local%x, 5_int32, 'flat: merge: empty occurrence keeps the value')
        call m%parse(pb_to_byte(int([146, 1, 2, 8, 5, 146, 1, 2, 8, 6], int64)), stat, partial=.true.)
        call assert_equal(m%local%x, 6_int32, 'flat: merge: last value wins')
    end subroutine test_flat_fallback

    !> Parse a Defaults holding only `local` with body `body`.
    subroutine parse_local(m, body, stat)
        type(defaults), intent(inout) :: m
        integer, intent(in) :: body(:)
        integer, intent(out) :: stat
        call m%parse(pb_to_byte(int([146, 1, size(body), body], int64)), stat, partial=.true.)
    end subroutine parse_local

end program test_proto2
