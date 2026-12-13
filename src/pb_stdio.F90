!> Binary I/O on standard input and output.
!>
!> Standard Fortran cannot read stdin as a byte stream, so this calls the C
!> library's `read`/`write` (`_read`/`_write` on Windows) through `bind(C)`.
!> No C source is involved.
module pb_stdio
    use, intrinsic :: iso_c_binding, only: c_int, c_size_t, c_intptr_t, c_ptr, c_loc
    use pb_kinds
    implicit none
    private

    public :: pb_read_stdin, pb_write_stdout, pb_read_stdin_exact

    integer(c_int), parameter :: STDIN_FD = 0, STDOUT_FD = 1
    integer, parameter :: CHUNK = 65536

#ifdef _WIN32
    integer(c_int), parameter :: O_BINARY = int(z'8000', c_int)
    interface
        function c_read(fd, buf, n) bind(C, name='_read') result(r)
            import :: c_int, c_ptr
            integer(c_int), value :: fd
            type(c_ptr), value :: buf
            integer(c_int), value :: n
            integer(c_int) :: r
        end function c_read
        function c_write(fd, buf, n) bind(C, name='_write') result(r)
            import :: c_int, c_ptr
            integer(c_int), value :: fd
            type(c_ptr), value :: buf
            integer(c_int), value :: n
            integer(c_int) :: r
        end function c_write
        function c_setmode(fd, mode) bind(C, name='_setmode') result(r)
            import :: c_int
            integer(c_int), value :: fd, mode
            integer(c_int) :: r
        end function c_setmode
    end interface
#else
    interface
        function c_read(fd, buf, n) bind(C, name='read') result(r)
            import :: c_int, c_ptr, c_size_t, c_intptr_t
            integer(c_int), value :: fd
            type(c_ptr), value :: buf
            integer(c_size_t), value :: n
            integer(c_intptr_t) :: r
        end function c_read
        function c_write(fd, buf, n) bind(C, name='write') result(r)
            import :: c_int, c_ptr, c_size_t, c_intptr_t
            integer(c_int), value :: fd
            type(c_ptr), value :: buf
            integer(c_size_t), value :: n
            integer(c_intptr_t) :: r
        end function c_write
    end interface
#endif

    logical, save :: binary_mode_set = .false.

contains

    subroutine ensure_binary()
#ifdef _WIN32
        integer(c_int) :: r
        if (binary_mode_set) return
        r = c_setmode(STDIN_FD, O_BINARY)
        r = c_setmode(STDOUT_FD, O_BINARY)
#endif
        binary_mode_set = .true.
    end subroutine ensure_binary

    !> Read up to `n` bytes into buf(1:n); returns the count (0 at EOF, <0 on error).
    integer function raw_read(buf, n) result(got)
        integer(int8), intent(inout), target, contiguous :: buf(:)
        integer, intent(in) :: n
#ifdef _WIN32
        got = int(c_read(STDIN_FD, c_loc(buf(1)), int(n, c_int)))
#else
        got = int(c_read(STDIN_FD, c_loc(buf(1)), int(n, c_size_t)))
#endif
    end function raw_read

    !> Read all of standard input until end of file.
    subroutine pb_read_stdin(bytes, stat)
        integer(int8), allocatable, intent(out) :: bytes(:)
        integer, intent(out) :: stat
        integer(int8), allocatable, target :: buf(:)
        integer(int8), allocatable :: tmp(:)
        integer :: n, got

        call ensure_binary()
        allocate(buf(CHUNK))
        n = 0
        stat = PB_OK
        do
            if (size(buf) - n < CHUNK) then
                allocate(tmp(2*size(buf)))
                tmp(1:n) = buf(1:n)
                call move_alloc(tmp, buf)
            end if
            got = raw_read(buf(n+1:), CHUNK)
            if (got < 0) then
                stat = PB_ERR_IO
                exit
            end if
            if (got == 0) exit
            n = n + got
        end do
        bytes = buf(1:n)
    end subroutine pb_read_stdin

    !> Read exactly `n` bytes from standard input. `stat` is PB_ERR_TRUNCATED
    !> if end of file comes first (and `eof` is set if no byte was read at all).
    subroutine pb_read_stdin_exact(n, bytes, stat, eof)
        integer, intent(in) :: n
        integer(int8), allocatable, intent(out) :: bytes(:)
        integer, intent(out) :: stat
        logical, intent(out), optional :: eof
        integer(int8), allocatable, target :: buf(:)
        integer :: have, got

        call ensure_binary()
        allocate(buf(max(n, 1)))
        have = 0
        stat = PB_OK
        if (present(eof)) eof = .false.
        do while (have < n)
            got = raw_read(buf(have+1:), n - have)
            if (got < 0) then
                stat = PB_ERR_IO
                exit
            end if
            if (got == 0) then
                stat = PB_ERR_TRUNCATED
                if (present(eof)) eof = have == 0
                exit
            end if
            have = have + got
        end do
        bytes = buf(1:have)
    end subroutine pb_read_stdin_exact

    !> Write all of `bytes` to standard output.
    subroutine pb_write_stdout(bytes, stat)
        integer(int8), intent(in), target, contiguous :: bytes(:)
        integer, intent(out) :: stat
        integer :: done, put

        call ensure_binary()
        stat = PB_OK
        done = 0
        do while (done < size(bytes))
#ifdef _WIN32
            put = int(c_write(STDOUT_FD, c_loc(bytes(done+1)), int(size(bytes) - done, c_int)))
#else
            put = int(c_write(STDOUT_FD, c_loc(bytes(done+1)), int(size(bytes) - done, c_size_t)))
#endif
            if (put <= 0) then
                stat = PB_ERR_IO
                return
            end if
            done = done + put
        end do
    end subroutine pb_write_stdout

end module pb_stdio
