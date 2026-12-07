!> Growable arrays for repeated scalar fields. `n` counts the elements in use;
!> storage doubles when full. Call `pb_shrink` after parsing so `size(a) == n`.
module pb_repeated
    use pb_kinds
    implicit none
    private

    public :: pb_push, pb_shrink

    interface pb_push
        module procedure push_int32, push_int64, push_real32, push_real64, push_logical
    end interface pb_push

    interface pb_shrink
        module procedure shrink_int32, shrink_int64, shrink_real32, shrink_real64, shrink_logical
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

end module pb_repeated
