!> Encoding and decoding of protobuf wire-format primitives.
!>
!> Unsigned 32-bit values (uint32, fixed32) are carried in `integer(int64)`.
!> Unsigned 64-bit values (uint64, fixed64) are carried in `integer(int64)`
!> as their two's-complement bit pattern, so values above 2**63-1 appear negative.
!>
!> Readers take an `integer, intent(out) :: stat` and never stop the program:
!> on error `stat` is one of the `PB_ERR_*` codes and the value is undefined.
module pb_wire
    use pb_kinds
    use pb_buffer
    implicit none
    private

    integer(int64), parameter :: MASK32 = int(z'FFFFFFFF', int64)

    !> Host byte order. On little-endian hosts (the wire order) fixed-size values
    !> are copied with one `transfer`; otherwise they are assembled byte by byte.
    logical, parameter :: LITTLE_ENDIAN = transfer([1_int8, 0_int8, 0_int8, 0_int8], 0_int32) == 1
    !> The same, for generated code's inline fast paths.
    logical, parameter, public :: PB_LITTLE_ENDIAN = LITTLE_ENDIAN

    ! bit conversions
    public :: pb_to_byte, pb_from_byte, pb_u32, pb_low32
    public :: pb_zigzag32, pb_zigzag64, pb_unzigzag32, pb_unzigzag64
    public :: pb_valid_field_number, pb_valid_utf8
    public :: pb_string_to_bytes, pb_bytes_to_string

    ! writers
    public :: pb_write_tag, pb_write_varint
    public :: pb_write_int32, pb_write_int64, pb_write_uint32, pb_write_uint64
    public :: pb_write_sint32, pb_write_sint64, pb_write_bool
    public :: pb_write_fixed32, pb_write_fixed64, pb_write_float, pb_write_double
    public :: pb_write_length, pb_write_bytes, pb_write_string, pb_write_astring, pb_write_abytes
    ! a whole field: tag (as a precomputed key, field*8 + wire type) and value
    public :: pb_write_key
    public :: pb_write_int32_field, pb_write_int64_field, pb_write_uint32_field, pb_write_uint64_field
    public :: pb_write_sint32_field, pb_write_sint64_field, pb_write_bool_field, pb_write_fixed32_field
    public :: pb_write_sfixed32_field, pb_write_fixed64_field, pb_write_float_field, pb_write_double_field
    public :: pb_write_string_field, pb_write_bytes_field

    ! sizes
    public :: pb_varint_size, pb_tag_size
    public :: pb_int32_size, pb_uint32_size, pb_sint32_size, pb_sint64_size
    public :: pb_bytes_size, pb_string_size

    ! readers
    public :: pb_read_tag, pb_read_varint
    public :: pb_read_int32, pb_read_int64, pb_read_uint32, pb_read_uint64
    public :: pb_read_sint32, pb_read_sint64, pb_read_bool
    public :: pb_read_fixed32, pb_read_fixed64, pb_read_float, pb_read_double
    public :: pb_read_length, pb_read_bytes, pb_read_string
    public :: pb_skip_field

contains

    ! =======================================================================
    !  Bit conversions
    ! =======================================================================

    !> Byte with the given unsigned value (0..255, higher bits ignored).
    elemental integer(int8) function pb_to_byte(i)
        integer(int64), intent(in) :: i
        integer(int64) :: u
        u = iand(i, 255_int64)
        if (u > 127) u = u - 256
        pb_to_byte = int(u, int8)
    end function pb_to_byte

    !> Unsigned value (0..255) of a byte.
    elemental integer(int64) function pb_from_byte(b)
        integer(int8), intent(in) :: b
        pb_from_byte = iand(int(b, int64), 255_int64)
    end function pb_from_byte

    !> Reinterpret the bits of an int32 as an unsigned value 0..2**32-1.
    elemental integer(int64) function pb_u32(v)
        integer(int32), intent(in) :: v
        pb_u32 = iand(int(v, int64), MASK32)
    end function pb_u32

    !> Low 32 bits of an int64, as an int32 bit pattern.
    elemental integer(int32) function pb_low32(v)
        integer(int64), intent(in) :: v
        pb_low32 = int(ibits(v, 0, 31), int32)
        if (btest(v, 31)) pb_low32 = ibset(pb_low32, 31)
    end function pb_low32

    elemental integer(int32) function pb_zigzag32(n)
        integer(int32), intent(in) :: n
        pb_zigzag32 = ieor(ishft(n, 1), shifta(n, 31))
    end function pb_zigzag32

    elemental integer(int64) function pb_zigzag64(n)
        integer(int64), intent(in) :: n
        pb_zigzag64 = ieor(ishft(n, 1), shifta(n, 63))
    end function pb_zigzag64

    elemental integer(int32) function pb_unzigzag32(z)
        integer(int32), intent(in) :: z
        pb_unzigzag32 = ieor(ishft(z, -1), -iand(z, 1_int32))
    end function pb_unzigzag32

    elemental integer(int64) function pb_unzigzag64(z)
        integer(int64), intent(in) :: z
        pb_unzigzag64 = ieor(ishft(z, -1), -iand(z, 1_int64))
    end function pb_unzigzag64

    !> True if `f` may be used as a field number (1..2**29-1, excluding 19000-19999).
    elemental logical function pb_valid_field_number(f)
        integer(int32), intent(in) :: f
        pb_valid_field_number = f >= PB_FIELD_MIN .and. f <= PB_FIELD_MAX .and. &
            .not. (f >= PB_RESERVED_FIRST .and. f <= PB_RESERVED_LAST)
    end function pb_valid_field_number

    !> Bytes of a character string, one per character.
    pure function pb_string_to_bytes(s) result(b)
        character(len=*), intent(in) :: s
        integer(int8), allocatable :: b(:)
        if (len(s) == 0) then
            allocate(b(0))
        else
            b = transfer(s, [0_int8], len(s))
        end if
    end function pb_string_to_bytes

    !> Character string with one character per byte.
    pure function pb_bytes_to_string(b) result(s)
        integer(int8), intent(in) :: b(:)
        character(len=:), allocatable :: s
        allocate(character(len=size(b)) :: s)
        if (size(b) > 0) s = transfer(b, s)
    end function pb_bytes_to_string

    !> True if `b` is well-formed UTF-8 (no overlongs, surrogates or values above U+10FFFF).
    pure logical function pb_valid_utf8(b) result(ok)
        integer(int8), intent(in) :: b(:)
        integer :: i, n, k, c, c1, lo, hi

        ok = .true.
        if (all(b >= 0)) return     ! ASCII
        ok = .false.
        n = size(b)
        i = 1
        do while (i <= n)
            c = int(pb_from_byte(b(i)))
            if (c < 128) then
                i = i + 1
                cycle
            end if
            lo = 128; hi = 191
            if (c >= 194 .and. c <= 223) then
                k = 1
            else if (c >= 224 .and. c <= 239) then
                k = 2
                if (c == 224) lo = 160   ! overlong
                if (c == 237) hi = 159   ! surrogates
            else if (c >= 240 .and. c <= 244) then
                k = 3
                if (c == 240) lo = 144   ! overlong
                if (c == 244) hi = 143   ! > U+10FFFF
            else
                return
            end if
            if (i + k > n) return
            c1 = int(pb_from_byte(b(i+1)))
            if (c1 < lo .or. c1 > hi) return
            if (k >= 2) then
                if (any(pb_from_byte(b(i+2:i+k)) < 128) .or. any(pb_from_byte(b(i+2:i+k)) > 191)) return
            end if
            i = i + k + 1
        end do
        ok = .true.
    end function pb_valid_utf8

    ! =======================================================================
    !  Writers
    ! =======================================================================

    !> Base-128 varint of the 64-bit pattern of `v` (1 to 10 bytes).
    pure subroutine pb_write_varint(out, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: v
        integer(int64) :: u
        call room(out, 10)
        u = v
        do
            if (iand(u, not(127_int64)) == 0) then
                out%n = out%n + 1
                out%data(out%n) = int(u, int8)
                exit
            end if
            out%n = out%n + 1
            out%data(out%n) = pb_to_byte(ior(iand(u, 127_int64), 128_int64))
            u = ishft(u, -7)
        end do
    end subroutine pb_write_varint

    !> Tag: field number and wire type (`PB_WT_*`).
    pure subroutine pb_write_tag(out, field, wire_type)
        type(pb_output), intent(inout) :: out
        integer(int32), intent(in) :: field
        integer, intent(in) :: wire_type
        call pb_write_varint(out, ior(ishft(int(field, int64), 3), int(wire_type, int64)))
    end subroutine pb_write_tag

    !> int32: negative values are sign-extended to 10 bytes.
    pure subroutine pb_write_int32(out, v)
        type(pb_output), intent(inout) :: out
        integer(int32), intent(in) :: v
        call pb_write_varint(out, int(v, int64))
    end subroutine pb_write_int32

    !> int64: varint of the two's-complement pattern.
    pure subroutine pb_write_int64(out, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: v
        call pb_write_varint(out, v)
    end subroutine pb_write_int64

    !> uint32 held in an int64; only the low 32 bits are written.
    pure subroutine pb_write_uint32(out, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: v
        call pb_write_varint(out, iand(v, MASK32))
    end subroutine pb_write_uint32

    !> uint64 held in an int64 as its bit pattern.
    pure subroutine pb_write_uint64(out, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: v
        call pb_write_varint(out, v)
    end subroutine pb_write_uint64

    !> sint32: zigzag varint.
    pure subroutine pb_write_sint32(out, v)
        type(pb_output), intent(inout) :: out
        integer(int32), intent(in) :: v
        call pb_write_varint(out, pb_u32(pb_zigzag32(v)))
    end subroutine pb_write_sint32

    !> sint64: zigzag varint.
    pure subroutine pb_write_sint64(out, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: v
        call pb_write_varint(out, pb_zigzag64(v))
    end subroutine pb_write_sint64

    !> bool: one byte, 0 or 1.
    pure subroutine pb_write_bool(out, v)
        type(pb_output), intent(inout) :: out
        logical, intent(in) :: v
        call out%put_byte(merge(1_int8, 0_int8, v))
    end subroutine pb_write_bool

    !> fixed32 / sfixed32: 4 bytes little-endian of the int32 bit pattern.
    pure subroutine pb_write_fixed32(out, v)
        type(pb_output), intent(inout) :: out
        integer(int32), intent(in) :: v
        integer :: i
        call room(out, 4)
        if (LITTLE_ENDIAN) then
            out%data(out%n + 1:out%n + 4) = transfer(v, out%data, 4)
        else
            do i = 0, 3
                out%data(out%n + 1 + i) = pb_to_byte(int(ibits(v, 8*i, 8), int64))
            end do
        end if
        out%n = out%n + 4
    end subroutine pb_write_fixed32

    !> fixed64 / sfixed64: 8 bytes little-endian.
    pure subroutine pb_write_fixed64(out, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: v
        integer :: i
        call room(out, 8)
        if (LITTLE_ENDIAN) then
            out%data(out%n + 1:out%n + 8) = transfer(v, out%data, 8)
        else
            do i = 0, 7
                out%data(out%n + 1 + i) = pb_to_byte(ibits(v, 8*i, 8))
            end do
        end if
        out%n = out%n + 8
    end subroutine pb_write_fixed64

    !> float: 4 bytes little-endian.
    pure subroutine pb_write_float(out, v)
        type(pb_output), intent(inout) :: out
        real(real32), intent(in) :: v
        call pb_write_fixed32(out, transfer(v, 0_int32))
    end subroutine pb_write_float

    !> double: 8 bytes little-endian.
    pure subroutine pb_write_double(out, v)
        type(pb_output), intent(inout) :: out
        real(real64), intent(in) :: v
        call pb_write_fixed64(out, transfer(v, 0_int64))
    end subroutine pb_write_double

    !> Length prefix (a varint). Also the separator of a stream of length-delimited messages.
    pure subroutine pb_write_length(out, n)
        type(pb_output), intent(inout) :: out
        integer, intent(in) :: n
        call pb_write_varint(out, int(n, int64))
    end subroutine pb_write_length

    !> Length prefix followed by the bytes.
    pure subroutine pb_write_bytes(out, b)
        type(pb_output), intent(inout) :: out
        integer(int8), intent(in) :: b(:)
        call pb_write_length(out, size(b))
        call out%put_bytes(b)
    end subroutine pb_write_bytes

    !> Length prefix followed by the characters.
    pure subroutine pb_write_string(out, s)
        type(pb_output), intent(inout) :: out
        character(len=*), intent(in) :: s
        integer :: i, m
        m = len(s)
        call pb_write_length(out, m)
        call room(out, m)
        do i = 1, m
            out%data(out%n + i) = transfer(s(i:i), 0_int8)
        end do
        out%n = out%n + m
    end subroutine pb_write_string

    !> String field value that may be unallocated (written as empty).
    pure subroutine pb_write_astring(out, s)
        type(pb_output), intent(inout) :: out
        character(len=:), allocatable, intent(in) :: s
        if (allocated(s)) then
            call pb_write_string(out, s)
        else
            call pb_write_length(out, 0)
        end if
    end subroutine pb_write_astring

    !> Bytes field value that may be unallocated (written as empty).
    pure subroutine pb_write_abytes(out, b)
        type(pb_output), intent(inout) :: out
        integer(int8), allocatable, intent(in) :: b(:)
        if (allocated(b)) then
            call pb_write_bytes(out, b)
        else
            call pb_write_length(out, 0)
        end if
    end subroutine pb_write_abytes

    !> Make sure `out` has room for `extra` more bytes (the common case inline).
    pure subroutine room(out, extra)
        type(pb_output), intent(inout) :: out
        integer, intent(in) :: extra
        if (allocated(out%data)) then
            if (out%n + extra <= size(out%data)) return
        end if
        call out%reserve(extra)
    end subroutine room

    ! =======================================================================
    !  Whole fields: tag and value in one call
    ! =======================================================================

    !> Tag given as its key, `field*8 + wire type`, which generated code
    !> computes in advance. Keys below 128 (fields 1 to 15) are one byte.
    pure subroutine pb_write_key(out, key)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        if (key < 128) then
            call room(out, 1)
            out%n = out%n + 1
            out%data(out%n) = int(key, int8)
        else
            call pb_write_varint(out, key)
        end if
    end subroutine pb_write_key

    !> `key` then a int32 value.
    pure subroutine pb_write_int32_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int32), intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_int32(out, v)
    end subroutine pb_write_int32_field

    !> `key` then a int64 value.
    pure subroutine pb_write_int64_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_int64(out, v)
    end subroutine pb_write_int64_field

    !> `key` then a uint32 value.
    pure subroutine pb_write_uint32_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_uint32(out, v)
    end subroutine pb_write_uint32_field

    !> `key` then a uint64 value.
    pure subroutine pb_write_uint64_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_uint64(out, v)
    end subroutine pb_write_uint64_field

    !> `key` then a sint32 value.
    pure subroutine pb_write_sint32_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int32), intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_sint32(out, v)
    end subroutine pb_write_sint32_field

    !> `key` then a sint64 value.
    pure subroutine pb_write_sint64_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_sint64(out, v)
    end subroutine pb_write_sint64_field

    !> `key` then a bool value.
    pure subroutine pb_write_bool_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        logical, intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_bool(out, v)
    end subroutine pb_write_bool_field

    !> `key` then a fixed32 value.
    pure subroutine pb_write_fixed32_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_fixed32(out, pb_low32(v))
    end subroutine pb_write_fixed32_field

    !> `key` then a sfixed32 value.
    pure subroutine pb_write_sfixed32_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int32), intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_fixed32(out, v)
    end subroutine pb_write_sfixed32_field

    !> `key` then a fixed64 value.
    pure subroutine pb_write_fixed64_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_fixed64(out, v)
    end subroutine pb_write_fixed64_field

    !> `key` then a float value.
    pure subroutine pb_write_float_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        real(real32), intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_float(out, v)
    end subroutine pb_write_float_field

    !> `key` then a double value.
    pure subroutine pb_write_double_field(out, key, v)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        real(real64), intent(in) :: v
        call pb_write_key(out, key)
        call pb_write_double(out, v)
    end subroutine pb_write_double_field

    !> `key` then a string field value (unallocated is written as empty).
    pure subroutine pb_write_string_field(out, key, s)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        character(len=:), allocatable, intent(in) :: s
        call pb_write_key(out, key)
        call pb_write_astring(out, s)
    end subroutine pb_write_string_field

    !> `key` then a bytes field value (unallocated is written as empty).
    pure subroutine pb_write_bytes_field(out, key, b)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int8), allocatable, intent(in) :: b(:)
        call pb_write_key(out, key)
        call pb_write_abytes(out, b)
    end subroutine pb_write_bytes_field

    ! =======================================================================
    !  Sizes
    ! =======================================================================

    !> Encoded size of a varint holding the 64-bit pattern of `v`.
    elemental integer function pb_varint_size(v) result(n)
        integer(int64), intent(in) :: v
        integer(int64) :: u
        if (v < 0) then
            n = 10
            return
        end if
        u = v
        n = 1
        do while (u > 127)
            u = ishft(u, -7)
            n = n + 1
        end do
    end function pb_varint_size

    !> Encoded size of a tag for `field`.
    elemental integer function pb_tag_size(field) result(n)
        integer(int32), intent(in) :: field
        n = pb_varint_size(ishft(int(field, int64), 3))
    end function pb_tag_size

    !> Encoded size of an int32 (10 bytes when negative).
    elemental integer function pb_int32_size(v) result(n)
        integer(int32), intent(in) :: v
        n = pb_varint_size(int(v, int64))
    end function pb_int32_size

    !> Size of a uint32 held in an int64 (only the low 32 bits are written).
    elemental integer function pb_uint32_size(v) result(n)
        integer(int64), intent(in) :: v
        n = pb_varint_size(iand(v, MASK32))
    end function pb_uint32_size

    !> Encoded size of a zigzag sint32.
    elemental integer function pb_sint32_size(v) result(n)
        integer(int32), intent(in) :: v
        n = pb_varint_size(pb_u32(pb_zigzag32(v)))
    end function pb_sint32_size

    !> Encoded size of a zigzag sint64.
    elemental integer function pb_sint64_size(v) result(n)
        integer(int64), intent(in) :: v
        n = pb_varint_size(pb_zigzag64(v))
    end function pb_sint64_size

    !> Size of a length-delimited field body: length prefix plus `nbytes`.
    elemental integer function pb_bytes_size(nbytes) result(n)
        integer, intent(in) :: nbytes
        n = pb_varint_size(int(nbytes, int64)) + nbytes
    end function pb_bytes_size

    !> Size of a string field body: length prefix plus characters.
    pure integer function pb_string_size(s) result(n)
        character(len=*), intent(in) :: s
        n = pb_bytes_size(len(s))
    end function pb_string_size

    ! =======================================================================
    !  Readers
    ! =======================================================================

    !> Read a varint of up to 10 bytes. Bits above 64 are discarded, as upstream does.
    pure subroutine pb_read_varint(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), intent(out) :: v
        integer, intent(out) :: stat
        integer(int64) :: b
        integer :: i

        if (in%pos <= in%limit) then          ! one-byte varint: the common case
            if (in%data(in%pos) >= 0) then
                v = in%data(in%pos)
                in%pos = in%pos + 1
                stat = PB_OK
                return
            end if
        end if
        v = 0
        do i = 0, 9
            if (in%pos > in%limit) then
                stat = PB_ERR_TRUNCATED
                return
            end if
            b = pb_from_byte(in%data(in%pos))
            in%pos = in%pos + 1
            if (i < 9) then
                v = ior(v, ishft(iand(b, 127_int64), 7*i))
            else if (btest(b, 0)) then
                v = ibset(v, 63)
            end if
            if (b < 128) then
                stat = PB_OK
                return
            end if
        end do
        stat = PB_ERR_VARINT
    end subroutine pb_read_varint

    !> Read a tag. Rejects field number 0, tags above 32 bits or encoded in more
    !> than 5 bytes (as upstream does), and wire types 6 and 7.
    !> An end-group tag is returned like any other; the caller decides what it means.
    pure subroutine pb_read_tag(in, field, wire_type, stat)
        type(pb_input), intent(inout) :: in
        integer(int32), intent(out) :: field
        integer, intent(out) :: wire_type
        integer, intent(out) :: stat
        integer(int64) :: t
        integer :: start, b

        if (in%pos <= in%limit) then          ! one-byte tag (fields 1 to 15)
            b = in%data(in%pos)
            if (b >= 0) then
                in%pos = in%pos + 1
                field = ishft(b, -3)
                wire_type = iand(b, 7)
                stat = PB_OK
                if (field == 0) then
                    stat = PB_ERR_TAG
                else if (wire_type > PB_WT_I32) then
                    stat = PB_ERR_WIRE_TYPE
                end if
                return
            end if
        end if
        field = 0
        wire_type = -1
        start = in%pos
        call pb_read_varint(in, t, stat)
        if (stat /= PB_OK) return
        if (t < 0 .or. t > MASK32 .or. in%pos - start > 5) then
            stat = PB_ERR_TAG
            return
        end if
        field = int(ishft(t, -3), int32)
        wire_type = int(iand(t, 7_int64))
        if (field == 0) then
            stat = PB_ERR_TAG
        else if (wire_type > PB_WT_I32) then
            stat = PB_ERR_WIRE_TYPE
        end if
    end subroutine pb_read_tag

    !> int32 is encoded as a sign-extended int64; keep the low 32 bits.
    pure subroutine pb_read_int32(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int32), intent(out) :: v
        integer, intent(out) :: stat
        integer(int64) :: t
        call pb_read_varint(in, t, stat)
        v = pb_low32(t)
    end subroutine pb_read_int32

    !> Read an int64.
    pure subroutine pb_read_int64(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), intent(out) :: v
        integer, intent(out) :: stat
        call pb_read_varint(in, v, stat)
    end subroutine pb_read_int64

    !> uint32 into an int64 in 0..2**32-1.
    pure subroutine pb_read_uint32(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), intent(out) :: v
        integer, intent(out) :: stat
        call pb_read_varint(in, v, stat)
        v = iand(v, MASK32)
    end subroutine pb_read_uint32

    !> Read a uint64 into an int64 (bit pattern).
    pure subroutine pb_read_uint64(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), intent(out) :: v
        integer, intent(out) :: stat
        call pb_read_varint(in, v, stat)
    end subroutine pb_read_uint64

    !> Read a zigzag sint32.
    pure subroutine pb_read_sint32(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int32), intent(out) :: v
        integer, intent(out) :: stat
        integer(int64) :: t
        call pb_read_varint(in, t, stat)
        v = pb_unzigzag32(pb_low32(t))
    end subroutine pb_read_sint32

    !> Read a zigzag sint64.
    pure subroutine pb_read_sint64(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), intent(out) :: v
        integer, intent(out) :: stat
        integer(int64) :: t
        call pb_read_varint(in, t, stat)
        v = pb_unzigzag64(t)
    end subroutine pb_read_sint64

    !> Read a bool (any non-zero varint is true).
    pure subroutine pb_read_bool(in, v, stat)
        type(pb_input), intent(inout) :: in
        logical, intent(out) :: v
        integer, intent(out) :: stat
        integer(int64) :: t
        call pb_read_varint(in, t, stat)
        v = t /= 0
    end subroutine pb_read_bool

    !> Read 4 little-endian bytes as an int32 bit pattern (fixed32 / sfixed32).
    pure subroutine pb_read_fixed32(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int32), intent(out) :: v
        integer, intent(out) :: stat
        integer :: i
        integer(int8) :: b4(4)
        v = 0
        if (in%limit - in%pos + 1 < 4) then
            stat = PB_ERR_TRUNCATED
            return
        end if
        if (LITTLE_ENDIAN) then
            b4 = in%data(in%pos:in%pos + 3)     ! fixed-size copy: a load, not a memcpy call
            v = transfer(b4, v)
        else
            do i = 0, 3
                call mvbits(int(pb_from_byte(in%data(in%pos + i)), int32), 0, 8, v, 8*i)
            end do
        end if
        in%pos = in%pos + 4
        stat = PB_OK
    end subroutine pb_read_fixed32

    !> Read 8 little-endian bytes as an int64 (fixed64 / sfixed64).
    pure subroutine pb_read_fixed64(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), intent(out) :: v
        integer, intent(out) :: stat
        integer :: i
        integer(int8) :: b8(8)
        v = 0
        if (in%limit - in%pos + 1 < 8) then
            stat = PB_ERR_TRUNCATED
            return
        end if
        if (LITTLE_ENDIAN) then
            b8 = in%data(in%pos:in%pos + 7)
            v = transfer(b8, v)
        else
            do i = 0, 7
                call mvbits(pb_from_byte(in%data(in%pos + i)), 0, 8, v, 8*i)
            end do
        end if
        in%pos = in%pos + 8
        stat = PB_OK
    end subroutine pb_read_fixed64

    !> Read a float.
    pure subroutine pb_read_float(in, v, stat)
        type(pb_input), intent(inout) :: in
        real(real32), intent(out) :: v
        integer, intent(out) :: stat
        integer(int32) :: t
        call pb_read_fixed32(in, t, stat)
        v = transfer(t, v)
    end subroutine pb_read_float

    !> Read a double.
    pure subroutine pb_read_double(in, v, stat)
        type(pb_input), intent(inout) :: in
        real(real64), intent(out) :: v
        integer, intent(out) :: stat
        integer(int64) :: t
        call pb_read_fixed64(in, t, stat)
        v = transfer(t, v)
    end subroutine pb_read_double

    !> Length prefix of a length-delimited field, checked against the input left.
    pure subroutine pb_read_length(in, n, stat)
        type(pb_input), intent(inout) :: in
        integer, intent(out) :: n
        integer, intent(out) :: stat
        integer(int64) :: t
        n = 0
        call pb_read_varint(in, t, stat)
        if (stat /= PB_OK) return
        if (t < 0 .or. t > huge(n)) then
            stat = PB_ERR_LENGTH
            return
        end if
        n = int(t)
        if (n > in%limit - in%pos + 1) stat = PB_ERR_TRUNCATED
    end subroutine pb_read_length

    !> Read a length prefix and that many bytes.
    pure subroutine pb_read_bytes(in, b, stat)
        type(pb_input), intent(inout) :: in
        integer(int8), allocatable, intent(inout) :: b(:)
        integer, intent(out) :: stat
        integer :: n
        call pb_read_length(in, n, stat)
        if (stat /= PB_OK) then
            if (allocated(b)) deallocate(b)
            allocate(b(0))
            return
        end if
        b = in%data(in%pos:in%pos + n - 1)   ! keeps b's storage if the size matches
        in%pos = in%pos + n
    end subroutine pb_read_bytes

    !> Read a string. Set `check_utf8` (proto3 semantics) to reject invalid UTF-8.
    pure subroutine pb_read_string(in, s, stat, check_utf8)
        type(pb_input), intent(inout) :: in
        character(len=:), allocatable, intent(inout) :: s
        integer, intent(out) :: stat
        logical, intent(in), optional :: check_utf8
        integer :: n, i
        call pb_read_length(in, n, stat)
        if (stat /= PB_OK) then
            s = ''
            return
        end if
        if (present(check_utf8)) then
            if (check_utf8) then
                if (.not. pb_valid_utf8(in%data(in%pos:in%pos + n - 1))) stat = PB_ERR_LENGTH
            end if
        end if
        if (allocated(s)) then                ! keep the storage if the length matches
            if (len(s) /= n) deallocate(s)
        end if
        if (.not. allocated(s)) allocate(character(len=n) :: s)
        do i = 1, n
            s(i:i) = transfer(in%data(in%pos + i - 1), 'a')
        end do
        in%pos = in%pos + n
    end subroutine pb_read_string

    !> Skip the value of a field whose tag was just read.
    !> Groups are skipped up to the matching end-group tag.
    pure recursive subroutine pb_skip_field(in, field, wire_type, stat)
        type(pb_input), intent(inout) :: in
        integer(int32), intent(in) :: field
        integer, intent(in) :: wire_type
        integer, intent(out) :: stat
        integer(int64) :: t
        integer(int32) :: f2
        integer :: wt2, n

        select case (wire_type)
        case (PB_WT_VARINT)
            call pb_read_varint(in, t, stat)
        case (PB_WT_I64, PB_WT_I32)
            n = merge(8, 4, wire_type == PB_WT_I64)
            if (in%limit - in%pos + 1 < n) then
                stat = PB_ERR_TRUNCATED
            else
                in%pos = in%pos + n
                stat = PB_OK
            end if
        case (PB_WT_LEN)
            call pb_read_length(in, n, stat)
            if (stat == PB_OK) in%pos = in%pos + n
        case (PB_WT_SGROUP)
            if (in%depth >= in%recursion_limit) then
                stat = PB_ERR_RECURSION
                return
            end if
            in%depth = in%depth + 1
            do
                if (in%at_end()) then
                    stat = PB_ERR_TRUNCATED
                    exit
                end if
                call pb_read_tag(in, f2, wt2, stat)
                if (stat /= PB_OK) exit
                if (wt2 == PB_WT_EGROUP) then
                    if (f2 /= field) stat = PB_ERR_GROUP
                    exit
                end if
                call pb_skip_field(in, f2, wt2, stat)
                if (stat /= PB_OK) exit
            end do
            in%depth = in%depth - 1
        case (PB_WT_EGROUP)
            stat = PB_ERR_GROUP
        case default
            stat = PB_ERR_WIRE_TYPE
        end select

    end subroutine pb_skip_field

end module pb_wire
