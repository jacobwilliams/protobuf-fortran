!> Readers for packed repeated scalar fields: the whole run is decoded into
!> the array in one go, which is allocated once at its final size.
!>
!> Each `pb_read_packed_<type>(in, a, n, stat)` reads a length prefix and the
!> values after it, appending them to `a(1:n)` and advancing `n`. As with
!> `pb_push`, `size(a)` may exceed `n` until `pb_shrink` is called.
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

    integer(int64), parameter :: MASK32 = int(z'FFFFFFFF', int64)

contains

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
            call pb_read_varint(in, t, stat)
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
            call pb_read_varint(in, t, stat)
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
            call pb_read_varint(in, t, stat)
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
            call pb_read_varint(in, t, stat)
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
            call pb_read_varint(in, t, stat)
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
            call pb_read_varint(in, t, stat)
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
            call pb_read_varint(in, t, stat)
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
            call pb_read_fixed32(in, f32, stat)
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
            call pb_read_fixed32(in, f32, stat)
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
            call pb_read_fixed32(in, f32, stat)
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
            call pb_read_fixed64(in, f64, stat)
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
            call pb_read_fixed64(in, f64, stat)
            if (stat /= PB_OK) exit
            n = n + 1
            a(n) = transfer(f64, 0.0_real64)
        end do
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_TRUNCATED   ! partial value at the end
        call in%pop_limit(old)
    end subroutine pb_read_packed_double

end module pb_packed
