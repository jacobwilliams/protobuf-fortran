!> Encode/decode benchmark for the Fortran runtime and generated code.
!>
!> Usage: bench-fortran <dir> [workload]
!> Builds three workloads (records, points, tree), writes each encoding to
!> <dir>/<name>.bin (so the C++ benchmark parses the same bytes), and prints
!> one line per measurement:  <workload> <operation> <MB/s> <bytes>
program bench_fortran
    use pb_runtime
    use bench_bench_pb, only: records, points, node, dict
    implicit none

    character(len=:), allocatable :: dir
    character(len=16) :: only
    integer :: n
    type(records) :: r
    type(points) :: p
    type(node) :: t
    type(dict) :: d

    call get_command_argument(1, length=n)
    if (n == 0) error stop 'usage: bench-fortran <output dir>'
    allocate(character(len=n) :: dir)
    call get_command_argument(1, dir)
    call get_command_argument(2, only)    ! optional: run one workload (for profiling)

    if (wanted('records')) then
        call make_records(r, 20000)
        call run('records', r)
    end if
    if (wanted('points')) then
        call make_points(p, 200000)
        call run('points', p)
    end if
    if (wanted('tree')) then
        call make_tree(t, 7, 5)
        call run('tree', t)
    end if
    if (wanted('map')) then
        call make_dict(d, 50000)
        call run('map', d)
    end if

contains

    logical function wanted(name)
        character(len=*), intent(in) :: name
        wanted = len_trim(only) == 0 .or. trim(only) == name
    end function wanted

    !> Time serialize, byte_size and parse of `msg`; write its encoding to a file.
    subroutine run(name, msg)
        character(len=*), intent(in) :: name
        class(pb_message), intent(inout) :: msg
        integer(int8), allocatable :: bytes(:), again(:)
        integer :: reps, stat, unit, total
        real(real64) :: t0, secs

        bytes = msg%serialize()
        open(newunit=unit, file=dir // '/' // name // '.bin', access='stream', form='unformatted', &
            status='replace')
        write(unit) bytes
        close(unit)

        ! serialize
        reps = 0
        t0 = now()
        do
            again = msg%serialize()
            reps = reps + 1
            secs = now() - t0
            if (secs > 1.0_real64 .and. reps >= 3) exit
        end do
        call report(name, 'serialize', size(bytes), reps, secs)

        ! byte_size
        reps = 0
        total = 0
        t0 = now()
        do
            total = total + mod(msg%byte_size(), 7)
            reps = reps + 1
            secs = now() - t0
            if (secs > 1.0_real64 .and. reps >= 3) exit
        end do
        if (total < 0) print *, total    ! keep the calls from being optimized away
        call report(name, 'byte_size', size(bytes), reps, secs)

        ! parse (into the same object each time, as the C++ benchmark does)
        reps = 0
        t0 = now()
        do
            call msg%parse(bytes, stat)
            if (stat /= PB_OK) error stop 'parse failed'
            reps = reps + 1
            secs = now() - t0
            if (secs > 1.0_real64 .and. reps >= 3) exit
        end do
        call report(name, 'parse', size(bytes), reps, secs)

        ! parse into a new object each time (allocation and freeing included)
        reps = 0
        t0 = now()
        do
            block
                class(pb_message), allocatable :: fresh
                allocate(fresh, mold=msg)
                call fresh%parse(bytes, stat)
                if (stat /= PB_OK) error stop 'parse failed'
            end block
            reps = reps + 1
            secs = now() - t0
            if (secs > 1.0_real64 .and. reps >= 3) exit
        end do
        call report(name, 'parse_new', size(bytes), reps, secs)

        again = msg%serialize()
        if (size(again) /= size(bytes)) error stop 'round trip changed the size'
        if (any(again /= bytes)) error stop 'round trip changed the bytes'
    end subroutine run

    subroutine report(name, op, nbytes, reps, secs)
        character(len=*), intent(in) :: name, op
        integer, intent(in) :: nbytes, reps
        real(real64), intent(in) :: secs
        write(*, '(a, 1x, a, 1x, f0.1, 1x, i0)') name, op, real(nbytes, real64) * reps / secs / 1.0e6_real64, nbytes
    end subroutine report

    real(real64) function now()
        integer(int64) :: c, rate
        call system_clock(c, rate)
        now = real(c, real64) / real(rate, real64)
    end function now

    subroutine make_records(m, n)
        type(records), intent(out) :: m
        integer, intent(in) :: n
        integer :: i, k
        character(len=32) :: buf
        allocate(m%records(n))
        do i = 1, n
            associate (r => m%records(i))
                r%id = 1000000_int64 * i
                write(buf, '(a, i0)') 'record-', i
                r%name = trim(buf)
                r%values = [(sin(real(i + k, real64)), k = 1, 16)]
                r%counts = [(mod(i * k * 7919, 100000) - 500, k = 1, 8)]
                allocate(r%position)
                r%position%x = i * 0.5_real64
                r%position%y = -i * 0.25_real64
                r%position%z = 1.0_real64 / i
                allocate(r%tags(3))
                r%tags(1)%s = 'alpha'
                r%tags(2)%s = 'beta-' // trim(buf)
                r%tags(3)%s = 'gamma'
                r%blob = [(int(mod(i + k, 256) - 128, int8), k = 1, 24)]
                allocate(r%attrs(2))
                r%attrs(1)%key = 'width';  r%attrs(1)%value = i
                r%attrs(2)%key = 'height'; r%attrs(2)%value = 2_int64 * i
                r%delta = merge(i, -i, mod(i, 2) == 0)
                r%flag = mod(i, 3) == 0
                r%stamp = 1700000000000_int64 + i
            end associate
        end do
    end subroutine make_records

    subroutine make_points(m, n)
        type(points), intent(out) :: m
        integer, intent(in) :: n
        integer :: i
        allocate(m%points(n))
        do i = 1, n
            m%points(i)%x = i
            m%points(i)%y = i * 0.5_real64
            m%points(i)%z = -i * 0.25_real64
        end do
    end subroutine make_points

    !> Complete tree: `depth` levels below `m`, `width` children per node.
    recursive subroutine make_tree(m, depth, width)
        type(node), intent(out) :: m
        integer, intent(in) :: depth, width
        integer :: i
        character(len=16) :: buf
        m%value = depth * 1000 + width
        write(buf, '(a, i0)') 'n', depth
        m%label = trim(buf)
        if (depth == 0) return
        allocate(m%children(width))
        do i = 1, width
            call make_tree(m%children(i), depth - 1, width)
        end do
    end subroutine make_tree

    subroutine make_dict(m, n)
        type(dict), intent(out) :: m
        integer, intent(in) :: n
        integer :: i
        character(len=16) :: buf
        allocate(m%entries(n))
        do i = 1, n
            write(buf, '(a, i0)') 'key', i
            m%entries(i)%key = trim(buf)
            m%entries(i)%value = 3_int64 * i
        end do
    end subroutine make_dict

end program bench_fortran
