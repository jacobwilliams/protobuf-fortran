!> JSON (json-fortran) against protobuf, on the same Fortran data: encode to
!> bytes or text, decode back, write a file and read it back.
!>
!> Usage: bench-json <dir>   (files are written to <dir>)
!>
!> JSON is built and read with json-fortran's `json_core`, the way a program
!> maps its own types to JSON: a json_value tree is built from the Fortran
!> data and printed, or parsed and copied into the Fortran data, getting
!> each field by name. Decoding fills a new object each time for both
!> formats. Every JSON round trip is checked: the decoded object must encode
!> to the same protobuf bytes as the original.
!>
!> json-fortran must be built with `-DINT64` so that its integers hold int64
!> values (scripts/bench_json.py passes it).
module bench_json_mod
    use pb_runtime
    use json_module, only: json_core, json_value
    use json_kinds, only: IK
    use jbench_json_bench_pb, only: table, arrays, doc, node, STATUS_OK, STATUS_WARN, STATUS_FAIL
    implicit none
    private
    public :: run, make_table, make_arrays, make_doc, make_tree
    public :: table_to_json, table_from_json, arrays_to_json, arrays_from_json
    public :: doc_to_json, doc_from_json, node_to_json, node_from_json

    integer, parameter :: OP_PB_ENCODE = 1, OP_PB_DECODE = 2, OP_PB_WRITE = 3, OP_PB_READ = 4
    integer, parameter :: OP_JSON_ENCODE = 5, OP_JSON_DECODE = 6, OP_JSON_WRITE = 7, OP_JSON_READ = 8
    character(len=*), parameter :: OP_NAMES(4) = [character(len=6) :: 'encode', 'decode', 'write', 'read']
    real(real64), parameter :: MIN_TIME = 0.5_real64   !! seconds per measurement, at least

    !> Directory for the files written and read.
    character(len=:), allocatable, public :: dir
    !> json-fortran settings: compact output; exceptions are checked after each parse.
    type(json_core), public :: json

    abstract interface
        !> Build a JSON tree `p` from `msg`.
        subroutine to_json_iface(json, msg, p)
            import :: json_core, json_value, pb_message
            type(json_core), intent(inout) :: json
            class(pb_message), intent(in) :: msg
            type(json_value), pointer :: p
        end subroutine to_json_iface
        !> Fill the new object `msg` from JSON tree `p`.
        subroutine from_json_iface(json, p, msg)
            import :: json_core, json_value, pb_message
            type(json_core), intent(inout) :: json
            type(json_value), pointer :: p
            class(pb_message), intent(inout) :: msg
        end subroutine from_json_iface
    end interface

contains

    ! =======================================================================
    !  Timing
    ! =======================================================================

    !> Time every operation on `msg` for both formats and print the results.
    subroutine run(name, msg, to_json, from_json)
        character(len=*), intent(in) :: name
        class(pb_message), intent(in) :: msg
        procedure(to_json_iface) :: to_json
        procedure(from_json_iface) :: from_json
        integer(int8), allocatable :: bytes(:)
        character(len=:), allocatable :: text, pb_file, json_file
        type(json_value), pointer :: p
        real(real64) :: ms(8)
        integer :: k
        character(len=10) :: label

        pb_file = dir // '/' // name // '.bin'
        json_file = dir // '/' // name // '.json'
        bytes = msg%serialize()
        call to_json(json, msg, p)
        call json%print_to_string(p, text)
        call json%destroy(p)
        call check_round_trip()

        do k = 1, 8
            ms(k) = time_op(k)
        end do
        label = name
        do k = 1, 4
            write(*, '(a10, 1x, a9, 2(1x, f13.3), 1x, f13.1)') label, OP_NAMES(k), ms(k), ms(k + 4), ms(k + 4) / ms(k)
        end do
        write(*, '(a10, 1x, a9, 2(1x, f13.3), 1x, f13.1)') label, 'size (MB)', size(bytes) / 1.0e6_real64, &
            len(text) / 1.0e6_real64, real(len(text), real64) / size(bytes)
        write(*, '(a)') ''

    contains

        !> Mean milliseconds per run of operation `op`.
        real(real64) function time_op(op) result(ms_op)
            integer, intent(in) :: op
            integer :: reps
            real(real64) :: t0, secs
            reps = 0
            t0 = now()
            do
                call do_op(op)
                reps = reps + 1
                secs = now() - t0
                if (secs > MIN_TIME .and. reps >= 3) exit
            end do
            ms_op = 1000 * secs / reps
        end function time_op

        subroutine do_op(op)
            integer, intent(in) :: op
            integer(int8), allocatable :: b(:)
            character(len=:), allocatable :: s
            class(pb_message), allocatable :: fresh
            integer :: stat
            select case (op)
            case (OP_PB_ENCODE)
                b = msg%serialize()
            case (OP_PB_DECODE)
                allocate(fresh, mold=msg)
                call fresh%parse(bytes, stat)
                if (stat /= PB_OK) error stop 'protobuf decode failed'
            case (OP_PB_WRITE)
                call write_bytes(pb_file, msg%serialize())
            case (OP_PB_READ)
                call read_bytes(pb_file, b)
                allocate(fresh, mold=msg)
                call fresh%parse(b, stat)
                if (stat /= PB_OK) error stop 'protobuf read failed'
            case (OP_JSON_ENCODE)
                call to_json(json, msg, p)
                call json%print_to_string(p, s)
                call json%destroy(p)
            case (OP_JSON_DECODE)
                call json%deserialize(p, text)
                call check_json('JSON decode')
                allocate(fresh, mold=msg)
                call from_json(json, p, fresh)
                call json%destroy(p)
            case (OP_JSON_WRITE)
                call to_json(json, msg, p)
                call json%print(p, json_file)
                call json%destroy(p)
            case (OP_JSON_READ)
                call json%load(json_file, p)
                call check_json('JSON read')
                allocate(fresh, mold=msg)
                call from_json(json, p, fresh)
                call json%destroy(p)
            end select
        end subroutine do_op

        !> The JSON text must decode to the original data.
        subroutine check_round_trip()
            class(pb_message), allocatable :: back
            integer(int8), allocatable :: again(:)
            call json%deserialize(p, text)
            call check_json('JSON decode')
            allocate(back, mold=msg)
            call from_json(json, p, back)
            call json%destroy(p)
            again = back%serialize()
            if (size(again) /= size(bytes)) error stop 'JSON round trip changed the data (size)'
            if (any(again /= bytes)) error stop 'JSON round trip changed the data'
        end subroutine check_round_trip

    end subroutine run

    subroutine check_json(what)
        character(len=*), intent(in) :: what
        character(len=:), allocatable :: msg
        logical :: ok
        call json%check_for_errors(ok, msg)
        if (.not. ok) then
            write(*, '(a)') what // ' failed: ' // msg
            error stop 1
        end if
    end subroutine check_json

    subroutine write_bytes(path, b)
        character(len=*), intent(in) :: path
        integer(int8), intent(in) :: b(:)
        integer :: unit
        open(newunit=unit, file=path, access='stream', form='unformatted', status='replace')
        write(unit) b
        close(unit)
    end subroutine write_bytes

    subroutine read_bytes(path, b)
        character(len=*), intent(in) :: path
        integer(int8), allocatable, intent(out) :: b(:)
        integer :: unit, nb
        open(newunit=unit, file=path, access='stream', form='unformatted', status='old', action='read')
        inquire(unit=unit, size=nb)
        allocate(b(nb))
        read(unit) b
        close(unit)
    end subroutine read_bytes

    real(real64) function now()
        integer(int64) :: c, rate
        call system_clock(c, rate)
        now = real(c, real64) / real(rate, real64)
    end function now

    ! =======================================================================
    !  Workloads
    ! =======================================================================

    subroutine make_table(m, n)
        type(table), intent(out) :: m
        integer, intent(in) :: n
        integer :: i
        character(len=32) :: buf
        allocate(m%rows(n))
        do i = 1, n
            associate (r => m%rows(i))
                r%id = i
                r%count = 1000000007_int64 * i
                r%flags = 4000000000_int64 - i
                r%ratio = real(i, real32) / 7
                r%value = sin(real(i, real64)) * 1.0e6_real64
                r%active = mod(i, 3) /= 0
                write(buf, '(a, i0)') 'sensor-', i
                r%name = trim(buf)
                select case (mod(i, 3))
                case (0);    r%status = STATUS_OK
                case (1);    r%status = STATUS_WARN
                case default; r%status = STATUS_FAIL
                end select
            end associate
        end do
    end subroutine make_table

    subroutine make_arrays(m, n)
        type(arrays), intent(out) :: m
        integer, intent(in) :: n
        integer :: i
        m%r64 = [(exp(real(i, real64) / n) * cos(real(i, real64)), i = 1, n)]
        m%r32 = [(real(i, real32) / 3, i = 1, n)]
        m%i32 = [(mod(i * 7919, 200001) - 100000, i = 1, n)]
        m%i64 = [(int(i, int64) * 98765432101_int64, i = 1, n)]
        m%mask = [(mod(i, 5) < 2, i = 1, n)]
    end subroutine make_arrays

    subroutine make_doc(m, nlines, nmeta)
        type(doc), intent(out) :: m
        integer, intent(in) :: nlines, nmeta
        character(len=*), parameter :: extra(4) = [character(len=40) :: &
            'say "hello" to C:\temp', &
            'tab' // char(9) // 'separated' // char(9) // 'columns', &
            'naïve café, π ≈ 3.14159', &
            'line one' // char(10) // 'line two']
        integer :: i
        character(len=96) :: buf
        m%title = 'Benchmark document: JSON vs protobuf'
        allocate(m%lines(nlines))
        do i = 1, nlines
            write(buf, '(a, i0, a)') 'Line ', i, ': the quick brown fox jumps over the lazy dog;'
            m%lines(i)%s = trim(buf) // ' ' // trim(extra(mod(i, 4) + 1))
        end do
        allocate(m%meta(nmeta))
        do i = 1, nmeta
            write(buf, '(a, i0)') 'key-', i
            m%meta(i)%key = trim(buf)
            write(buf, '(a, i0)') 'value for key ', i
            m%meta(i)%value = trim(buf)
        end do
    end subroutine make_doc

    !> Complete tree: `depth` levels below `m`, `width` children per node.
    recursive subroutine make_tree(m, depth, width)
        type(node), intent(out) :: m
        integer, intent(in) :: depth, width
        integer :: i
        character(len=16) :: buf
        m%value = depth * 1000 + width
        write(buf, '(a, i0)') 'level-', depth
        m%label = trim(buf)
        if (depth == 0) return
        allocate(m%children(width))
        do i = 1, width
            call make_tree(m%children(i), depth - 1, width)
        end do
    end subroutine make_tree

    ! =======================================================================
    !  Fortran data <-> JSON
    ! =======================================================================

    subroutine table_to_json(json, msg, p)
        type(json_core), intent(inout) :: json
        class(pb_message), intent(in) :: msg
        type(json_value), pointer :: p
        type(json_value), pointer :: arr, obj
        integer :: i
        select type (msg)
        type is (table)
            call json%create_object(p, '')
            call json%create_array(arr, 'rows')
            call json%add(p, arr)
            do i = 1, size(msg%rows)
                associate (r => msg%rows(i))
                    call json%create_object(obj, '')
                    call json%add(arr, obj)
                    call json%add(obj, 'id', int(r%id, IK))
                    call json%add(obj, 'count', int(r%count, IK))
                    call json%add(obj, 'flags', int(r%flags, IK))
                    call json%add(obj, 'ratio', r%ratio)
                    call json%add(obj, 'value', r%value)
                    call json%add(obj, 'active', r%active)
                    call json%add(obj, 'name', pb_str(r%name))
                    call json%add(obj, 'status', int(r%status, IK))
                end associate
            end do
        end select
    end subroutine table_to_json

    subroutine table_from_json(json, p, msg)
        type(json_core), intent(inout) :: json
        type(json_value), pointer :: p
        class(pb_message), intent(inout) :: msg
        type(json_value), pointer :: arr, obj, next
        integer(IK) :: iv
        integer :: i
        select type (msg)
        type is (table)
            call json%get(p, 'rows', arr)
            allocate(msg%rows(json%count(arr)))
            call json%get_child(arr, obj)
            do i = 1, size(msg%rows)
                associate (r => msg%rows(i))
                    call json%get(obj, 'id', iv);     r%id = int(iv, int32)
                    call json%get(obj, 'count', iv);  r%count = iv
                    call json%get(obj, 'flags', iv);  r%flags = iv
                    call json%get(obj, 'ratio', r%ratio)
                    call json%get(obj, 'value', r%value)
                    call json%get(obj, 'active', r%active)
                    call json%get(obj, 'name', r%name)
                    call json%get(obj, 'status', iv); r%status = int(iv, int32)
                end associate
                call json%get_next(obj, next)
                obj => next
            end do
        end select
    end subroutine table_from_json

    subroutine arrays_to_json(json, msg, p)
        type(json_core), intent(inout) :: json
        class(pb_message), intent(in) :: msg
        type(json_value), pointer :: p
        select type (msg)
        type is (arrays)
            call json%create_object(p, '')
            call json%add(p, 'r64', msg%r64)
            call json%add(p, 'r32', msg%r32)
            call json%add(p, 'i32', int(msg%i32, IK))
            call json%add(p, 'i64', int(msg%i64, IK))
            call json%add(p, 'mask', msg%mask)
        end select
    end subroutine arrays_to_json

    subroutine arrays_from_json(json, p, msg)
        type(json_core), intent(inout) :: json
        type(json_value), pointer :: p
        class(pb_message), intent(inout) :: msg
        integer(IK), allocatable :: iv(:)
        select type (msg)
        type is (arrays)
            call json%get(p, 'r64', msg%r64)
            call json%get(p, 'r32', msg%r32)
            call json%get(p, 'i32', iv)
            msg%i32 = int(iv, int32)
            call json%get(p, 'i64', iv)
            msg%i64 = iv
            call json%get(p, 'mask', msg%mask)
        end select
    end subroutine arrays_from_json

    subroutine doc_to_json(json, msg, p)
        type(json_core), intent(inout) :: json
        class(pb_message), intent(in) :: msg
        type(json_value), pointer :: p
        type(json_value), pointer :: arr, obj
        integer :: i
        select type (msg)
        type is (doc)
            call json%create_object(p, '')
            call json%add(p, 'title', pb_str(msg%title))
            call json%create_array(arr, 'lines')
            call json%add(p, arr)
            do i = 1, size(msg%lines)
                call json%add(arr, '', msg%lines(i)%s)
            end do
            call json%create_object(obj, 'meta')
            call json%add(p, obj)
            do i = 1, size(msg%meta)
                call json%add(obj, msg%meta(i)%key, msg%meta(i)%value)
            end do
        end select
    end subroutine doc_to_json

    subroutine doc_from_json(json, p, msg)
        type(json_core), intent(inout) :: json
        type(json_value), pointer :: p
        class(pb_message), intent(inout) :: msg
        type(json_value), pointer :: arr, obj, c, next
        integer :: i
        select type (msg)
        type is (doc)
            call json%get(p, 'title', msg%title)
            call json%get(p, 'lines', arr)
            allocate(msg%lines(json%count(arr)))
            call json%get_child(arr, c)
            do i = 1, size(msg%lines)
                call json%get(c, msg%lines(i)%s)
                call json%get_next(c, next)
                c => next
            end do
            call json%get(p, 'meta', obj)
            allocate(msg%meta(json%count(obj)))
            call json%get_child(obj, c)
            do i = 1, size(msg%meta)
                call json%info(c, name=msg%meta(i)%key)
                call json%get(c, msg%meta(i)%value)
                call json%get_next(c, next)
                c => next
            end do
        end select
    end subroutine doc_from_json

    subroutine node_to_json(json, msg, p)
        type(json_core), intent(inout) :: json
        class(pb_message), intent(in) :: msg
        type(json_value), pointer :: p
        select type (msg)
        type is (node)
            call json%create_object(p, '')
            call add_node(json, msg, p)
        end select
    end subroutine node_to_json

    recursive subroutine add_node(json, m, p)
        type(json_core), intent(inout) :: json
        type(node), intent(in) :: m
        type(json_value), pointer :: p
        type(json_value), pointer :: arr, obj
        integer :: i
        call json%add(p, 'value', int(m%value, IK))
        call json%add(p, 'label', pb_str(m%label))
        if (.not. allocated(m%children)) return
        if (size(m%children) == 0) return
        call json%create_array(arr, 'children')
        call json%add(p, arr)
        do i = 1, size(m%children)
            call json%create_object(obj, '')
            call json%add(arr, obj)
            call add_node(json, m%children(i), obj)
        end do
    end subroutine add_node

    subroutine node_from_json(json, p, msg)
        type(json_core), intent(inout) :: json
        type(json_value), pointer :: p
        class(pb_message), intent(inout) :: msg
        select type (msg)
        type is (node)
            call get_node(json, p, msg)
        end select
    end subroutine node_from_json

    recursive subroutine get_node(json, p, m)
        type(json_core), intent(inout) :: json
        type(json_value), pointer :: p
        type(node), intent(inout) :: m
        type(json_value), pointer :: arr, c, next
        integer(IK) :: iv
        logical :: found
        integer :: i
        call json%get(p, 'value', iv)
        m%value = int(iv, int32)
        call json%get(p, 'label', m%label)
        call json%get(p, 'children', arr, found)
        if (.not. found) return
        allocate(m%children(json%count(arr)))
        call json%get_child(arr, c)
        do i = 1, size(m%children)
            call get_node(json, c, m%children(i))
            call json%get_next(c, next)
            c => next
        end do
    end subroutine get_node

end module bench_json_mod

program bench_json
    use bench_json_mod
    use jbench_json_bench_pb, only: table, arrays, doc, node
    implicit none
    integer :: n
    type(table) :: t
    type(arrays) :: a
    type(doc) :: d
    type(node) :: tree

    call get_command_argument(1, length=n)
    if (n == 0) error stop 'usage: bench-json <output dir>'
    allocate(character(len=n) :: dir)
    call get_command_argument(1, dir)
    call json%initialize(no_whitespace=.true., compact_reals=.true.)

    write(*, '(a)') 'Times in milliseconds per operation (each the mean over at least 0.5 s).'
    write(*, '(a)') ''
    write(*, '(a10, 1x, a9, 3(1x, a13))') 'workload  ', 'operation', 'protobuf', 'JSON', 'JSON/protobuf'

    call make_table(t, 20000)
    call run('table', t, table_to_json, table_from_json)
    call make_arrays(a, 100000)
    call run('arrays', a, arrays_to_json, arrays_from_json)
    call make_doc(d, 20000, 2000)
    call run('text', d, doc_to_json, doc_from_json)
    call make_tree(tree, 6, 5)
    call run('tree', tree, node_to_json, node_from_json)

end program bench_json
