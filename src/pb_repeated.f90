!> Growable arrays for repeated fields, and helpers for string and bytes values.
!>
!> `n` counts the elements in use; storage doubles when full. Call `pb_shrink`
!> after parsing so that `size(a) == n`.
!>
!> Generated code treats an unallocated string or bytes component as empty;
!> `pb_len`, `pb_str`, `pb_size` and `pb_bytes_of` encode that rule.
module pb_repeated
    use pb_kinds
    implicit none
    private

    !> Element of a repeated `string` field.
    type, public :: pb_string
        character(len=:), allocatable :: s
    end type pb_string

    !> Element of a repeated `bytes` field.
    type, public :: pb_bytes
        integer(int8), allocatable :: b(:)
    end type pb_bytes

    public :: pb_push, pb_shrink
    public :: pb_len, pb_str, pb_size, pb_bytes_of

    interface pb_push
        module procedure push_int32, push_int64, push_real32, push_real64, push_logical, push_string, push_bytes
    end interface pb_push

    interface pb_shrink
        module procedure shrink_int32, shrink_int64, shrink_real32, shrink_real64, shrink_logical, shrink_string, shrink_bytes
    end interface pb_shrink

contains

    pure subroutine push_int32(a, n, v)
        integer(int32), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer(int32), intent(in) :: v
        integer(int32), allocatable :: tmp(:)
        if (.not. allocated(a)) then
            allocate(a(8))
            n = 0
        end if
        if (n >= size(a)) then
            allocate(tmp(max(8, 2*size(a))))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        n = n + 1
        a(n) = v
    end subroutine push_int32

    pure subroutine shrink_int32(a, n)
        integer(int32), allocatable, intent(inout) :: a(:)
        integer, intent(in) :: n
        if (.not. allocated(a)) then
            allocate(a(0))
        else if (size(a) /= n) then
            a = a(1:n)
        end if
    end subroutine shrink_int32

    pure subroutine push_int64(a, n, v)
        integer(int64), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer(int64), intent(in) :: v
        integer(int64), allocatable :: tmp(:)
        if (.not. allocated(a)) then
            allocate(a(8))
            n = 0
        end if
        if (n >= size(a)) then
            allocate(tmp(max(8, 2*size(a))))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        n = n + 1
        a(n) = v
    end subroutine push_int64

    pure subroutine shrink_int64(a, n)
        integer(int64), allocatable, intent(inout) :: a(:)
        integer, intent(in) :: n
        if (.not. allocated(a)) then
            allocate(a(0))
        else if (size(a) /= n) then
            a = a(1:n)
        end if
    end subroutine shrink_int64

    pure subroutine push_real32(a, n, v)
        real(real32), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        real(real32), intent(in) :: v
        real(real32), allocatable :: tmp(:)
        if (.not. allocated(a)) then
            allocate(a(8))
            n = 0
        end if
        if (n >= size(a)) then
            allocate(tmp(max(8, 2*size(a))))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        n = n + 1
        a(n) = v
    end subroutine push_real32

    pure subroutine shrink_real32(a, n)
        real(real32), allocatable, intent(inout) :: a(:)
        integer, intent(in) :: n
        if (.not. allocated(a)) then
            allocate(a(0))
        else if (size(a) /= n) then
            a = a(1:n)
        end if
    end subroutine shrink_real32

    pure subroutine push_real64(a, n, v)
        real(real64), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        real(real64), intent(in) :: v
        real(real64), allocatable :: tmp(:)
        if (.not. allocated(a)) then
            allocate(a(8))
            n = 0
        end if
        if (n >= size(a)) then
            allocate(tmp(max(8, 2*size(a))))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        n = n + 1
        a(n) = v
    end subroutine push_real64

    pure subroutine shrink_real64(a, n)
        real(real64), allocatable, intent(inout) :: a(:)
        integer, intent(in) :: n
        if (.not. allocated(a)) then
            allocate(a(0))
        else if (size(a) /= n) then
            a = a(1:n)
        end if
    end subroutine shrink_real64

    pure subroutine push_logical(a, n, v)
        logical, allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        logical, intent(in) :: v
        logical, allocatable :: tmp(:)
        if (.not. allocated(a)) then
            allocate(a(8))
            n = 0
        end if
        if (n >= size(a)) then
            allocate(tmp(max(8, 2*size(a))))
            tmp(1:n) = a(1:n)
            call move_alloc(tmp, a)
        end if
        n = n + 1
        a(n) = v
    end subroutine push_logical

    pure subroutine shrink_logical(a, n)
        logical, allocatable, intent(inout) :: a(:)
        integer, intent(in) :: n
        if (.not. allocated(a)) then
            allocate(a(0))
        else if (size(a) /= n) then
            a = a(1:n)
        end if
    end subroutine shrink_logical

    pure subroutine push_string(a, n, v)
        type(pb_string), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        character(len=*), intent(in) :: v
        type(pb_string), allocatable :: tmp(:)
        integer :: i
        if (.not. allocated(a)) then
            allocate(a(8))
            n = 0
        end if
        if (n >= size(a)) then
            allocate(tmp(max(8, 2*size(a))))
            do i = 1, n
                call move_alloc(a(i)%s, tmp(i)%s)
            end do
            call move_alloc(tmp, a)
        end if
        n = n + 1
        a(n)%s = v
    end subroutine push_string

    pure subroutine shrink_string(a, n)
        type(pb_string), allocatable, intent(inout) :: a(:)
        integer, intent(in) :: n
        type(pb_string), allocatable :: tmp(:)
        integer :: i
        if (.not. allocated(a)) then
            allocate(a(0))
        else if (size(a) /= n) then
            allocate(tmp(n))
            do i = 1, n
                call move_alloc(a(i)%s, tmp(i)%s)
            end do
            call move_alloc(tmp, a)
        end if
    end subroutine shrink_string

    pure subroutine push_bytes(a, n, v)
        type(pb_bytes), allocatable, intent(inout) :: a(:)
        integer, intent(inout) :: n
        integer(int8), intent(in) :: v(:)
        type(pb_bytes), allocatable :: tmp(:)
        integer :: i
        if (.not. allocated(a)) then
            allocate(a(8))
            n = 0
        end if
        if (n >= size(a)) then
            allocate(tmp(max(8, 2*size(a))))
            do i = 1, n
                call move_alloc(a(i)%b, tmp(i)%b)
            end do
            call move_alloc(tmp, a)
        end if
        n = n + 1
        a(n)%b = v
    end subroutine push_bytes

    pure subroutine shrink_bytes(a, n)
        type(pb_bytes), allocatable, intent(inout) :: a(:)
        integer, intent(in) :: n
        type(pb_bytes), allocatable :: tmp(:)
        integer :: i
        if (.not. allocated(a)) then
            allocate(a(0))
        else if (size(a) /= n) then
            allocate(tmp(n))
            do i = 1, n
                call move_alloc(a(i)%b, tmp(i)%b)
            end do
            call move_alloc(tmp, a)
        end if
    end subroutine shrink_bytes

    !> Length of a possibly unallocated string.
    pure integer function pb_len(s)
        character(len=:), allocatable, intent(in) :: s
        pb_len = 0
        if (allocated(s)) pb_len = len(s)
    end function pb_len

    !> Value of a possibly unallocated string ('' if unallocated).
    pure function pb_str(s) result(r)
        character(len=:), allocatable, intent(in) :: s
        character(len=:), allocatable :: r
        if (allocated(s)) then
            r = s
        else
            r = ''
        end if
    end function pb_str

    !> Size of a possibly unallocated bytes value.
    pure integer function pb_size(b)
        integer(int8), allocatable, intent(in) :: b(:)
        pb_size = 0
        if (allocated(b)) pb_size = size(b)
    end function pb_size

    !> Value of a possibly unallocated bytes value (empty if unallocated).
    pure function pb_bytes_of(b) result(r)
        integer(int8), allocatable, intent(in) :: b(:)
        integer(int8), allocatable :: r(:)
        if (allocated(b)) then
            r = b
        else
            allocate(r(0))
        end if
    end function pb_bytes_of

end module pb_repeated
