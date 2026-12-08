!> Text and naming utilities for protoc-gen-fortran.
module pbgen_text
    use pb_kinds, only: int32, int64
    use pb_repeated, only: pb_string
    implicit none
    private

    integer, parameter, public :: MAX_NAME = 63    !! Fortran name length limit
    integer, parameter :: MAX_LINE = 132           !! free-form line length limit

    !> Growable text with Fortran-aware line wrapping.
    type, public :: text_t
        character(len=:), allocatable :: buf
        integer :: n = 0
    contains
        procedure :: add      => text_add
        procedure :: add_text => text_add_text
        procedure :: str      => text_str
    end type text_t

    !> Set of names, compared case-insensitively, as in Fortran.
    type, public :: name_set
        type(pb_string), allocatable :: names(:)
        integer :: n = 0
    contains
        procedure :: has     => set_has
        procedure :: reserve => set_reserve
        procedure :: claim   => set_claim
    end type name_set

    public :: itoa, lower, upper, snake, fit_name, replace_all, starts_with, ends_with

    interface itoa
        module procedure itoa32, itoa64
    end interface itoa

contains

    ! ---- text_t ------------------------------------------------------------

    subroutine append_raw(self, s)
        class(text_t), intent(inout) :: self
        character(len=*), intent(in) :: s
        character(len=:), allocatable :: tmp
        integer :: cap
        if (.not. allocated(self%buf)) allocate(character(len=4096) :: self%buf)
        cap = len(self%buf)
        if (self%n + len(s) > cap) then
            do while (self%n + len(s) > cap)
                cap = 2*cap
            end do
            allocate(character(len=cap) :: tmp)
            tmp(1:self%n) = self%buf(1:self%n)
            call move_alloc(tmp, self%buf)
        end if
        self%buf(self%n+1:self%n+len(s)) = s
        self%n = self%n + len(s)
    end subroutine append_raw

    !> Append one line. Lines longer than 132 columns are split after a comma
    !> or space (outside quotes) using `&` continuations. A trailing comment is
    !> shortened, or dropped if the code alone is too long; comment lines are truncated.
    recursive subroutine text_add(self, line)
        class(text_t), intent(inout) :: self
        character(len=*), intent(in) :: line
        integer :: i, cut, indent, bang
        logical :: in_quote

        if (len(line) <= MAX_LINE) then
            call append_raw(self, line // new_line('a'))
            return
        end if
        indent = verify(line, ' ') - 1
        if (line(indent+1:indent+1) == '!') then
            call append_raw(self, line(1:MAX_LINE) // new_line('a'))
            return
        end if

        ! trailing comment: start of a '!' outside quotes
        bang = 0
        in_quote = .false.
        do i = 1, len(line)
            if (line(i:i) == "'") in_quote = .not. in_quote
            if (.not. in_quote .and. line(i:i) == '!') then
                bang = i
                exit
            end if
        end do
        if (bang > 0) then
            if (len_trim(line(1:bang-1)) <= MAX_LINE - 6) then
                call append_raw(self, line(1:MAX_LINE) // new_line('a'))
            else
                call self%add(trim(line(1:bang-1)))
            end if
            return
        end if

        cut = 0
        in_quote = .false.
        do i = 1, MAX_LINE - 3
            if (line(i:i) == "'") in_quote = .not. in_quote
            if (.not. in_quote .and. i > indent + 8) then
                if (line(i:i) == ',' .or. line(i:i) == ' ') cut = i
            end if
        end do
        if (cut == 0) then
            call append_raw(self, line // new_line('a'))   ! cannot split; leave as is
            return
        end if
        call append_raw(self, line(1:cut) // ' &' // new_line('a'))
        call self%add(repeat(' ', indent + 4) // adjustl(line(cut+1:)))
    end subroutine text_add

    subroutine text_add_text(self, other)
        class(text_t), intent(inout) :: self
        type(text_t), intent(in) :: other
        if (other%n > 0) call append_raw(self, other%buf(1:other%n))
    end subroutine text_add_text

    function text_str(self) result(s)
        class(text_t), intent(in) :: self
        character(len=:), allocatable :: s
        if (allocated(self%buf)) then
            s = self%buf(1:self%n)
        else
            s = ''
        end if
    end function text_str

    ! ---- name_set ----------------------------------------------------------

    logical function set_has(self, name)
        class(name_set), intent(in) :: self
        character(len=*), intent(in) :: name
        integer :: i
        character(len=:), allocatable :: key
        key = lower(name)
        set_has = .false.
        do i = 1, self%n
            if (self%names(i)%s == key .and. len(self%names(i)%s) == len(key)) then
                set_has = .true.
                return
            end if
        end do
    end function set_has

    subroutine set_reserve(self, name)
        class(name_set), intent(inout) :: self
        character(len=*), intent(in) :: name
        type(pb_string), allocatable :: tmp(:)
        integer :: i
        if (self%has(name)) return
        if (.not. allocated(self%names)) allocate(self%names(64))
        if (self%n >= size(self%names)) then
            allocate(tmp(2*size(self%names)))
            do i = 1, self%n
                call move_alloc(self%names(i)%s, tmp(i)%s)
            end do
            call move_alloc(tmp, self%names)
        end if
        self%n = self%n + 1
        self%names(self%n)%s = lower(name)
    end subroutine set_reserve

    !> Reserve and return a unique, valid Fortran name derived from `base`:
    !> shortened to 63 characters if needed, then suffixed _2, _3, ... on collision.
    !> Names starting with `pb_` (runtime) or `pbl_` (generated locals) are reserved.
    function set_claim(self, base) result(name)
        class(name_set), intent(inout) :: self
        character(len=*), intent(in) :: base
        character(len=:), allocatable :: name
        integer :: k
        name = fit_name(base)
        k = 1
        do while (self%has(name) .or. starts_with(lower(name), 'pb_') .or. starts_with(lower(name), 'pbl_'))
            k = k + 1
            name = fit_name(base // '_' // itoa(k))
        end do
        call self%reserve(name)
    end function set_claim

    ! ---- strings -----------------------------------------------------------

    pure function itoa32(i) result(s)
        integer(int32), intent(in) :: i
        character(len=:), allocatable :: s
        character(len=24) :: b
        write(b, '(i0)') i
        s = trim(b)
    end function itoa32

    pure function itoa64(i) result(s)
        integer(int64), intent(in) :: i
        character(len=:), allocatable :: s
        character(len=24) :: b
        write(b, '(i0)') i
        s = trim(b)
    end function itoa64

    pure function lower(s) result(r)
        character(len=*), intent(in) :: s
        character(len=len(s)) :: r
        integer :: i, c
        r = s
        do i = 1, len(s)
            c = iachar(s(i:i))
            if (c >= iachar('A') .and. c <= iachar('Z')) r(i:i) = achar(c + 32)
        end do
    end function lower

    pure function upper(s) result(r)
        character(len=*), intent(in) :: s
        character(len=len(s)) :: r
        integer :: i, c
        r = s
        do i = 1, len(s)
            c = iachar(s(i:i))
            if (c >= iachar('a') .and. c <= iachar('z')) r(i:i) = achar(c - 32)
        end do
    end function upper

    pure logical function is_upper(c)
        character, intent(in) :: c
        is_upper = c >= 'A' .and. c <= 'Z'
    end function is_upper

    pure logical function is_lower_or_digit(c)
        character, intent(in) :: c
        is_lower_or_digit = (c >= 'a' .and. c <= 'z') .or. (c >= '0' .and. c <= '9')
    end function is_lower_or_digit

    !> CamelCase to snake_case: `CountsEntry` -> `counts_entry`,
    !> `HTTPServer` -> `http_server`. Characters that are not letters, digits or
    !> underscores become underscores; a leading digit or underscore gets an `x` prefix.
    pure function snake(s) result(r)
        character(len=*), intent(in) :: s
        character(len=:), allocatable :: r
        integer :: i
        character :: c
        r = ''
        do i = 1, len(s)
            c = s(i:i)
            if (is_upper(c)) then
                if (i > 1) then
                    if (is_lower_or_digit(s(i-1:i-1))) then
                        r = r // '_'
                    else if (is_upper(s(i-1:i-1)) .and. i < len(s)) then
                        if (s(i+1:i+1) >= 'a' .and. s(i+1:i+1) <= 'z') r = r // '_'
                    end if
                end if
                r = r // achar(iachar(c) + 32)
            else if (is_lower_or_digit(c) .or. c == '_') then
                r = r // c
            else
                r = r // '_'
            end if
        end do
        if (len(r) == 0) then
            r = 'x'
        else if (.not. (r(1:1) >= 'a' .and. r(1:1) <= 'z')) then
            r = 'x' // r
        end if
    end function snake

    !> FNV-1a 32-bit hash as 8 hex digits.
    pure function hash8(s) result(h)
        character(len=*), intent(in) :: s
        character(len=8) :: h
        integer(int64) :: v
        integer :: i
        v = int(z'811C9DC5', int64)
        do i = 1, len(s)
            v = ieor(v, int(iachar(s(i:i)), int64))
            v = iand(v * 16777619_int64, int(z'FFFFFFFF', int64))
        end do
        write(h, '(z8.8)') v
        h = lower(h)
    end function hash8

    !> Shorten a name to 63 characters, keeping it unique with a hash suffix.
    pure function fit_name(s) result(r)
        character(len=*), intent(in) :: s
        character(len=:), allocatable :: r
        if (len(s) <= MAX_NAME) then
            r = s
        else
            r = s(1:MAX_NAME - 9) // '_' // hash8(s)
        end if
    end function fit_name

    pure function replace_all(s, old, new) result(r)
        character(len=*), intent(in) :: s, old, new
        character(len=:), allocatable :: r
        integer :: i
        r = ''
        i = 1
        do while (i <= len(s))
            if (i + len(old) - 1 <= len(s)) then
                if (s(i:i+len(old)-1) == old) then
                    r = r // new
                    i = i + len(old)
                    cycle
                end if
            end if
            r = r // s(i:i)
            i = i + 1
        end do
    end function replace_all

    pure logical function starts_with(s, prefix)
        character(len=*), intent(in) :: s, prefix
        starts_with = .false.
        if (len(s) >= len(prefix)) starts_with = s(1:len(prefix)) == prefix
    end function starts_with

    pure logical function ends_with(s, suffix)
        character(len=*), intent(in) :: s, suffix
        ends_with = .false.
        if (len(s) >= len(suffix)) ends_with = s(len(s)-len(suffix)+1:) == suffix
    end function ends_with

end module pbgen_text
