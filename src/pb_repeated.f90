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
    public :: pb_map_keep_last, pb_same_string, pb_reserve
    public :: pb_string_hash, pb_hash_chain

    !> Append `v` to `a(1:n)` and increment `n`, doubling the storage when full.
    interface pb_push
        module procedure push_int32, push_int64, push_real32, push_real64, push_logical, push_string, push_bytes
    end interface pb_push

    !> Which entries of a parsed map to keep: the last one for each key, as a
    !> repeated key on the wire replaces the earlier value.
    interface pb_map_keep_last
        module procedure keep_last_int64, keep_last_string
    end interface pb_map_keep_last

    !> Make room for `extra` elements after the `n` in use (elements are moved,
    !> not copied).
    interface pb_reserve
        module procedure reserve_string, reserve_bytes
    end interface pb_reserve

    !> Reallocate `a` to exactly `n` elements.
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

    pure subroutine reserve_string(a, n, extra)
        type(pb_string), allocatable, intent(inout) :: a(:)
        integer, intent(in) :: n, extra
        type(pb_string), allocatable :: tmp(:)
        integer :: i
        if (.not. allocated(a)) then
            allocate(a(extra))
        else if (n + extra > size(a)) then
            allocate(tmp(n + extra))
            do i = 1, n
                call move_alloc(a(i)%s, tmp(i)%s)
            end do
            call move_alloc(tmp, a)
        end if
    end subroutine reserve_string

    pure subroutine reserve_bytes(a, n, extra)
        type(pb_bytes), allocatable, intent(inout) :: a(:)
        integer, intent(in) :: n, extra
        type(pb_bytes), allocatable :: tmp(:)
        integer :: i
        if (.not. allocated(a)) then
            allocate(a(extra))
        else if (n + extra > size(a)) then
            allocate(tmp(n + extra))
            do i = 1, n
                call move_alloc(a(i)%b, tmp(i)%b)
            end do
            call move_alloc(tmp, a)
        end if
    end subroutine reserve_bytes

    !> True when two possibly unallocated strings are equal (unallocated is
    !> empty; trailing blanks count, unlike Fortran's `==`).
    pure logical function pb_same_string(a, b)
        character(len=:), allocatable, intent(in) :: a, b
        integer :: la, lb
        la = 0
        lb = 0
        if (allocated(a)) la = len(a)
        if (allocated(b)) lb = len(b)
        pb_same_string = la == lb
        if (pb_same_string .and. la > 0) pb_same_string = a == b
    end function pb_same_string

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

    ! ---- map keys -----------------------------------------------------------

    !> Hash of a possibly unallocated string, for finding repeated map keys:
    !> 32-bit FNV-1a (held in an int64, so the arithmetic never overflows).
    pure integer(int64) function pb_string_hash(s) result(h)
        character(len=:), allocatable, intent(in) :: s
        integer(int64), parameter :: MASK32 = int(z'FFFFFFFF', int64)
        integer :: i
        h = 2166136261_int64
        if (.not. allocated(s)) return
        do i = 1, len(s)
            h = iand(ieor(h, int(iand(ichar(s(i:i)), 255), int64)) * 16777619_int64, MASK32)
        end do
    end function pb_string_hash

    !> Link the entries of equal hash: nxt(i) is the next index j > i with
    !> h(j) == h(i), or 0. Map keys whose hashes differ are different, so only
    !> the entries of a chain need comparing. `ok` is false when the hash
    !> table needed too many probes (for keys made to collide): `nxt` is then
    !> incomplete and the caller sorts the keys instead.
    pure subroutine pb_hash_chain(h, nxt, ok)
        integer(int64), intent(in) :: h(:)
        integer, allocatable, intent(out) :: nxt(:)
        logical, intent(out) :: ok
        integer(int64), parameter :: MASK32 = int(z'FFFFFFFF', int64)
        integer, allocatable :: table(:)
        integer :: n, bits, mask, i, s, probes
        n = size(h)
        bits = 4
        do while (ishft(1, bits) < 2*n .and. bits < 30)
            bits = bits + 1
        end do
        mask = ishft(1, bits) - 1
        allocate(nxt(n), table(0:mask))
        table = 0
        probes = 0
        ok = .false.
        do i = n, 1, -1
            ! Fibonacci hashing of the folded value: the top `bits` bits of a 32-bit product
            s = int(ishft(iand(iand(ieor(h(i), ishft(h(i), -32)), MASK32) * 1640531527_int64, MASK32), bits - 32))
            do
                if (table(s) == 0) then
                    nxt(i) = 0
                    exit
                else if (h(table(s)) == h(i)) then
                    nxt(i) = table(s)
                    exit
                end if
                probes = probes + 1
                if (probes > 8*n + 64) return
                s = iand(s + 1, mask)
            end do
            table(s) = i
        end do
        ok = .true.
    end subroutine pb_hash_chain

    !> keep(i) is false when a later entry has the same key as entry i.
    subroutine keep_last_int64(keys, keep)
        integer(int64), intent(in) :: keys(:)
        logical, allocatable, intent(out) :: keep(:)
        integer, allocatable :: idx(:), tmp(:)
        integer :: i, n
        n = size(keys)
        allocate(keep(n), idx(n), tmp(n))
        idx = [(i, i = 1, n)]
        call sort(1, n)
        keep = .true.
        do i = 1, n - 1     ! sorted stably: in each run of equal keys the last index comes last
            if (keys(idx(i)) == keys(idx(i+1))) keep(idx(i)) = .false.
        end do
    contains
        recursive subroutine sort(lo, hi)     ! stable merge sort of idx(lo:hi) by key
            integer, intent(in) :: lo, hi
            integer :: mid, a, b, k
            if (hi <= lo) return
            mid = (lo + hi) / 2
            call sort(lo, mid)
            call sort(mid + 1, hi)
            if (keys(idx(mid)) <= keys(idx(mid+1))) return
            a = lo; b = mid + 1; k = lo
            do while (a <= mid .and. b <= hi)
                if (keys(idx(b)) < keys(idx(a))) then
                    tmp(k) = idx(b); b = b + 1
                else
                    tmp(k) = idx(a); a = a + 1
                end if
                k = k + 1
            end do
            tmp(k:k + mid - a) = idx(a:mid)
            k = k + mid - a + 1
            tmp(k:k + hi - b) = idx(b:hi)
            idx(lo:hi) = tmp(lo:hi)
        end subroutine sort
    end subroutine keep_last_int64

    subroutine keep_last_string(keys, keep)
        type(pb_string), intent(in) :: keys(:)
        logical, allocatable, intent(out) :: keep(:)
        integer, allocatable :: idx(:), tmp(:)
        integer :: i, n
        n = size(keys)
        allocate(keep(n), idx(n), tmp(n))
        idx = [(i, i = 1, n)]
        call sort(1, n)
        keep = .true.
        do i = 1, n - 1
            if (cmp(idx(i), idx(i+1)) == 0) keep(idx(i)) = .false.
        end do
    contains
        !> Order of keys i and j: Fortran comparison pads with blanks, so equal
        !> padded strings are ordered by length.
        pure integer function cmp(i, j)
            integer, intent(in) :: i, j
            if (keys(i)%s == keys(j)%s) then
                cmp = len(keys(i)%s) - len(keys(j)%s)
            else if (llt(keys(i)%s, keys(j)%s)) then
                cmp = -1
            else
                cmp = 1
            end if
        end function cmp
        recursive subroutine sort(lo, hi)
            integer, intent(in) :: lo, hi
            integer :: mid, a, b, k
            if (hi <= lo) return
            mid = (lo + hi) / 2
            call sort(lo, mid)
            call sort(mid + 1, hi)
            if (cmp(idx(mid), idx(mid+1)) <= 0) return
            a = lo; b = mid + 1; k = lo
            do while (a <= mid .and. b <= hi)
                if (cmp(idx(b), idx(a)) < 0) then
                    tmp(k) = idx(b); b = b + 1
                else
                    tmp(k) = idx(a); a = a + 1
                end if
                k = k + 1
            end do
            tmp(k:k + mid - a) = idx(a:mid)
            k = k + mid - a + 1
            tmp(k:k + hi - b) = idx(b:hi)
            idx(lo:hi) = tmp(lo:hi)
        end subroutine sort
    end subroutine keep_last_string

end module pb_repeated
