!> Readers for packed repeated scalar fields: the whole run is decoded into
!> the array in one go, which is allocated once at its final size.
!>
!> Each `pb_read_packed_<type>(in, a, n, stat)` reads a length prefix and the
!> values after it, appending them to `a(1:n)` and advancing `n`. As with
!> `pb_push`, `size(a)` may exceed `n` until `pb_shrink` is called.
!>
!> Each `pb_write_packed_<type>(out, key, a)` writes a whole packed field: the
!> key (`field*8 + 2`), the length and the values; nothing if `a` is empty. The
!> buffer is grown once for the whole run.
module pb_packed
    use pb_kinds
    use pb_buffer
    use pb_wire
    implicit none
    private
    public :: pb_read_packed_int32
    public :: pb_read_packed_int64
    public :: pb_read_packed_uint32
    public :: pb_read_packed_uint64
    public :: pb_read_packed_sint32
    public :: pb_read_packed_sint64
    public :: pb_read_packed_bool
    public :: pb_read_packed_fixed32
    public :: pb_read_packed_sfixed32
    public :: pb_read_packed_float
    public :: pb_read_packed_fixed64
    public :: pb_read_packed_double
    public :: pb_write_packed_int32
    public :: pb_write_packed_int64
    public :: pb_write_packed_uint32
    public :: pb_write_packed_uint64
    public :: pb_write_packed_sint32
    public :: pb_write_packed_sint64
    public :: pb_write_packed_bool
    public :: pb_write_packed_fixed32
    public :: pb_write_packed_sfixed32
    public :: pb_write_packed_float
    public :: pb_write_packed_fixed64
    public :: pb_write_packed_double

    !> Host byte order (see pb_wire).
    logical, parameter :: LITTLE_ENDIAN = transfer([1_int8, 0_int8, 0_int8, 0_int8], 0_int32) == 1

    integer(int64), parameter :: MASK32 = int(z'FFFFFFFF', int64)

contains

    ! ---- readers --------------------------------------------------------------
    ! The run's length has been checked against the input, so these read inside
    ! it; kept in this module so the compiler can inline them into the loops.

    !> Next varint; one-byte values inline, longer ones through pb_read_varint.
    pure subroutine get_varint(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), intent(out) :: v
        integer, intent(out) :: stat
        if (in%pos <= in%limit) then
            if (in%data(in%pos) >= 0) then
                v = in%data(in%pos)
                in%pos = in%pos + 1
                stat = PB_OK
                return
            end if
        end if
        call pb_read_varint(in, v, stat)
    end subroutine get_varint

    !> Next 4 bytes (little-endian) as an int32 bit pattern.
    pure subroutine get32(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int32), intent(out) :: v
        integer, intent(out) :: stat
        integer(int8) :: b4(4)
        if (LITTLE_ENDIAN) then
            b4 = in%data(in%pos:in%pos + 3)
            v = transfer(b4, v)
            in%pos = in%pos + 4
            stat = PB_OK
        else
            call pb_read_fixed32(in, v, stat)
        end if
    end subroutine get32

    !> Next 8 bytes (little-endian) as an int64.
    pure subroutine get64(in, v, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), intent(out) :: v
        integer, intent(out) :: stat
        integer(int8) :: b8(8)
        if (LITTLE_ENDIAN) then
            b8 = in%data(in%pos:in%pos + 7)
            v = transfer(b8, v)
            in%pos = in%pos + 8
            stat = PB_OK
        else
            call pb_read_fixed64(in, v, stat)
        end if
    end subroutine get64

    !> Number of varints in in%data(first:last): bytes without the continuation bit.
    pure integer function count_varints(in, first, last) result(c)
        type(pb_input), intent(in) :: in
        integer, intent(in) :: first, last
        c = count(in%data(first:last) >= 0)
    end function count_varints

    pure subroutine pb_read_packed_int32(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        integer(int32), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        integer(int32), allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int64) :: t
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = count_varints(in, in%pos, in%pos + len - 1)
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get_varint(in, t, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = pb_low32(t)
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_int32

    pure subroutine pb_read_packed_int64(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        integer(int64), allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int64) :: t
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = count_varints(in, in%pos, in%pos + len - 1)
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get_varint(in, t, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = t
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_int64

    pure subroutine pb_read_packed_uint32(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        integer(int64), allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int64) :: t
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = count_varints(in, in%pos, in%pos + len - 1)
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get_varint(in, t, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = iand(t, MASK32)
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_uint32

    pure subroutine pb_read_packed_uint64(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        integer(int64), allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int64) :: t
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = count_varints(in, in%pos, in%pos + len - 1)
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get_varint(in, t, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = t
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_uint64

    pure subroutine pb_read_packed_sint32(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        integer(int32), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        integer(int32), allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int64) :: t
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = count_varints(in, in%pos, in%pos + len - 1)
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get_varint(in, t, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = pb_unzigzag32(pb_low32(t))
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_sint32

    pure subroutine pb_read_packed_sint64(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        integer(int64), allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int64) :: t
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = count_varints(in, in%pos, in%pos + len - 1)
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get_varint(in, t, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = pb_unzigzag64(t)
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_sint64

    pure subroutine pb_read_packed_bool(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        logical, allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        logical, allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int64) :: t
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = count_varints(in, in%pos, in%pos + len - 1)
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get_varint(in, t, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = t /= 0
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_bool

    pure subroutine pb_read_packed_fixed32(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        integer(int64), allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int32) :: f32
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = len / 4
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get32(in, f32, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = pb_u32(f32)
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_fixed32

    pure subroutine pb_read_packed_sfixed32(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        integer(int32), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        integer(int32), allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int32) :: f32
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = len / 4
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get32(in, f32, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = f32
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_sfixed32

    pure subroutine pb_read_packed_float(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        real(real32), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        real(real32), allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int32) :: f32
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = len / 4
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get32(in, f32, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = transfer(f32, 0.0_real32)
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_float

    pure subroutine pb_read_packed_fixed64(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        integer(int64), allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int64) :: f64
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = len / 8
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get64(in, f64, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = f64
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_fixed64

    pure subroutine pb_read_packed_double(in, a, n, stat)
        type(pb_input), intent(inout) :: in
        real(real64), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer, intent(out) :: stat
        real(real64), allocatable :: tmp(:)
        integer :: len, old, m, k
        integer(int64) :: f64
        call pb_read_length(in, len, stat)
        if (stat /= PB_OK) return
        m = len / 8
        if (.not. allocated(a)) then
            allocate(a(m))
            n = 0
        else if (n + m > size(a)) then
            allocate(tmp(n + m))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        call in%push_limit(len, old, stat)
        if (stat /= PB_OK) return
        do k = 1, m
            call get64(in, f64, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = transfer(f64, 0.0_real64)
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_double


    ! ---- writers -------------------------------------------------------------

    !> Size of a varint holding the 64-bit pattern of `u`.
    pure integer function vsize(u) result(n)
        integer(int64), intent(in) :: u
        integer(int64) :: t
        if (u < 0) then
            n = 10
            return
        end if
        n = 1
        t = ishft(u, -7)
        do while (t /= 0)
            n = n + 1
            t = ishft(t, -7)
        end do
    end function vsize

    !> Append varint `u`; the caller has reserved room.
    pure subroutine put_varint(out, u)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: u
        integer(int64) :: t
        t = u
        do while (t < 0 .or. t >= 128)
            out%n = out%n + 1
            out%data(out%n) = int(ior(iand(t, 127_int64), 128_int64) - 256, int8)
            t = ishft(t, -7)
        end do
        out%n = out%n + 1
        out%data(out%n) = int(t, int8)
    end subroutine put_varint

    !> Key, length and room for `n` payload bytes.
    pure subroutine start_run(out, key, n)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer, intent(in) :: n
        call pb_write_key(out, key)
        call pb_write_length(out, n)
        call out%reserve(n)
    end subroutine start_run

    pure subroutine pb_write_packed_int32(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int32), intent(in) :: a(:)
        integer :: i, m
        if (size(a) == 0) return
        m = 0
        do i = 1, size(a)
            m = m + vsize(int(a(i), int64))
        end do
        call start_run(out, key, m)
        do i = 1, size(a)
            call put_varint(out, int(a(i), int64))
        end do
    end subroutine pb_write_packed_int32

    pure subroutine pb_write_packed_int64(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: a(:)
        integer :: i, m
        if (size(a) == 0) return
        m = 0
        do i = 1, size(a)
            m = m + vsize(a(i))
        end do
        call start_run(out, key, m)
        do i = 1, size(a)
            call put_varint(out, a(i))
        end do
    end subroutine pb_write_packed_int64

    pure subroutine pb_write_packed_uint32(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: a(:)
        integer :: i, m
        if (size(a) == 0) return
        m = 0
        do i = 1, size(a)
            m = m + vsize(iand(a(i), MASK32))
        end do
        call start_run(out, key, m)
        do i = 1, size(a)
            call put_varint(out, iand(a(i), MASK32))
        end do
    end subroutine pb_write_packed_uint32

    pure subroutine pb_write_packed_uint64(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: a(:)
        integer :: i, m
        if (size(a) == 0) return
        m = 0
        do i = 1, size(a)
            m = m + vsize(a(i))
        end do
        call start_run(out, key, m)
        do i = 1, size(a)
            call put_varint(out, a(i))
        end do
    end subroutine pb_write_packed_uint64

    pure subroutine pb_write_packed_sint32(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int32), intent(in) :: a(:)
        integer :: i, m
        if (size(a) == 0) return
        m = 0
        do i = 1, size(a)
            m = m + vsize(pb_u32(pb_zigzag32(a(i))))
        end do
        call start_run(out, key, m)
        do i = 1, size(a)
            call put_varint(out, pb_u32(pb_zigzag32(a(i))))
        end do
    end subroutine pb_write_packed_sint32

    pure subroutine pb_write_packed_sint64(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: a(:)
        integer :: i, m
        if (size(a) == 0) return
        m = 0
        do i = 1, size(a)
            m = m + vsize(pb_zigzag64(a(i)))
        end do
        call start_run(out, key, m)
        do i = 1, size(a)
            call put_varint(out, pb_zigzag64(a(i)))
        end do
    end subroutine pb_write_packed_sint64

    pure subroutine pb_write_packed_bool(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        logical, intent(in) :: a(:)
        if (size(a) == 0) return
        call start_run(out, key, size(a))
        out%data(out%n + 1:out%n + size(a)) = merge(1_int8, 0_int8, a)
        out%n = out%n + size(a)
    end subroutine pb_write_packed_bool

    pure subroutine pb_write_packed_fixed32(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: a(:)
        integer :: i, m
        if (size(a) == 0) return
        m = 4 * size(a)
        if (LITTLE_ENDIAN) then
            call start_run(out, key, m)
            do i = 1, size(a)
                out%data(out%n + 1:out%n + 4) = transfer(pb_low32(a(i)), 0_int8, 4)
                out%n = out%n + 4
            end do
        else
            call pb_write_key(out, key)
            call pb_write_length(out, m)
            do i = 1, size(a)
                call pb_write_fixed32(out, pb_low32(a(i)))
            end do
        end if
    end subroutine pb_write_packed_fixed32

    pure subroutine pb_write_packed_sfixed32(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int32), intent(in) :: a(:)
        integer :: i, m
        if (size(a) == 0) return
        m = 4 * size(a)
        if (LITTLE_ENDIAN) then
            call start_run(out, key, m)
            do i = 1, size(a)
                out%data(out%n + 1:out%n + 4) = transfer(a(i), 0_int8, 4)
                out%n = out%n + 4
            end do
        else
            call pb_write_key(out, key)
            call pb_write_length(out, m)
            do i = 1, size(a)
                call pb_write_fixed32(out, a(i))
            end do
        end if
    end subroutine pb_write_packed_sfixed32

    pure subroutine pb_write_packed_float(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        real(real32), intent(in) :: a(:)
        integer :: i, m
        if (size(a) == 0) return
        m = 4 * size(a)
        if (LITTLE_ENDIAN) then
            call start_run(out, key, m)
            do i = 1, size(a)
                out%data(out%n + 1:out%n + 4) = transfer(a(i), 0_int8, 4)
                out%n = out%n + 4
            end do
        else
            call pb_write_key(out, key)
            call pb_write_length(out, m)
            do i = 1, size(a)
                call pb_write_float(out, a(i))
            end do
        end if
    end subroutine pb_write_packed_float

    pure subroutine pb_write_packed_fixed64(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer(int64), intent(in) :: a(:)
        integer :: i, m
        if (size(a) == 0) return
        m = 8 * size(a)
        if (LITTLE_ENDIAN) then
            call start_run(out, key, m)
            do i = 1, size(a)
                out%data(out%n + 1:out%n + 8) = transfer(a(i), 0_int8, 8)
                out%n = out%n + 8
            end do
        else
            call pb_write_key(out, key)
            call pb_write_length(out, m)
            do i = 1, size(a)
                call pb_write_fixed64(out, a(i))
            end do
        end if
    end subroutine pb_write_packed_fixed64

    pure subroutine pb_write_packed_double(out, key, a)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        real(real64), intent(in) :: a(:)
        integer :: i, m
        if (size(a) == 0) return
        m = 8 * size(a)
        if (LITTLE_ENDIAN) then
            call start_run(out, key, m)
            do i = 1, size(a)
                out%data(out%n + 1:out%n + 8) = transfer(a(i), 0_int8, 8)
                out%n = out%n + 8
            end do
        else
            call pb_write_key(out, key)
            call pb_write_length(out, m)
            do i = 1, size(a)
                call pb_write_double(out, a(i))
            end do
        end if
    end subroutine pb_write_packed_double

end module pb_packed
