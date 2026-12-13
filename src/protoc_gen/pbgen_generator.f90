!> Code generator behind protoc-gen-fortran: CodeGeneratorRequest in,
!> CodeGeneratorResponse out. The style of the generated code is documented in
!> test/protos/sample.proto's generated module and in PLAN.md.
module pbgen_generator
    use pb_runtime
    use pbgen_text
    use google_protobuf_descriptor_pb, only: descriptor_proto, field_descriptor_proto, &
        enum_descriptor_proto, oneof_descriptor_proto, file_descriptor_proto
    use google_protobuf_compiler_plugin_pb, only: code_generator_request, code_generator_response, &
        code_generator_response_file, CODE_GENERATOR_RESPONSE_FEATURE_PROTO3_OPTIONAL
    implicit none
    private

    public :: generate

    ! google.protobuf.FieldDescriptorProto.Type
    integer, parameter :: T_DOUBLE = 1, T_FLOAT = 2, T_INT64 = 3, T_UINT64 = 4, T_INT32 = 5, &
        T_FIXED64 = 6, T_FIXED32 = 7, T_BOOL = 8, T_STRING = 9, T_GROUP = 10, T_MESSAGE = 11, &
        T_BYTES = 12, T_UINT32 = 13, T_ENUM = 14, T_SFIXED32 = 15, T_SFIXED64 = 16, &
        T_SINT32 = 17, T_SINT64 = 18
    ! google.protobuf.FieldDescriptorProto.Label
    integer, parameter :: L_REQUIRED = 2, L_REPEATED = 3

    ! How a field records presence in the generated type
    integer, parameter :: P_IMPLICIT = 1  !! proto3 scalar: written when not the default
    integer, parameter :: P_HAS      = 2  !! has_<name> flag (proto2, proto3 optional)
    integer, parameter :: P_MESSAGE  = 3  !! allocatable message: present when allocated
    integer, parameter :: P_ONEOF    = 4  !! member of a oneof: present when <oneof>_case matches
    integer, parameter :: P_REPEATED = 5  !! repeated field
    integer, parameter :: P_ALWAYS   = 6  !! map entry key/value: always written
    integer, parameter :: P_MAP      = 7  !! map field (repeated map entries)

    ! How a nested message is parsed (see add_msg_read)
    integer, parameter :: MODE_REPLACE = 1, MODE_FIRST = 2, MODE_MERGE = 3

    character(len=*), parameter :: GEN_VERSION = '0.1.0'

    type :: msg_t
        character(len=:), allocatable :: fqn, fname
        integer :: file = 0
        logical :: map_entry = .false.
        logical :: needs_init = .false.   !! has required fields, directly or in contained messages
        integer, allocatable :: subs(:)   !! messages used by its fields (indices into msgs)
        type(descriptor_proto) :: d
    end type msg_t

    type :: enum_t
        character(len=:), allocatable :: fqn
        integer :: file = 0
        logical :: closed = .false.
        integer(int32), allocatable :: numbers(:)
        type(pb_string), allocatable :: names(:), consts(:)
    end type enum_t

    type :: file_t
        character(len=:), allocatable :: proto_name, module, out_name
        logical :: proto3 = .false.
        type(name_set) :: ns
    end type file_t

    type :: field_t
        character(len=:), allocatable :: proto_name, comp, has_comp, tname, default_expr, put_proc
        integer(int32) :: num = 0
        integer :: type = 0, presence = 0, oneof = 0, msg = 0, enum = 0
        logical :: packed = .false., closed_enum = .false., check_utf8 = .false., required = .false.
        logical :: poly = .false.   !! scalar message field in a recursion cycle: declared class(T)
    end type field_t

    type :: oneof_t
        character(len=:), allocatable :: name, case_comp, const_prefix, clear_proc
        logical :: real = .false.
    end type oneof_t

    !> Per-message layout, computed while generating a file.
    type :: minfo_t
        integer :: m = 0
        type(field_t), allocatable :: fields(:)
        type(oneof_t), allocatable :: oneofs(:)
        integer, allocatable :: by_number(:)
        character(len=:), allocatable :: p_ser, p_parse, p_size, p_clear, p_init
        !> Fast parse of a flat message (see emit_parse_flat), or '' if it has none.
        character(len=:), allocatable :: p_flat
    end type minfo_t

    ! Generator state: one generation per process.
    type(msg_t), allocatable :: msgs(:)
    type(enum_t), allocatable :: enums(:)
    type(file_t), allocatable :: files(:)
    integer :: n_msgs = 0, n_enums = 0
    character(len=:), allocatable :: err

    ! Per-file state while generating
    type(minfo_t), allocatable :: infos(:)
    type(pb_string), allocatable :: imp_fqn(:), imp_alias(:), imp_name(:), imp_module(:)
    type(pb_string), allocatable :: grow_type(:), grow_proc(:)
    logical :: used_i32, used_i64, used_r32, used_r64, used_l, used_s, used_b, used_t32
    logical :: used_at, used_sub   ! locals for embedded messages (serialize / parse)
    logical :: used_flat           ! local pbl_ok, for nested flat messages (parse)

contains

    ! =======================================================================
    !  Entry point
    ! =======================================================================

    subroutine generate(req, resp)
        type(code_generator_request), intent(in) :: req
        type(code_generator_response), intent(out) :: resp
        character(len=:), allocatable :: prefix, content
        integer :: i, k, n_out
        type(code_generator_response_file), allocatable :: out_files(:)

        resp%supported_features = int(CODE_GENERATOR_RESPONSE_FEATURE_PROTO3_OPTIONAL, int64)
        resp%has_supported_features = .true.
        err = ''
        call parse_parameter(pb_str(req%parameter), prefix)
        if (len(err) > 0) then
            call fail(resp)
            return
        end if

        n_msgs = 0
        n_enums = 0
        allocate(msgs(16), enums(16))
        allocate(files(size(req%proto_file)))
        do i = 1, size(req%proto_file)
            call collect_file(i, req%proto_file(i), prefix)
            if (len(err) > 0) then
                call fail(resp)
                return
            end if
        end do

        call link_messages()
        call mark_needs_init()

        allocate(out_files(size(req%file_to_generate)))
        n_out = 0
        do k = 1, size(req%file_to_generate)
            do i = 1, size(files)
                if (files(i)%proto_name == pb_str(req%file_to_generate(k)%s)) exit
            end do
            if (i > size(files)) then
                err = 'file to generate not found in request: ' // pb_str(req%file_to_generate(k)%s)
                exit
            end if
            content = generate_file(i)
            if (len(err) > 0) then
                err = files(i)%proto_name // ': ' // err
                exit
            end if
            n_out = n_out + 1
            out_files(n_out)%name = files(i)%out_name
            out_files(n_out)%has_name = .true.
            out_files(n_out)%content = content
            out_files(n_out)%has_content = .true.
        end do
        if (len(err) > 0) then
            call fail(resp)
            return
        end if
        resp%file = out_files(1:n_out)
    end subroutine generate

    !> Mark the messages that need an is_initialized check: those with required
    !> fields, and those containing (at any depth) a message that has them.
    subroutine mark_needs_init()
        integer :: m
        logical :: changed
        do m = 1, n_msgs
            if (allocated(msgs(m)%d%field)) msgs(m)%needs_init = any(msgs(m)%d%field%label == L_REQUIRED)
        end do
        changed = .true.
        do while (changed)
            changed = .false.
            do m = 1, n_msgs
                if (msgs(m)%needs_init) cycle
                if (any(msgs(msgs(m)%subs)%needs_init)) then
                    msgs(m)%needs_init = .true.
                    changed = .true.
                end if
            end do
        end do
    end subroutine mark_needs_init

    !> Record, for each message, the messages its fields use.
    subroutine link_messages()
        integer :: m, j, n, sub
        integer, allocatable :: subs(:)
        do m = 1, n_msgs
            n = 0
            allocate(subs(size_of_fields(msgs(m)%d%field)))
            do j = 1, size(subs)
                if (.not. is_msg(msgs(m)%d%field(j)%type)) cycle
                sub = find_msg(pb_str(msgs(m)%d%field(j)%type_name))
                if (sub == 0) cycle
                n = n + 1
                subs(n) = sub
            end do
            msgs(m)%subs = subs(1:n)
            deallocate(subs)
        end do
    end subroutine link_messages

    !> True when message `target` can be reached from message `from` through
    !> message fields (including `from == target`).
    logical function reaches(from, target)
        integer, intent(in) :: from, target
        logical, allocatable :: seen(:)
        integer, allocatable :: stack(:)
        integer :: top, m, k
        allocate(seen(n_msgs), stack(n_msgs))
        seen = .false.
        top = 1
        stack(1) = from
        seen(from) = .true.
        reaches = .false.
        do while (top > 0)
            m = stack(top)
            top = top - 1
            if (m == target) then
                reaches = .true.
                return
            end if
            do k = 1, size(msgs(m)%subs)
                if (seen(msgs(m)%subs(k))) cycle
                seen(msgs(m)%subs(k)) = .true.
                top = top + 1
                stack(top) = msgs(m)%subs(k)
            end do
        end do
    end function reaches

    subroutine fail(resp)
        type(code_generator_response), intent(inout) :: resp
        resp%error = 'protoc-gen-fortran: ' // err
        resp%has_error = .true.
    end subroutine fail

    !> Plugin parameters: comma-separated key=value pairs (--fortran_opt=...).
    subroutine parse_parameter(param, prefix)
        character(len=*), intent(in) :: param
        character(len=:), allocatable, intent(out) :: prefix
        character(len=:), allocatable :: rest, item, key, val
        integer :: c, e
        prefix = ''
        rest = param
        do while (len(rest) > 0)
            c = index(rest, ',')
            if (c == 0) then
                item = rest
                rest = ''
            else
                item = rest(1:c-1)
                rest = rest(c+1:)
            end if
            if (len(item) == 0) cycle
            e = index(item, '=')
            if (e == 0) then
                key = item
                val = ''
            else
                key = item(1:e-1)
                val = item(e+1:)
            end if
            select case (key)
            case ('module_prefix')
                prefix = lower(val)
            case default
                err = 'unknown option "' // key // '" (supported: module_prefix)'
                return
            end select
        end do
    end subroutine parse_parameter

    ! =======================================================================
    !  Collection: names for every type and enum value in the request
    ! =======================================================================

    subroutine collect_file(i, f, prefix)
        integer, intent(in) :: i
        type(file_descriptor_proto), intent(in) :: f
        character(len=*), intent(in) :: prefix
        character(len=:), allocatable :: name, base, leaf, pkg, scope, syntax
        integer :: j, slash

        name = pb_str(f%name)
        syntax = pb_str(f%syntax)
        if (syntax == 'editions') then
            err = name // ': editions are not supported yet'
            return
        end if
        files(i)%proto_name = name
        files(i)%proto3 = syntax == 'proto3'

        base = name
        if (ends_with(base, '.proto')) base = base(1:len(base) - 6)
        files(i)%out_name = base // '_pb.f90'
        slash = index(base, '/', back=.true.)
        leaf = base(slash+1:)
        pkg = pb_str(f%package)
        if (len(pkg) > 0) then
            files(i)%module = identifier(prefix // pkg // '_' // leaf // '_pb')
        else
            files(i)%module = identifier(prefix // leaf // '_pb')
        end if

        call reserve_common(files(i)%ns)
        call files(i)%ns%reserve(files(i)%module)

        scope = ''
        if (len(pkg) > 0) scope = '.' // pkg
        do j = 1, size_of_enums(f%enum_type)
            call collect_enum(f%enum_type(j), scope, '', i)
        end do
        do j = 1, size_of_msgs(f%message_type)
            call collect_msg(f%message_type(j), scope, '', i)
            if (len(err) > 0) return
        end do
    end subroutine collect_file

    !> Names every generated module must keep free.
    subroutine reserve_common(ns)
        type(name_set), intent(inout) :: ns
        integer :: k
        ! runtime module and kinds, intrinsic type names, dummy argument names of
        ! the type-bound procedures, and intrinsics that generated code calls
        character(len=16), parameter :: words(*) = [character(len=16) :: &
            'pb_runtime', 'int8', 'int32', 'int64', 'real32', 'real64', &
            'integer', 'real', 'logical', 'character', 'complex', 'doubleprecision', &
            'double', 'type', 'class', 'procedure', 'none', 'self', 'out', 'in', 'stat', &
            'allocated', 'size', 'transfer', 'sum', 'int', 'any', 'ior', 'ishft', 'ibset', &
            'huge', 'max', 'move_alloc']
        do k = 1, size(words)
            call ns%reserve(trim(words(k)))
        end do
    end subroutine reserve_common

    !> Lower-case identifier: letters, digits and underscores, starting with a letter.
    function identifier(s) result(r)
        character(len=*), intent(in) :: s
        character(len=:), allocatable :: r
        integer :: k
        character :: c
        r = lower(s)
        do k = 1, len(r)
            c = r(k:k)
            if (.not. ((c >= 'a' .and. c <= 'z') .or. (c >= '0' .and. c <= '9'))) r(k:k) = '_'
        end do
        if (len(r) == 0) r = 'x'
        if (.not. (r(1:1) >= 'a' .and. r(1:1) <= 'z')) r = 'x' // r
        r = fit_name(r)
    end function identifier

    integer function size_of_msgs(a)
        type(descriptor_proto), allocatable, intent(in) :: a(:)
        size_of_msgs = 0
        if (allocated(a)) size_of_msgs = size(a)
    end function size_of_msgs

    integer function size_of_enums(a)
        type(enum_descriptor_proto), allocatable, intent(in) :: a(:)
        size_of_enums = 0
        if (allocated(a)) size_of_enums = size(a)
    end function size_of_enums

    integer function size_of_fields(a)
        type(field_descriptor_proto), allocatable, intent(in) :: a(:)
        size_of_fields = 0
        if (allocated(a)) size_of_fields = size(a)
    end function size_of_fields

    integer function size_of_oneofs(a)
        type(oneof_descriptor_proto), allocatable, intent(in) :: a(:)
        size_of_oneofs = 0
        if (allocated(a)) size_of_oneofs = size(a)
    end function size_of_oneofs

    recursive subroutine collect_msg(d, scope, parent, i)
        type(descriptor_proto), intent(in) :: d
        character(len=*), intent(in) :: scope, parent
        integer, intent(in) :: i
        type(msg_t), allocatable :: tmp(:)
        character(len=:), allocatable :: fqn, fname
        integer :: j

        fqn = scope // '.' // pb_str(d%name)
        if (len(parent) == 0) then
            fname = files(i)%ns%claim(snake(pb_str(d%name)))
        else
            fname = files(i)%ns%claim(parent // '_' // snake(pb_str(d%name)))
        end if

        if (n_msgs >= size(msgs)) then
            allocate(tmp(2*size(msgs)))
            tmp(1:n_msgs) = msgs(1:n_msgs)
            call move_alloc(tmp, msgs)
        end if
        n_msgs = n_msgs + 1
        msgs(n_msgs)%fqn = fqn
        msgs(n_msgs)%fname = fname
        msgs(n_msgs)%file = i
        msgs(n_msgs)%d = d
        msgs(n_msgs)%map_entry = .false.
        if (allocated(d%options)) msgs(n_msgs)%map_entry = d%options%map_entry

        do j = 1, size_of_enums(d%enum_type)
            call collect_enum(d%enum_type(j), fqn, fname, i)
        end do
        do j = 1, size_of_msgs(d%nested_type)
            call collect_msg(d%nested_type(j), fqn, fname, i)
        end do
    end subroutine collect_msg

    subroutine collect_enum(e, scope, parent, i)
        type(enum_descriptor_proto), intent(in) :: e
        character(len=*), intent(in) :: scope, parent
        integer, intent(in) :: i
        type(enum_t), allocatable :: tmp(:)
        integer :: j, nv

        if (n_enums >= size(enums)) then
            allocate(tmp(2*size(enums)))
            tmp(1:n_enums) = enums(1:n_enums)
            call move_alloc(tmp, enums)
        end if
        n_enums = n_enums + 1
        associate (en => enums(n_enums))
            en%fqn = scope // '.' // pb_str(e%name)
            en%file = i
            en%closed = .not. files(i)%proto3
            nv = 0
            if (allocated(e%value)) nv = size(e%value)
            allocate(en%numbers(nv), en%names(nv), en%consts(nv))
            do j = 1, nv
                en%numbers(j) = e%value(j)%number
                en%names(j)%s = pb_str(e%value(j)%name)
                ! Enum values are siblings of the enum, as in C++: prefix nested ones
                ! with the enclosing message's name.
                if (len(parent) == 0) then
                    en%consts(j)%s = files(i)%ns%claim(upper(letter_first(en%names(j)%s)))
                else
                    en%consts(j)%s = files(i)%ns%claim(upper(parent // '_' // identifier_keep_case(en%names(j)%s)))
                end if
            end do
        end associate
    end subroutine collect_enum

    !> Valid Fortran name keeping case: `_field_name3` -> `x_field_name3`.
    function letter_first(s) result(r)
        character(len=*), intent(in) :: s
        character(len=:), allocatable :: r
        r = identifier_keep_case(s)
        if (len(r) == 0) then
            r = 'x'
        else if (.not. ((r(1:1) >= 'a' .and. r(1:1) <= 'z') .or. (r(1:1) >= 'A' .and. r(1:1) <= 'Z'))) then
            r = 'x' // r
        end if
    end function letter_first

    function identifier_keep_case(s) result(r)
        character(len=*), intent(in) :: s
        character(len=:), allocatable :: r
        integer :: k
        character :: c
        r = s
        do k = 1, len(r)
            c = r(k:k)
            if (.not. ((c >= 'a' .and. c <= 'z') .or. (c >= 'A' .and. c <= 'Z') .or. &
                       (c >= '0' .and. c <= '9') .or. c == '_')) r(k:k) = '_'
        end do
    end function identifier_keep_case

    integer function find_msg(fqn)
        character(len=*), intent(in) :: fqn
        do find_msg = 1, n_msgs
            if (msgs(find_msg)%fqn == fqn) return
        end do
        find_msg = 0
    end function find_msg

    integer function find_enum(fqn)
        character(len=*), intent(in) :: fqn
        do find_enum = 1, n_enums
            if (enums(find_enum)%fqn == fqn) return
        end do
        find_enum = 0
    end function find_enum

    ! =======================================================================
    !  Per-file generation
    ! =======================================================================

    function generate_file(i) result(src)
        integer, intent(in) :: i
        character(len=:), allocatable :: src
        type(text_t) :: t, body
        integer :: k, j, n_local
        integer, allocatable :: local(:), order(:)

        src = ''
        allocate(imp_fqn(0), imp_alias(0), imp_name(0), imp_module(0), grow_type(0), grow_proc(0))
        call cleanup_on_entry()

        ! messages defined in this file, in collection order
        n_local = count(msgs(1:n_msgs)%file == i)
        local = pack([(k, k = 1, n_msgs)], msgs(1:n_msgs)%file == i)
        allocate(infos(n_local))
        do k = 1, n_local
            call layout(i, local(k), infos(k))
            if (len(err) > 0) return
        end do

        ! fast parse of flat messages nested (not as groups) in a message of this file
        do k = 1, n_local
            if (.not. is_flat(infos(k))) cycle
            if (.not. nested_here(infos(k)%m)) cycle
            infos(k)%p_flat = files(i)%ns%claim(msgs(infos(k)%m)%fname // '_parse_flat')
        end do

        ! helpers: oneof clearers, growers, map put
        do k = 1, n_local
            do j = 1, size(infos(k)%oneofs)
                if (infos(k)%oneofs(j)%real) infos(k)%oneofs(j)%clear_proc = &
                    files(i)%ns%claim(msgs(infos(k)%m)%fname // '_clear_' // infos(k)%oneofs(j)%name)
            end do
            do j = 1, size(infos(k)%fields)
                associate (f => infos(k)%fields(j))
                    if (f%presence == P_REPEATED .and. is_msg(f%type)) call need_grow(i, f%tname)
                    if (f%presence == P_MAP) then
                        call need_grow(i, f%tname)
                        f%put_proc = files(i)%ns%claim(msgs(infos(k)%m)%fname // '_' // f%comp // '_dedupe')
                    end if
                end associate
            end do
        end do

        call t%add('!> Generated by protoc-gen-fortran ' // GEN_VERSION // ' from ' // files(i)%proto_name // '. DO NOT EDIT.')
        call t%add('module ' // files(i)%module)
        call t%add('    use pb_runtime')
        call emit_imports(t)
        call t%add('    implicit none')
        call t%add('    private')

        ! enum constants
        do k = 1, n_enums
            if (enums(k)%file /= i) cycle
            call t%add('')
            call t%add('    ! enum ' // enums(k)%fqn(2:))
            do j = 1, size(enums(k)%numbers)
                call t%add('    integer(int32), parameter, public :: ' // enums(k)%consts(j)%s // ' = ' // &
                    int32_lit(enums(k)%numbers(j)))
            end do
        end do

        ! oneof case constants
        do k = 1, n_local
            do j = 1, size(infos(k)%oneofs)
                if (.not. infos(k)%oneofs(j)%real) cycle
                call emit_oneof_constants(t, infos(k), j)
            end do
        end do

        ! types, dependencies first
        order = type_order(i, local)
        do k = 1, size(order)
            call t%add('')
            call emit_type(t, infos(order(k)))
        end do

        call t%add('')
        call t%add('contains')
        do k = 1, n_local
            call body%add('')
            call emit_procedures(body, infos(k))
        end do
        call t%add_text(body)
        do k = 1, size(grow_type)
            call t%add('')
            call emit_grow(t, grow_type(k)%s, grow_proc(k)%s)
        end do
        call t%add('')
        call t%add('end module ' // files(i)%module)
        src = t%str()
        deallocate(infos, imp_fqn, imp_alias, imp_name, imp_module, grow_type, grow_proc)
    end function generate_file

    !> True if a message of this file has a field of message type `m`.
    logical function nested_here(m)
        integer, intent(in) :: m
        integer :: k, j
        nested_here = .false.
        do k = 1, size(infos)
            do j = 1, size(infos(k)%fields)
                if (infos(k)%fields(j)%msg == m .and. infos(k)%fields(j)%type == T_MESSAGE) nested_here = .true.
            end do
        end do
    end function nested_here

    subroutine cleanup_on_entry()
        if (allocated(infos)) deallocate(infos)
    end subroutine cleanup_on_entry

    !> Local name for the message type `m` inside file `i`: its own name if
    !> defined here, otherwise an imported (possibly renamed) name.
    function type_ref(i, m) result(alias)
        integer, intent(in) :: i, m
        character(len=:), allocatable :: alias
        integer :: k
        if (msgs(m)%file == i) then
            alias = msgs(m)%fname
            return
        end if
        do k = 1, size(imp_fqn)
            if (imp_fqn(k)%s == msgs(m)%fqn) then
                alias = imp_alias(k)%s
                return
            end if
        end do
        call files(i)%ns%reserve(files(msgs(m)%file)%module)
        alias = files(i)%ns%claim(msgs(m)%fname)
        imp_fqn = [imp_fqn, pb_string(msgs(m)%fqn)]
        imp_alias = [imp_alias, pb_string(alias)]
        imp_name = [imp_name, pb_string(msgs(m)%fname)]
        imp_module = [imp_module, pb_string(files(msgs(m)%file)%module)]
    end function type_ref

    subroutine emit_imports(t)
        type(text_t), intent(inout) :: t
        logical, allocatable :: done(:)
        character(len=:), allocatable :: line
        integer :: k, j
        allocate(done(size(imp_module)))
        done = .false.
        do k = 1, size(imp_module)
            if (done(k)) cycle
            line = '    use ' // imp_module(k)%s // ', only: '
            do j = k, size(imp_module)
                if (done(j) .or. imp_module(j)%s /= imp_module(k)%s) cycle
                if (j /= k) line = line // ', '
                if (imp_alias(j)%s == imp_name(j)%s) then
                    line = line // imp_name(j)%s
                else
                    line = line // imp_alias(j)%s // ' => ' // imp_name(j)%s
                end if
                done(j) = .true.
            end do
            call t%add(line)
        end do
    end subroutine emit_imports

    subroutine need_grow(i, tname)
        integer, intent(in) :: i
        character(len=*), intent(in) :: tname
        integer :: k
        do k = 1, size(grow_type)
            if (grow_type(k)%s == tname) return
        end do
        grow_type = [grow_type, pb_string(tname)]
        grow_proc = [grow_proc, pb_string(files(i)%ns%claim(tname // '_grow'))]
    end subroutine need_grow

    function grow_of(tname) result(p)
        character(len=*), intent(in) :: tname
        character(len=:), allocatable :: p
        integer :: k
        p = ''
        do k = 1, size(grow_type)
            if (grow_type(k)%s == tname) p = grow_proc(k)%s
        end do
    end function grow_of

    !> Local messages ordered so that a type is defined before types that use it
    !> as a component (gfortran < 16 cannot compile mutually recursive types
    !> otherwise). Cycles keep their declaration order.
    function type_order(i, local) result(order)
        integer, intent(in) :: i, local(:)
        integer, allocatable :: order(:)
        logical, allocatable :: placed(:)
        integer :: n, k, j, dep, progress
        logical :: ready

        n = size(local)
        allocate(order(0), placed(n))
        placed = .false.
        do
            progress = 0
            do k = 1, n
                if (placed(k)) cycle
                ready = .true.
                do j = 1, size(infos(k)%fields)
                    if (infos(k)%fields(j)%msg == 0) cycle
                    if (msgs(infos(k)%fields(j)%msg)%file /= i) cycle
                    dep = findloc(local, infos(k)%fields(j)%msg, dim=1)
                    if (dep /= k .and. dep > 0) then
                        if (.not. placed(dep)) ready = .false.
                    end if
                end do
                if (ready) then
                    order = [order, k]
                    placed(k) = .true.
                    progress = progress + 1
                end if
            end do
            if (all(placed)) exit
            if (progress == 0) then
                ! a cycle: place the first unplaced type and carry on
                k = findloc(placed, .false., dim=1)
                order = [order, k]
                placed(k) = .true.
            end if
        end do
    end function type_order

    ! =======================================================================
    !  Layout: component names and presence for each field
    ! =======================================================================

    subroutine layout(i, m, info)
        integer, intent(in) :: i, m
        type(minfo_t), intent(inout) :: info
        type(name_set) :: cs
        type(field_t) :: f
        integer :: j, nf, no, k
        logical :: p3, real_oneof
        integer(int32), allocatable :: nums(:)

        info%m = m
        p3 = files(i)%proto3
        associate (d => msgs(m)%d)
            nf = size_of_fields(d%field)
            no = size_of_oneofs(d%oneof_decl)
            allocate(info%fields(nf), info%oneofs(no))

            ! names the type-bound procedures and the base type already use
            call cs%reserve('serialize_to'); call cs%reserve('parse_from')
            call cs%reserve('byte_size');    call cs%reserve('clear')
            call cs%reserve('serialize');    call cs%reserve('parse')
            call cs%reserve('unknown_fields'); call cs%reserve('is_initialized')

            do j = 1, nf
                associate (fd => d%field(j))
                    f = field_t()
                    f%proto_name = pb_str(fd%name)
                    f%num = fd%number
                    f%type = fd%type
                    f%required = fd%label == L_REQUIRED
                    f%comp = cs%claim(lower(letter_first(f%proto_name)))
                    real_oneof = fd%has_oneof_index .and. .not. fd%proto3_optional

                    if (is_msg(f%type)) then
                        f%msg = find_msg(pb_str(fd%type_name))
                        if (f%msg == 0) then
                            err = 'unknown message type ' // pb_str(fd%type_name)
                            return
                        end if
                        f%tname = type_ref(i, f%msg)
                    else if (f%type == T_ENUM) then
                        f%enum = find_enum(pb_str(fd%type_name))
                        if (f%enum == 0) then
                            err = 'unknown enum type ' // pb_str(fd%type_name)
                            return
                        end if
                        ! A map entry keeps any value; the map field checks it (see emit_parse).
                        f%closed_enum = enums(f%enum)%closed .and. .not. msgs(m)%map_entry
                    end if

                    ! gfortran 16 copies a scalar allocatable component of a recursive
                    ! type shallowly (its contents end up shared, then freed twice);
                    ! polymorphic components are copied correctly.
                    if (f%msg > 0 .and. fd%label /= L_REPEATED) f%poly = reaches(f%msg, m)

                    if (fd%label == L_REPEATED) then
                        f%presence = P_REPEATED
                        if (f%msg > 0) then
                            if (msgs(f%msg)%map_entry) f%presence = P_MAP
                        end if
                    else if (msgs(m)%map_entry) then
                        f%presence = P_ALWAYS
                    else if (real_oneof) then
                        f%presence = P_ONEOF
                        f%oneof = fd%oneof_index + 1
                    else if (is_msg(f%type)) then
                        f%presence = P_MESSAGE
                    else if (p3 .and. .not. fd%proto3_optional) then
                        f%presence = P_IMPLICIT
                    else
                        f%presence = P_HAS
                    end if

                    if (f%presence == P_REPEATED .and. packable(f%type)) then
                        f%packed = p3
                        if (allocated(fd%options)) then
                            if (fd%options%has_packed) f%packed = fd%options%packed
                        end if
                    end if
                    f%check_utf8 = p3 .and. f%type == T_STRING
                    f%default_expr = default_value(f, fd, p3)
                    if (len(err) > 0) return
                    info%fields(j) = f
                end associate
            end do

            ! presence flags and oneof case components, after all field names
            do j = 1, nf
                if (info%fields(j)%presence == P_HAS) &
                    info%fields(j)%has_comp = cs%claim('has_' // info%fields(j)%comp)
            end do
            do k = 1, no
                info%oneofs(k)%name = lower(letter_first(pb_str(d%oneof_decl(k)%name)))
                info%oneofs(k)%real = any(info%fields%oneof == k)
                if (info%oneofs(k)%real) then
                    info%oneofs(k)%case_comp = cs%claim(info%oneofs(k)%name // '_case')
                    info%oneofs(k)%const_prefix = upper(msgs(m)%fname // '_' // info%oneofs(k)%name)
                end if
            end do

            ! serialization order: by field number
            nums = info%fields%num
            allocate(info%by_number(nf))
            do j = 1, nf
                k = minloc(nums, dim=1)
                info%by_number(j) = k
                nums(k) = huge(nums)
            end do
        end associate

        info%p_ser   = files(i)%ns%claim(msgs(m)%fname // '_serialize_to')
        info%p_parse = files(i)%ns%claim(msgs(m)%fname // '_parse_from')
        info%p_size  = files(i)%ns%claim(msgs(m)%fname // '_byte_size')
        info%p_clear = files(i)%ns%claim(msgs(m)%fname // '_clear')
        if (msgs(m)%needs_init) info%p_init = files(i)%ns%claim(msgs(m)%fname // '_is_initialized')
        info%p_flat = ''   ! set in generate_file
    end subroutine layout

    !> True for a message whose fields are all singular scalars outside a oneof
    !> (no strings, bytes, messages or closed enums) with field numbers 1 to 15,
    !> so that every field has a one-byte tag. Such a message gets a fast parse
    !> (see emit_parse_flat).
    logical function is_flat(info)
        type(minfo_t), intent(in) :: info
        integer :: j
        is_flat = size(info%fields) > 0
        do j = 1, size(info%fields)
            associate (f => info%fields(j))
                if (f%presence /= P_IMPLICIT .and. f%presence /= P_HAS .and. f%presence /= P_ALWAYS) is_flat = .false.
                if (.not. packable(f%type) .or. f%closed_enum .or. f%num > 15) is_flat = .false.
            end associate
        end do
    end function is_flat

    logical function is_msg(t)
        integer, intent(in) :: t
        is_msg = t == T_MESSAGE .or. t == T_GROUP
    end function is_msg

    !> Index in `infos` of message `msg` if it is generated in this module, else 0.
    integer function local_info(msg) result(k)
        integer, intent(in) :: msg
        do k = 1, size(infos)
            if (infos(k)%m == msg) return
        end do
        k = 0
    end function local_info

    !> Call of procedure `which` ('ser', 'parse' or 'size') of message `msg` on
    !> `x` with arguments `args`: the specific procedure when the type is
    !> generated in this module (a direct call), else the type-bound one.
    function msg_call(msg, which, x, args) result(s)
        integer, intent(in) :: msg
        character(len=*), intent(in) :: which, x, args
        character(len=:), allocatable :: s
        integer :: k
        k = local_info(msg)
        if (k > 0) then
            select case (which)
            case ('ser');   s = infos(k)%p_ser
            case ('parse'); s = infos(k)%p_parse
            case default;   s = infos(k)%p_size
            end select
            s = s // '(' // x // merge(', ', '  ', len(args) > 0) // args
            s = trim(s) // ')'
        else
            select case (which)
            case ('ser');   s = x // '%serialize_to(' // args // ')'
            case ('parse'); s = x // '%parse_from(' // args // ')'
            case default;   s = x // '%byte_size()'
            end select
        end if
    end function msg_call

    !> Key literal (field*8 + wire type) of field `num`.
    function key_lit(num, wt) result(s)
        integer(int32), intent(in) :: num
        integer, intent(in) :: wt
        character(len=:), allocatable :: s
        s = itoa(int(num, int64) * 8 + wt) // '_int64'
    end function key_lit

    !> Statements writing message or group field `f` with value `x`.
    subroutine add_msg_write(b, ind, f, x)
        type(text_t), intent(inout) :: b
        character(len=*), intent(in) :: ind, x
        type(field_t), intent(in) :: f
        if (f%type == T_GROUP) then
            call b%add(ind // 'call pb_write_group(out, ' // itoa(f%num) // '_int32, ' // x // ')')
        else
            used_at = .true.
            call b%add(ind // 'call pb_begin_message(out, ' // key_lit(f%num, PB_WT_LEN) // ', pbl_at)')
            call b%add(ind // 'call ' // msg_call(f%msg, 'ser', x, 'out'))
            call b%add(ind // 'call pb_end_message(out, pbl_at)')
        end if
    end subroutine add_msg_write

    !> Size of message or group field `f` with value `x`, tags included.
    function msg_size(f, x) result(s)
        type(field_t), intent(in) :: f
        character(len=*), intent(in) :: x
        character(len=:), allocatable :: s
        if (f%type == T_GROUP) then
            s = 'pb_group_field_size(' // itoa(f%num) // '_int32, ' // x // ')'
        else
            s = itoa(tag_size(f%num)) // ' + pb_bytes_size(' // msg_call(f%msg, 'size', x, '') // ')'
        end if
    end function msg_size

    !> Statements reading message or group field `f` into `x` from token `pbl_v`
    !> (see emit_parse).
    !>
    !> `in%reuse` tells the nested parse_from whether to replace `x` (keeping
    !> its storage) or merge into it, by `mode`:
    !> - MODE_REPLACE: `x` is a reused or new element of a repeated field;
    !> - MODE_FIRST: a singular field: replace on its first occurrence in this
    !>   message if this message is being replaced, merge after that (as
    !>   protobuf merges repeated occurrences); `seen` records the first one;
    !> - MODE_MERGE: always merge (oneof members, which start out new).
    subroutine add_msg_read(b, ind, f, x, mode, seen)
        type(text_t), intent(inout) :: b
        character(len=*), intent(in) :: ind, x
        type(field_t), intent(in) :: f
        integer, intent(in) :: mode
        character(len=*), intent(in), optional :: seen
        integer :: k
        select case (mode)
        case (MODE_REPLACE)
            call b%add(ind // 'in%reuse = .true.')
        case (MODE_FIRST)
            call b%add(ind // 'in%reuse = pbl_reuse .and. .not. ' // seen)
            call b%add(ind // seen // ' = .true.')
        case default
            call b%add(ind // 'in%reuse = .false.')
        end select
        k = local_info(f%msg)
        if (f%type == T_GROUP) then
            call b%add(ind // 'call pb_read_group(in, ' // itoa(f%num) // '_int32, ' // x // ', stat)')
        else if (k > 0 .and. len(infos(max(k, 1))%p_flat) > 0) then
            ! flat message: try the fast parse of its body; on anything
            ! unusual, parse it again the general way
            used_sub = .true.
            used_flat = .true.
            ! (token value: body position * 2**32 + length; see pb_scan)
            call b%add(ind // 'pbl_ok = .false.')
            call b%add(ind // 'pbl_p = int(ishft(pbl_v, -32))')
            call b%add(ind // 'pbl_q = pbl_p + int(iand(pbl_v, 4294967295_int64))')
            call b%add(ind // 'if (in%depth < in%recursion_limit) call ' // infos(k)%p_flat // '(' // x // &
                ', in%data, pbl_p, pbl_q - 1, in%reuse, pbl_ok)')
            call b%add(ind // 'if (pbl_ok) then')
            call b%add(ind // '    in%pos = pbl_q')
            call b%add(ind // 'else')
            call b%add(ind // '    call pb_enter_token(in, pbl_v, pbl_sub, stat)')
            call b%add(ind // '    if (stat == PB_OK) then')
            call b%add(ind // '        call ' // msg_call(f%msg, 'parse', x, 'in, stat'))
            call b%add(ind // '        call pb_leave_message(in, pbl_sub, stat)')
            call b%add(ind // '    end if')
            call b%add(ind // 'end if')
        else
            used_sub = .true.
            call b%add(ind // 'call pb_enter_token(in, pbl_v, pbl_sub, stat)')
            call b%add(ind // 'if (stat == PB_OK) then')
            call b%add(ind // '    call ' // msg_call(f%msg, 'parse', x, 'in, stat'))
            call b%add(ind // '    call pb_leave_message(in, pbl_sub, stat)')
            call b%add(ind // 'end if')
        end if
        call b%add(ind // 'in%reuse = pbl_reuse')
    end subroutine add_msg_read

    !> Singular string, bytes or message field outside a oneof: when its message
    !> is parsed in place (`in%reuse`), it is cleared at the end unless it was read.
    logical function tracked(f)
        type(field_t), intent(in) :: f
        tracked = f%oneof == 0 .and. (f%presence == P_IMPLICIT .or. f%presence == P_HAS .or. &
            f%presence == P_ALWAYS .or. f%presence == P_MESSAGE) .and. &
            (is_msg(f%type) .or. f%type == T_STRING .or. f%type == T_BYTES)
    end function tracked

    logical function packable(t)
        integer, intent(in) :: t
        packable = t /= T_STRING .and. t /= T_BYTES .and. t /= T_MESSAGE .and. t /= T_GROUP
    end function packable

    ! =======================================================================
    !  Per-type code fragments
    ! =======================================================================

    !> Fortran type of a single value.
    function decl_of(f) result(s)
        type(field_t), intent(in) :: f
        character(len=:), allocatable :: s
        select case (f%type)
        case (T_DOUBLE);  s = 'real(real64)'
        case (T_FLOAT);   s = 'real(real32)'
        case (T_INT32, T_SINT32, T_SFIXED32, T_ENUM); s = 'integer(int32)'
        case (T_BOOL);    s = 'logical'
        case (T_STRING);  s = 'character(len=:)'
        case (T_BYTES);   s = 'integer(int8)'
        case (T_MESSAGE, T_GROUP); s = 'type(' // f%tname // ')'
        case default;     s = 'integer(int64)'   ! int64, uint64, uint32, fixed32/64, sint64, sfixed64
        end select
    end function decl_of

    integer function wire_type(t)
        integer, intent(in) :: t
        select case (t)
        case (T_DOUBLE, T_FIXED64, T_SFIXED64); wire_type = PB_WT_I64
        case (T_FLOAT, T_FIXED32, T_SFIXED32);  wire_type = PB_WT_I32
        case (T_STRING, T_BYTES, T_MESSAGE);    wire_type = PB_WT_LEN
        case (T_GROUP);                         wire_type = PB_WT_SGROUP
        case default;                           wire_type = PB_WT_VARINT
        end select
    end function wire_type

    function wt_name(t) result(s)
        integer, intent(in) :: t
        character(len=:), allocatable :: s
        select case (wire_type(t))
        case (PB_WT_I64); s = 'PB_WT_I64'
        case (PB_WT_I32); s = 'PB_WT_I32'
        case (PB_WT_LEN); s = 'PB_WT_LEN'
        case (PB_WT_SGROUP); s = 'PB_WT_SGROUP'
        case default;     s = 'PB_WT_VARINT'
        end select
    end function wt_name

    !> Size function for varint types ('' for fixed-size types).
    function size_fn(t) result(s)
        integer, intent(in) :: t
        character(len=:), allocatable :: s
        select case (t)
        case (T_INT32, T_ENUM);   s = 'pb_int32_size'
        case (T_INT64, T_UINT64); s = 'pb_varint_size'
        case (T_UINT32);          s = 'pb_uint32_size'
        case (T_SINT32);          s = 'pb_sint32_size'
        case (T_SINT64);          s = 'pb_sint64_size'
        case default;             s = ''
        end select
    end function size_fn

    !> Fixed encoded size of a value (0 if variable).
    integer function fixed_size(t)
        integer, intent(in) :: t
        select case (t)
        case (T_DOUBLE, T_FIXED64, T_SFIXED64); fixed_size = 8
        case (T_FLOAT, T_FIXED32, T_SFIXED32);  fixed_size = 4
        case (T_BOOL);                          fixed_size = 1
        case default;                           fixed_size = 0
        end select
    end function fixed_size

    !> Encoded size of value `x` (without tag).
    function size_expr(t, x) result(s)
        integer, intent(in) :: t
        character(len=*), intent(in) :: x
        character(len=:), allocatable :: s
        if (fixed_size(t) > 0) then
            s = itoa(fixed_size(t))
        else if (t == T_STRING) then
            s = 'pb_bytes_size(pb_len(' // x // '))'
        else if (t == T_BYTES) then
            s = 'pb_bytes_size(pb_size(' // x // '))'
        else
            s = size_fn(t) // '(' // x // ')'
        end if
    end function size_expr

    !> Runtime name of type `t` in pb_write_<name>_field / pb_write_packed_<name>.
    function wire_name(t) result(s)
        integer, intent(in) :: t
        character(len=:), allocatable :: s
        select case (t)
        case (T_DOUBLE);   s = 'double'
        case (T_FLOAT);    s = 'float'
        case (T_INT64);    s = 'int64'
        case (T_UINT64);   s = 'uint64'
        case (T_INT32, T_ENUM); s = 'int32'
        case (T_FIXED64, T_SFIXED64); s = 'fixed64'
        case (T_FIXED32);  s = 'fixed32'
        case (T_SFIXED32); s = 'sfixed32'
        case (T_BOOL);     s = 'bool'
        case (T_STRING);   s = 'string'
        case (T_BYTES);    s = 'bytes'
        case (T_UINT32);   s = 'uint32'
        case (T_SINT32);   s = 'sint32'
        case (T_SINT64);   s = 'sint64'
        case default;      s = '?'
        end select
    end function wire_name

    !> Statement writing scalar, string or bytes field `f` (tag and value) with value `x`.
    function field_write(f, x) result(s)
        type(field_t), intent(in) :: f
        character(len=*), intent(in) :: x
        character(len=:), allocatable :: s
        s = 'call pb_write_' // wire_name(f%type) // '_field(out, ' // key_lit(f%num, wire_type(f%type)) // &
            ', ' // x // ')'
    end function field_write

    !> Statements reading one value into `x`.
    subroutine read_stmts(b, ind, f, x)
        type(text_t), intent(inout) :: b
        character(len=*), intent(in) :: ind, x
        type(field_t), intent(in) :: f
        select case (f%type)
        case (T_DOUBLE);   call b%add(ind // 'call pb_read_double(in, ' // x // ', stat)')
        case (T_FLOAT);    call b%add(ind // 'call pb_read_float(in, ' // x // ', stat)')
        case (T_INT64);    call b%add(ind // 'call pb_read_int64(in, ' // x // ', stat)')
        case (T_UINT64);   call b%add(ind // 'call pb_read_uint64(in, ' // x // ', stat)')
        case (T_INT32, T_ENUM); call b%add(ind // 'call pb_read_int32(in, ' // x // ', stat)')
        case (T_FIXED64, T_SFIXED64); call b%add(ind // 'call pb_read_fixed64(in, ' // x // ', stat)')
        case (T_FIXED32)
            used_t32 = .true.
            call b%add(ind // 'call pb_read_fixed32(in, pbl_t32, stat)')
            call b%add(ind // x // ' = pb_u32(pbl_t32)')
        case (T_SFIXED32); call b%add(ind // 'call pb_read_fixed32(in, ' // x // ', stat)')
        case (T_BOOL);     call b%add(ind // 'call pb_read_bool(in, ' // x // ', stat)')
        case (T_STRING)
            if (f%check_utf8) then
                call b%add(ind // 'call pb_read_string(in, ' // x // ', stat, check_utf8=.true.)')
            else
                call b%add(ind // 'call pb_read_string(in, ' // x // ', stat)')
            end if
        case (T_BYTES);    call b%add(ind // 'call pb_read_bytes(in, ' // x // ', stat)')
        case (T_UINT32);   call b%add(ind // 'call pb_read_uint32(in, ' // x // ', stat)')
        case (T_SINT32);   call b%add(ind // 'call pb_read_sint32(in, ' // x // ', stat)')
        case (T_SINT64);   call b%add(ind // 'call pb_read_sint64(in, ' // x // ', stat)')
        end select
    end subroutine read_stmts

    !> Value of scalar type `t` from the raw token value `pbl_v` (see pb_scan:
    !> a varint, or zero-extended fixed-size bits). Empty for strings and bytes.
    function tok_value(t) result(s)
        integer, intent(in) :: t
        character(len=:), allocatable :: s
        character(len=*), parameter :: low32 = 'int(shifta(ishft(pbl_v, 32), 32), int32)'
        select case (t)
        case (T_DOUBLE);  s = 'transfer(pbl_v, 0._real64)'
        case (T_FLOAT);   s = 'transfer(' // low32 // ', 0._real32)'
        case (T_INT32, T_ENUM, T_SFIXED32); s = low32
        case (T_UINT32);  s = 'iand(pbl_v, 4294967295_int64)'
        case (T_SINT32);  s = 'int(ieor(ishft(iand(pbl_v, 4294967295_int64), -1), -iand(pbl_v, 1_int64)), int32)'
        case (T_SINT64);  s = 'ieor(ishft(pbl_v, -1), -iand(pbl_v, 1_int64))'
        case (T_BOOL);    s = 'pbl_v /= 0'
        case (T_STRING, T_BYTES); s = ''
        case default;     s = 'pbl_v'   ! int64, uint64, fixed64, sfixed64, fixed32
        end select
    end function tok_value

    !> Statements setting `x` to the value of scalar, string or bytes field `f`
    !> from the current token.
    subroutine tok_stmts(b, ind, f, x)
        type(text_t), intent(inout) :: b
        character(len=*), intent(in) :: ind, x
        type(field_t), intent(in) :: f
        if (f%type == T_STRING .or. f%type == T_BYTES) then
            call read_stmts(b, ind, f, x)       ! in%pos is at its length
        else
            call b%add(ind // x // ' = ' // tok_value(f%type))
        end if
    end subroutine tok_stmts

    !> Name of the local temporary used to read one value of a repeated field.
    function temp_of(t) result(s)
        integer, intent(in) :: t
        character(len=:), allocatable :: s
        select case (t)
        case (T_DOUBLE);  s = 'pbl_r64'; used_r64 = .true.
        case (T_FLOAT);   s = 'pbl_r32'; used_r32 = .true.
        case (T_INT32, T_SINT32, T_SFIXED32, T_ENUM); s = 'pbl_i32'; used_i32 = .true.
        case (T_BOOL);    s = 'pbl_l';   used_l = .true.
        case (T_STRING);  s = 'pbl_s';   used_s = .true.
        case (T_BYTES);   s = 'pbl_b';   used_b = .true.
        case default;     s = 'pbl_i64'; used_i64 = .true.
        end select
    end function temp_of

    !> Fortran expression that is true when proto3 value `x` differs from its default.
    function nondefault(t, x) result(s)
        integer, intent(in) :: t
        character(len=*), intent(in) :: x
        character(len=:), allocatable :: s
        select case (t)
        case (T_DOUBLE); s = 'transfer(' // x // ', 0_int64) /= 0'
        case (T_FLOAT);  s = 'transfer(' // x // ', 0_int32) /= 0'
        case (T_BOOL);   s = x
        case (T_STRING); s = 'pb_len(' // x // ') > 0'
        case (T_BYTES);  s = 'pb_size(' // x // ') > 0'
        case default;    s = x // ' /= 0'
        end select
    end function nondefault

    function tag_stmt(f) result(s)
        type(field_t), intent(in) :: f
        character(len=:), allocatable :: s
        s = 'call pb_write_tag(out, ' // itoa(f%num) // '_int32, ' // wt_name(f%type) // ')'
    end function tag_stmt

    integer function tag_size(num)
        integer(int32), intent(in) :: num
        tag_size = pb_tag_size(num)
    end function tag_size

    function int32_lit(v) result(s)
        integer(int32), intent(in) :: v
        character(len=:), allocatable :: s
        if (v == -huge(v) - 1) then
            s = '(-huge(0_int32) - 1)'
        else
            s = itoa(v)
        end if
    end function int32_lit

    !> Validity test for a closed enum value held in `x`.
    function enum_check(f, x) result(s)
        type(field_t), intent(in) :: f
        character(len=*), intent(in) :: x
        character(len=:), allocatable :: s
        integer :: k
        associate (nums => enums(f%enum)%numbers)
            if (size(nums) == 0) then
                s = '.false.'
                return
            end if
            s = 'any(' // x // ' == ['
            do k = 1, size(nums)
                if (k > 1) s = s // ', '
                s = s // int32_lit(nums(k)) // '_int32'
                if (nums(k) == -huge(nums(k)) - 1) s = s(1:len(s) - 6)
            end do
            s = s // '])'
        end associate
    end function enum_check

    ! =======================================================================
    !  Default values
    ! =======================================================================

    function default_value(f, fd, p3) result(s)
        type(field_t), intent(in) :: f
        type(field_descriptor_proto), intent(in) :: fd
        logical, intent(in) :: p3
        character(len=:), allocatable :: s, v
        integer :: k

        if (fd%has_default_value .and. .not. p3) then
            v = pb_str(fd%default_value)
            select case (f%type)
            case (T_BOOL)
                s = merge('.true. ', '.false.', v == 'true')
                s = trim(s)
            case (T_ENUM)
                s = ''
                do k = 1, size(enums(f%enum)%names)
                    if (enums(f%enum)%names(k)%s == v) s = int32_lit(enums(f%enum)%numbers(k))
                end do
                if (len(s) == 0) then
                    err = 'unknown enum default ' // v
                end if
            case (T_INT32, T_SINT32, T_SFIXED32)
                s = int_literal(v, 'int32')
            case (T_INT64, T_SINT64, T_SFIXED64, T_UINT32, T_FIXED32, T_UINT64, T_FIXED64)
                s = int_literal(v, 'int64')
            case (T_FLOAT)
                s = real_literal(v, 'real32')
            case (T_DOUBLE)
                s = real_literal(v, 'real64')
            case (T_STRING)
                s = string_literal(v)
            case (T_BYTES)
                s = bytes_literal(c_unescape(v))
            case default
                s = ''
            end select
            return
        end if

        select case (f%type)
        case (T_BOOL)
            s = '.false.'
        case (T_ENUM)
            s = '0'
            if (enums(f%enum)%closed .and. size(enums(f%enum)%numbers) > 0) &
                s = int32_lit(enums(f%enum)%numbers(1))
        case (T_STRING, T_BYTES, T_MESSAGE, T_GROUP)
            s = ''
        case default
            s = '0'
        end select
    end function default_value

    !> Integer literal of the given kind. Values outside the signed range
    !> (uint64 above 2**63-1) become their two's-complement bit pattern.
    function int_literal(v, kind_name) result(s)
        character(len=*), intent(in) :: v, kind_name
        character(len=:), allocatable :: s
        integer(int64) :: hi, lo, carry
        integer :: k
        character(len=8) :: hhex, lhex

        if (v == '-2147483648' .and. kind_name == 'int32') then
            s = '(-huge(0_int32) - 1)'
        else if (v == '-9223372036854775808') then
            s = '(-huge(0_int64) - 1)'
        else if (v(1:1) /= '-' .and. (len(v) > 19 .or. (len(v) == 19 .and. v > '9223372036854775807'))) then
            hi = 0
            lo = 0
            do k = 1, len(v)
                lo = lo * 10 + (iachar(v(k:k)) - iachar('0'))
                carry = ishft(lo, -32)
                lo = iand(lo, int(z'FFFFFFFF', int64))
                hi = iand(hi * 10 + carry, int(z'FFFFFFFF', int64))
            end do
            write(hhex, '(z8.8)') hi
            write(lhex, '(z8.8)') lo
            s = "ior(ishft(int(z'" // hhex // "', int64), 32), int(z'" // lhex // "', int64))"
        else
            s = v // '_' // kind_name
        end if
    end function int_literal

    function real_literal(v, kind_name) result(s)
        character(len=*), intent(in) :: v, kind_name
        character(len=:), allocatable :: s
        character(len=:), allocatable :: itype, inf_bits, nan_bits
        if (kind_name == 'real32') then
            itype = 'int32'; inf_bits = "z'7F800000'"; nan_bits = "z'7FC00000'"
        else
            itype = 'int64'; inf_bits = "z'7FF0000000000000'"; nan_bits = "z'7FF8000000000000'"
        end if
        select case (lower(v))
        case ('inf')
            s = 'transfer(int(' // inf_bits // ', ' // itype // '), 0.0_' // kind_name // ')'
        case ('-inf')
            s = 'transfer(ibset(int(' // inf_bits // ', ' // itype // '), ' // &
                merge('31', '63', kind_name == 'real32') // '), 0.0_' // kind_name // ')'
        case ('nan')
            s = 'transfer(int(' // nan_bits // ', ' // itype // '), 0.0_' // kind_name // ')'
        case default
            if (scan(v, '.eE') == 0) then
                s = v // '.0_' // kind_name
            else
                s = v // '_' // kind_name
            end if
        end select
    end function real_literal

    !> Fortran expression for a string default: quoted printable ASCII in
    !> short pieces joined with //, other bytes as char(n).
    function string_literal(v) result(s)
        character(len=*), intent(in) :: v
        character(len=:), allocatable :: s, piece
        integer :: k, c
        logical :: first
        s = ''
        piece = ''
        first = .true.
        do k = 1, len(v)
            c = iachar(v(k:k))
            if (c >= 32 .and. c <= 126) then
                piece = piece // v(k:k)
                if (v(k:k) == "'") piece = piece // "'"
                if (len(piece) >= 40) call end_piece()
            else
                call end_piece()
                call append('char(' // itoa(c) // ')')
            end if
        end do
        call end_piece()
        if (first) s = "''"
    contains
        subroutine end_piece()
            if (len(piece) == 0) return
            call append("'" // piece // "'")
            piece = ''
        end subroutine end_piece
        subroutine append(p)
            character(len=*), intent(in) :: p
            if (first) then
                s = p
            else
                s = s // ' // ' // p
            end if
            first = .false.
        end subroutine append
    end function string_literal

    !> int8 array constructor for a bytes default.
    function bytes_literal(v) result(s)
        character(len=*), intent(in) :: v
        character(len=:), allocatable :: s
        integer :: k, c
        s = '[integer(int8) ::'
        do k = 1, len(v)
            c = iachar(v(k:k))
            if (c > 127) c = c - 256
            if (k > 1) s = s // ','
            s = s // ' ' // itoa(c)
        end do
        s = s // ']'
    end function bytes_literal

    !> Undo the C escaping protoc applies to bytes defaults
    !> (\n, \', \NNN octal, \xHH, ...).
    function c_unescape(v) result(r)
        character(len=*), intent(in) :: v
        character(len=:), allocatable :: r
        integer :: k, n, d, c
        r = ''
        k = 1
        do while (k <= len(v))
            if (v(k:k) /= '\' .or. k == len(v)) then
                r = r // v(k:k)
                k = k + 1
                cycle
            end if
            k = k + 1
            select case (v(k:k))
            case ('n'); r = r // achar(10)
            case ('r'); r = r // achar(13)
            case ('t'); r = r // achar(9)
            case ('a'); r = r // achar(7)
            case ('b'); r = r // achar(8)
            case ('f'); r = r // achar(12)
            case ('v'); r = r // achar(11)
            case ('0':'7')
                c = 0
                n = 0
                do while (k <= len(v) .and. n < 3)
                    d = index('01234567', v(k:k)) - 1
                    if (d < 0) exit
                    c = 8*c + d
                    k = k + 1
                    n = n + 1
                end do
                r = r // achar(iand(c, 255))
                cycle
            case ('x', 'X')
                c = 0
                k = k + 1
                n = 0
                do while (k <= len(v) .and. n < 2)
                    d = index('0123456789abcdef', lower(v(k:k))) - 1
                    if (d < 0) exit
                    c = 16*c + d
                    k = k + 1
                    n = n + 1
                end do
                r = r // achar(c)
                cycle
            case default            ! \\, \', \", \?
                r = r // v(k:k)
            end select
            k = k + 1
        end do
    end function c_unescape

    ! =======================================================================
    !  Emission: constants and types
    ! =======================================================================

    subroutine emit_oneof_constants(t, info, k)
        type(text_t), intent(inout) :: t
        type(minfo_t), intent(in) :: info
        integer, intent(in) :: k
        integer :: j
        integer :: i
        i = msgs(info%m)%file
        call t%add('')
        call t%add('    ! oneof ' // msgs(info%m)%fqn(2:) // '.' // info%oneofs(k)%name)
        call t%add('    integer, parameter, public :: ' // &
            files(i)%ns%claim(info%oneofs(k)%const_prefix // '_NOT_SET') // ' = 0')
        do j = 1, size(info%fields)
            if (info%fields(j)%oneof /= k) cycle
            call t%add('    integer, parameter, public :: ' // &
                files(i)%ns%claim(info%oneofs(k)%const_prefix // '_' // upper(info%fields(j)%comp)) // &
                ' = ' // itoa(info%fields(j)%num))
        end do
    end subroutine emit_oneof_constants

    subroutine emit_type(t, info)
        type(text_t), intent(inout) :: t
        type(minfo_t), intent(in) :: info
        integer :: j
        logical, allocatable :: case_done(:)
        character(len=:), allocatable :: fname

        fname = msgs(info%m)%fname
        allocate(case_done(size(info%oneofs)))
        case_done = .false.
        call t%add('    !> ' // msgs(info%m)%fqn(2:))
        call t%add('    type, extends(pb_message), public :: ' // fname)
        do j = 1, size(info%fields)
            associate (f => info%fields(j))
                if (f%oneof > 0) then
                    if (.not. case_done(f%oneof)) then
                        call t%add('        integer :: ' // info%oneofs(f%oneof)%case_comp // ' = 0')
                        case_done(f%oneof) = .true.
                    end if
                end if
                call t%add('        ' // component_decl(f))
                if (f%presence == P_HAS) call t%add('        logical :: ' // f%has_comp // ' = .false.')
            end associate
        end do
        call t%add('    contains')
        call t%add('        procedure :: serialize_to => ' // info%p_ser)
        call t%add('        procedure :: parse_from   => ' // info%p_parse)
        call t%add('        procedure :: byte_size    => ' // info%p_size)
        call t%add('        procedure :: clear        => ' // info%p_clear)
        if (msgs(info%m)%needs_init) call t%add('        procedure :: is_initialized => ' // info%p_init)
        call t%add('    end type ' // fname)
    end subroutine emit_type

    function component_decl(f) result(s)
        type(field_t), intent(in) :: f
        character(len=:), allocatable :: s
        character(len=:), allocatable :: note
        note = '  !! ' // f%proto_name // ' = ' // itoa(f%num)
        if (f%presence == P_REPEATED .or. f%presence == P_MAP) then
            select case (f%type)
            case (T_STRING); s = 'type(pb_string), allocatable :: ' // f%comp // '(:)'
            case (T_BYTES);  s = 'type(pb_bytes), allocatable :: ' // f%comp // '(:)'
            case default;    s = decl_of(f) // ', allocatable :: ' // f%comp // '(:)'
            end select
        else if (f%poly) then
            s = 'class(' // f%tname // '), allocatable :: ' // f%comp
        else if (is_msg(f%type) .or. f%type == T_STRING) then
            s = decl_of(f) // ', allocatable :: ' // f%comp
        else if (f%type == T_BYTES) then
            s = decl_of(f) // ', allocatable :: ' // f%comp // '(:)'
        else
            s = decl_of(f) // ' :: ' // f%comp // ' = ' // f%default_expr
        end if
        if (f%type == T_FIXED32 .or. f%type == T_UINT32) note = note // ' (unsigned 32-bit)'
        if (f%type == T_FIXED64 .or. f%type == T_UINT64) note = note // ' (unsigned 64-bit bit pattern)'
        s = s // note
    end function component_decl

    ! =======================================================================
    !  Emission: procedures
    ! =======================================================================

    subroutine emit_procedures(t, info)
        type(text_t), intent(inout) :: t
        type(minfo_t), intent(in) :: info
        integer :: k
        call emit_serialize(t, info)
        call t%add('')
        call emit_byte_size(t, info)
        call t%add('')
        call emit_parse(t, info)
        call t%add('')
        if (len(info%p_flat) > 0) then
            call emit_parse_flat(t, info)
            call t%add('')
        end if
        call emit_clear(t, info)
        if (msgs(info%m)%needs_init) then
            call t%add('')
            call emit_is_initialized(t, info)
        end if
        do k = 1, size(info%oneofs)
            if (.not. info%oneofs(k)%real) cycle
            call t%add('')
            call emit_clear_oneof(t, info, k)
        end do
        do k = 1, size(info%fields)
            if (info%fields(k)%presence /= P_MAP) cycle
            call t%add('')
            call emit_map_dedupe(t, info, k)
        end do
    end subroutine emit_procedures

    subroutine emit_serialize(t, info)
        type(text_t), intent(inout) :: t
        type(minfo_t), intent(in) :: info
        type(text_t) :: b
        integer :: j
        logical :: uses_i
        character(len=:), allocatable :: x, ind

        uses_i = .false.
        used_at = .false.
        do j = 1, size(info%by_number)
            associate (f => info%fields(info%by_number(j)))
                x = 'self%' // f%comp
                ind = '        '
                select case (f%presence)
                case (P_IMPLICIT)
                    ! (nested ifs for strings and bytes: Fortran's .and. doesn't short-circuit)
                    if (f%type == T_STRING .or. f%type == T_BYTES) then
                        call b%add(ind // 'if (allocated(' // x // ')) then')
                        call b%add(ind // '    if (' // merge('len ', 'size', f%type == T_STRING) // '(' // x // &
                            ') > 0) ' // field_write(f, x))
                        call b%add(ind // 'end if')
                    else
                        call b%add(ind // 'if (' // nondefault(f%type, x) // ') ' // field_write(f, x))
                    end if
                case (P_HAS)
                    call b%add(ind // 'if (self%' // f%has_comp // ') ' // field_write(f, x))
                case (P_MESSAGE)
                    call b%add(ind // 'if (allocated(' // x // ')) then')
                    call add_msg_write(b, ind // '    ', f, x)
                    call b%add(ind // 'end if')
                case (P_ALWAYS, P_ONEOF)
                    if (f%presence == P_ONEOF) then
                        call b%add(ind // 'if (self%' // info%oneofs(f%oneof)%case_comp // ' == ' // itoa(f%num) // ') then')
                        ind = ind // '    '
                    end if
                    if (is_msg(f%type)) then
                        call b%add(ind // 'if (allocated(' // x // ')) then')
                        call add_msg_write(b, ind // '    ', f, x)
                        call b%add(ind // 'else')
                        if (f%type == T_GROUP) then
                            call b%add(ind // '    ' // tag_stmt(f))
                            call b%add(ind // '    call pb_write_tag(out, ' // itoa(f%num) // '_int32, PB_WT_EGROUP)')
                        else
                            call b%add(ind // '    call pb_write_key(out, ' // key_lit(f%num, PB_WT_LEN) // ')')
                            call b%add(ind // '    call pb_write_length(out, 0)')
                        end if
                        call b%add(ind // 'end if')
                    else
                        call b%add(ind // field_write(f, x))
                    end if
                    if (f%presence == P_ONEOF) call b%add('        end if')
                case (P_REPEATED, P_MAP)
                    call b%add(ind // 'if (allocated(' // x // ')) then')
                    if (f%packed) then
                        call b%add(ind // '    call pb_write_packed_' // wire_name(f%type) // '(out, ' // &
                            key_lit(f%num, PB_WT_LEN) // ', ' // x // ')')
                    else
                        uses_i = .true.
                        call b%add(ind // '    do pbl_i = 1, size(' // x // ')')
                        select case (f%type)
                        case (T_MESSAGE, T_GROUP)
                            call add_msg_write(b, ind // '        ', f, x // '(pbl_i)')
                        case (T_STRING)
                            call b%add(ind // '        ' // field_write(f, x // '(pbl_i)%s'))
                        case (T_BYTES)
                            call b%add(ind // '        ' // field_write(f, x // '(pbl_i)%b'))
                        case default
                            call b%add(ind // '        ' // field_write(f, x // '(pbl_i)'))
                        end select
                        call b%add(ind // '    end do')
                    end if
                    call b%add(ind // 'end if')
                end select
            end associate
        end do

        call t%add('    recursive subroutine ' // info%p_ser // '(self, out)')
        call t%add('        class(' // msgs(info%m)%fname // '), intent(in) :: self')
        call t%add('        type(pb_output), intent(inout) :: out')
        if (uses_i) call t%add('        integer :: pbl_i')
        if (used_at) call t%add('        integer :: pbl_at')
        call t%add_text(b)
        call t%add('        if (allocated(self%unknown_fields)) call out%put_bytes(self%unknown_fields)')
        call t%add('    end subroutine ' // info%p_ser)
    end subroutine emit_serialize

    function packed_len(t, x) result(s)
        integer, intent(in) :: t
        character(len=*), intent(in) :: x
        character(len=:), allocatable :: s
        if (fixed_size(t) > 0) then
            s = itoa(fixed_size(t)) // ' * size(' // x // ')'
        else
            s = 'sum(' // size_fn(t) // '(' // x // '))'
        end if
    end function packed_len

    subroutine emit_byte_size(t, info)
        type(text_t), intent(inout) :: t
        type(minfo_t), intent(in) :: info
        type(text_t) :: b
        integer :: j
        logical :: uses_i
        character(len=:), allocatable :: x, ind, ts

        uses_i = .false.
        do j = 1, size(info%by_number)
            associate (f => info%fields(info%by_number(j)))
                x = 'self%' // f%comp
                ts = itoa(tag_size(f%num))
                ind = '        '
                select case (f%presence)
                case (P_IMPLICIT)
                    call b%add(ind // 'if (' // nondefault(f%type, x) // ') pbl_n = pbl_n + ' // ts // ' + ' // &
                        size_expr(f%type, x))
                case (P_HAS)
                    call b%add(ind // 'if (self%' // f%has_comp // ') pbl_n = pbl_n + ' // ts // ' + ' // &
                        size_expr(f%type, x))
                case (P_MESSAGE)
                    call b%add(ind // 'if (allocated(' // x // ')) pbl_n = pbl_n + ' // msg_size(f, x))
                case (P_ALWAYS, P_ONEOF)
                    if (f%presence == P_ONEOF) then
                        call b%add(ind // 'if (self%' // info%oneofs(f%oneof)%case_comp // ' == ' // itoa(f%num) // ') then')
                        ind = ind // '    '
                    end if
                    if (is_msg(f%type)) then
                        call b%add(ind // 'if (allocated(' // x // ')) then')
                        call b%add(ind // '    pbl_n = pbl_n + ' // msg_size(f, x))
                        call b%add(ind // 'else')
                        if (f%type == T_GROUP) then
                            call b%add(ind // '    pbl_n = pbl_n + 2 * ' // ts)
                        else
                            call b%add(ind // '    pbl_n = pbl_n + ' // ts // ' + 1')
                        end if
                        call b%add(ind // 'end if')
                    else
                        call b%add(ind // 'pbl_n = pbl_n + ' // ts // ' + ' // size_expr(f%type, x))
                    end if
                    if (f%presence == P_ONEOF) call b%add('        end if')
                case (P_REPEATED, P_MAP)
                    call b%add(ind // 'if (allocated(' // x // ')) then')
                    if (f%packed) then
                        call b%add(ind // '    if (size(' // x // ') > 0) pbl_n = pbl_n + ' // ts // &
                            ' + pb_bytes_size(' // packed_len(f%type, x) // ')')
                    else if (is_msg(f%type) .or. f%type == T_STRING .or. f%type == T_BYTES) then
                        uses_i = .true.
                        call b%add(ind // '    do pbl_i = 1, size(' // x // ')')
                        select case (f%type)
                        case (T_MESSAGE, T_GROUP)
                            call b%add(ind // '        pbl_n = pbl_n + ' // msg_size(f, x // '(pbl_i)'))
                        case (T_STRING)
                            call b%add(ind // '        pbl_n = pbl_n + ' // ts // ' + ' // size_expr(f%type, x // '(pbl_i)%s'))
                        case (T_BYTES)
                            call b%add(ind // '        pbl_n = pbl_n + ' // ts // ' + ' // size_expr(f%type, x // '(pbl_i)%b'))
                        end select
                        call b%add(ind // '    end do')
                    else if (fixed_size(f%type) > 0) then
                        call b%add(ind // '    pbl_n = pbl_n + ' // itoa(tag_size(f%num) + fixed_size(f%type)) // &
                            ' * size(' // x // ')')
                    else
                        call b%add(ind // '    pbl_n = pbl_n + ' // ts // ' * size(' // x // ') + sum(' // &
                            size_fn(f%type) // '(' // x // '))')
                    end if
                    call b%add(ind // 'end if')
                end select
            end associate
        end do

        call t%add('    recursive integer function ' // info%p_size // '(self) result(pbl_n)')
        call t%add('        class(' // msgs(info%m)%fname // '), intent(in) :: self')
        if (uses_i) call t%add('        integer :: pbl_i')
        call t%add('        pbl_n = 0')
        call t%add_text(b)
        call t%add('        if (allocated(self%unknown_fields)) pbl_n = pbl_n + size(self%unknown_fields)')
        call t%add('    end function ' // info%p_size)
    end subroutine emit_byte_size

    subroutine emit_parse(t, info)
        type(text_t), intent(inout) :: t
        type(minfo_t), intent(in) :: info
        type(text_t) :: b
        type(field_t) :: val
        integer :: j, nslot
        integer :: dense(0:127)
        integer, allocatable :: slot_of(:), packed_slot(:)
        integer(int64), allocatable :: keys(:)
        integer, allocatable :: kslots(:)
        logical :: uses_limit, closed_value
        character(len=:), allocatable :: x, ind, cnt, tmp, entry, line

        used_i32 = .false.; used_i64 = .false.; used_r32 = .false.; used_r64 = .false.
        used_l = .false.; used_s = .false.; used_b = .false.; used_t32 = .false.
        uses_limit = .false.
        used_sub = .false.
        used_flat = .false.

        ! slots: one per (field, wire type) accepted; repeated scalars accept
        ! both their own wire type and packed (LEN)
        allocate(slot_of(size(info%fields)), packed_slot(size(info%fields)))
        allocate(keys(0), kslots(0))
        dense = 0
        nslot = 0
        do j = 1, size(info%fields)
            associate (f => info%fields(j))
                nslot = nslot + 1
                slot_of(j) = nslot
                if (f%presence == P_MAP) then
                    call add_key(f%num, PB_WT_LEN, nslot)
                else
                    call add_key(f%num, wire_type(f%type), nslot)
                end if
                packed_slot(j) = 0
                if (f%presence == P_REPEATED .and. packable(f%type)) then
                    nslot = nslot + 1
                    packed_slot(j) = nslot
                    call add_key(f%num, PB_WT_LEN, nslot)
                end if
            end associate
        end do
        call sort_keys()

        do j = 1, size(info%fields)
            associate (f => info%fields(j))
                x = 'self%' // f%comp
                cnt = 'pbl_c' // itoa(j)
                call b%add('                case (' // itoa(slot_of(j)) // ')   ! ' // f%comp)
                ind = '                    '
                select case (f%presence)
                case (P_REPEATED)
                    if (is_msg(f%type)) then
                        call next_element(b, ind, f, x, cnt)
                        call add_msg_read(b, ind, f, x // '(' // cnt // ')', MODE_REPLACE)
                    else if (f%type == T_STRING .or. f%type == T_BYTES) then
                        call b%add(ind // cnt // ' = ' // cnt // ' + 1')
                        call b%add(ind // 'if (' // cnt // ' > size(' // x // ')) call pb_reserve(' // x // ', ' // &
                            cnt // ' - 1, max(8, ' // cnt // '))')
                        call read_stmts(b, ind, f, x // '(' // cnt // ')' // merge('%s', '%b', f%type == T_STRING))
                    else
                        tmp = temp_of(f%type)
                        call b%add(ind // tmp // ' = ' // tok_value(f%type))
                        call push_value(b, ind, f, x, cnt, tmp)
                        call b%add('                case (' // itoa(packed_slot(j)) // ')   ! ' // f%comp // ', packed')
                        if (f%type == T_ENUM .and. f%closed_enum) then
                            ! each value is checked, so read them one by one
                            uses_limit = .true.
                            call b%add(ind // 'call pb_read_length(in, pbl_n, stat)')
                            call b%add(ind // 'if (stat /= PB_OK) exit')
                            call b%add(ind // 'call in%push_limit(pbl_n, pbl_old, stat)')
                            call b%add(ind // 'do while (stat == PB_OK .and. .not. in%at_end())')
                            call read_stmts(b, ind // '    ', f, tmp)
                            call push_value(b, ind // '    ', f, x, cnt, tmp)
                            call b%add(ind // 'end do')
                            call b%add(ind // 'call in%pop_limit(pbl_old)')
                        else
                            call b%add(ind // 'call pb_read_packed_' // packed_name(f%type) // '(in, ' // x // ', ' // &
                                cnt // ', stat)')
                        end if
                    end if
                case (P_MAP)
                    ! entries are parsed in place; repeated keys are removed after the loop
                    entry = x // '(' // cnt // ')'
                    call next_element(b, ind, f, x, cnt)
                    call add_msg_read(b, ind, f, entry, MODE_REPLACE)
                    val = map_value(f)
                    ! (nested: Fortran's .and. doesn't short-circuit, and val%enum is 0 for non-enums)
                    closed_value = .false.
                    if (val%type == T_ENUM) closed_value = enums(val%enum)%closed
                    if (closed_value) then
                        ! unknown closed-enum value: keep the whole entry as an unknown field
                        call b%add(ind // 'if (stat == PB_OK) then')
                        call b%add(ind // '    if (.not. ' // enum_check(val, entry // '%' // val%comp) // ') then')
                        call b%add(ind // '        call pb_keep_raw_field(in, ' // key_lit(f%num, PB_WT_LEN) // &
                            ', in%tok_at(pbl_i), self%unknown_fields)')
                        call b%add(ind // '        call ' // entry // '%clear()')
                        call b%add(ind // '        ' // cnt // ' = ' // cnt // ' - 1')
                        call b%add(ind // '    end if')
                        call b%add(ind // 'end if')
                    end if
                case default
                    if (is_msg(f%type)) then
                        if (f%presence == P_ONEOF) then
                            call b%add(ind // 'if (self%' // info%oneofs(f%oneof)%case_comp // ' /= ' // itoa(f%num) // &
                                ') then')
                            call b%add(ind // '    call ' // info%oneofs(f%oneof)%clear_proc // '(self)')
                            call b%add(ind // '    self%' // info%oneofs(f%oneof)%case_comp // ' = ' // itoa(f%num))
                            call b%add(ind // 'end if')
                        end if
                        call b%add(ind // 'if (.not. allocated(' // x // ')) allocate(' // x // ')')
                        if (tracked(f)) then
                            call add_msg_read(b, ind, f, x, MODE_FIRST, 'pbl_s' // itoa(j))
                        else
                            call add_msg_read(b, ind, f, x, MODE_MERGE)
                        end if
                    else if (f%type == T_ENUM .and. f%closed_enum) then
                        tmp = temp_of(f%type)
                        call b%add(ind // tmp // ' = ' // tok_value(f%type))
                        call b%add(ind // 'if (' // enum_check(f, tmp) // ') then')
                        call set_presence(b, ind // '    ', info, f)
                        call b%add(ind // '    ' // x // ' = ' // tmp)
                        call b%add(ind // 'else')
                        call b%add(ind // '    call pb_add_unknown_varint(self%unknown_fields, ' // itoa(f%num) // &
                            '_int32, int(' // tmp // ', int64))')
                        call b%add(ind // 'end if')
                    else
                        call set_presence(b, ind, info, f)
                        if (tracked(f)) call b%add(ind // 'pbl_s' // itoa(j) // ' = .true.')
                        call tok_stmts(b, ind, f, x)
                    end if
                end select
            end associate
        end do

        call t%add('    recursive subroutine ' // info%p_parse // '(self, in, stat)')
        call t%add('        class(' // msgs(info%m)%fname // '), intent(inout) :: self')
        call t%add('        type(pb_input), intent(inout) :: in')
        call t%add('        integer, intent(out) :: stat')
        ! slot of each tag key (field*8 + wire type) below 128
        line = '        integer, parameter :: pbl_dense(0:127) = ['
        do j = 0, 127
            if (len(line) > 100) then
                call t%add(trim(line) // ' &')
                line = '            '
            end if
            line = line // itoa(dense(j)) // merge(', ', '] ', j < 127)
        end do
        call t%add(trim(line))
        call t%add('        integer(int32) :: pbl_field')
        call t%add('        integer :: pbl_wt, pbl_start, pbl_first, pbl_last, pbl_i, pbl_end, pbl_eg')
        call t%add('        integer(int64) :: pbl_v')
        call t%add('        integer :: pbl_cnt(' // itoa(max(1, nslot)) // ')')
        if (uses_limit) call t%add('        integer :: pbl_n, pbl_old')
        if (used_sub) call t%add('        integer :: pbl_sub')
        if (used_flat) then
            call t%add('        logical :: pbl_ok')
            call t%add('        integer :: pbl_p, pbl_q')
        end if
        call t%add('        logical :: pbl_reuse')
        do j = 1, size(info%fields)
            if (tracked(info%fields(j))) call t%add('        logical :: pbl_s' // itoa(j))
        end do
        if (used_i32) call t%add('        integer(int32) :: pbl_i32')
        if (used_t32) call t%add('        integer(int32) :: pbl_t32')
        if (used_i64) call t%add('        integer(int64) :: pbl_i64')
        if (used_r32) call t%add('        real(real32) :: pbl_r32')
        if (used_r64) call t%add('        real(real64) :: pbl_r64')
        if (used_l)   call t%add('        logical :: pbl_l')
        if (used_s)   call t%add('        character(len=:), allocatable :: pbl_s')
        if (used_b)   call t%add('        integer(int8), allocatable :: pbl_b(:)')
        do j = 1, size(info%fields)
            associate (f => info%fields(j))
                if (f%presence == P_REPEATED .or. f%presence == P_MAP) &
                    call t%add('        integer :: pbl_c' // itoa(j))
            end associate
        end do
        ! in%reuse: replace the contents, keeping allocated storage for reuse.
        ! Scalars and oneofs are reset here; repeated fields are refilled from
        ! element 1; singular string, bytes and message fields that the input
        ! doesn't contain are cleared at the end.
        call t%add('        pbl_reuse = in%reuse')
        call t%add('        if (pbl_reuse) then')
        do j = 1, size(info%fields)
            associate (f => info%fields(j))
                if (f%oneof > 0 .or. tracked(f) .or. f%presence == P_REPEATED .or. f%presence == P_MAP) cycle
                call clear_field(t, f, '            ')
            end associate
        end do
        do j = 1, size(info%oneofs)
            if (info%oneofs(j)%real) call t%add('            call ' // info%oneofs(j)%clear_proc // '(self)')
        end do
        call t%add('            if (allocated(self%unknown_fields)) deallocate(self%unknown_fields)')
        call t%add('        end if')
        do j = 1, size(info%fields)
            if (tracked(info%fields(j))) call t%add('        pbl_s' // itoa(j) // ' = .false.')
        end do
        do j = 1, size(info%fields)
            associate (f => info%fields(j))
                if (f%presence == P_REPEATED .or. f%presence == P_MAP) then
                    call t%add('        pbl_c' // itoa(j) // ' = 0')
                    call t%add('        if (allocated(self%' // f%comp // ') .and. .not. pbl_reuse) pbl_c' // itoa(j) // &
                        ' = size(self%' // f%comp // ')')
                end if
            end associate
        end do
        ! read all fields' tags and scalar values in one call
        call t%add('        pbl_cnt = 0')
        call t%add('        call pb_scan(in, pbl_dense, ' // int64_list(keys) // ', ' // int_list(kslots) // &
            ', pbl_first, pbl_last, pbl_cnt, stat)')
        call t%add('        if (stat == PB_OK) then')
        call t%add('            pbl_end = in%pos')
        ! the end-group tag that ended the scan, if any; nested fields reset it
        call t%add('            pbl_eg = in%end_group')
        call t%add('            in%end_group = 0')
        ! allocate repeated message, string and bytes fields and maps once, at their final size
        do j = 1, size(info%fields)
            associate (f => info%fields(j))
                if (counted(f)) then
                    if (is_msg(f%type) .or. f%presence == P_MAP) then
                        call t%add('            call ' // grow_of(f%tname) // '(self%' // f%comp // ', pbl_c' // itoa(j) // &
                            ', pbl_cnt(' // itoa(slot_of(j)) // '))')
                    else
                        call t%add('            call pb_reserve(self%' // f%comp // ', pbl_c' // itoa(j) // &
                            ', pbl_cnt(' // itoa(slot_of(j)) // '))')
                    end if
                end if
            end associate
        end do
        call t%add('            do pbl_i = pbl_first, pbl_last')
        call t%add('                in%pos = in%tok_at(pbl_i)')
        call t%add('                pbl_v = in%tok_val(pbl_i)')
        call t%add('                select case (in%tok_slot(pbl_i))')
        call t%add_text(b)
        call t%add('                case default   ! unknown field: in%pos is at its tag')
        call t%add('                    pbl_start = in%pos')
        call t%add('                    call pb_read_tag(in, pbl_field, pbl_wt, stat)')
        call t%add('                    if (stat == PB_OK) call pb_keep_unknown(in, pbl_start, pbl_field, pbl_wt, ' // &
            'self%unknown_fields, stat)')
        call t%add('                end select')
        call t%add('                if (stat /= PB_OK) exit')
        call t%add('            end do')
        call t%add('            if (stat == PB_OK) then')
        call t%add('                in%pos = pbl_end')
        call t%add('                in%end_group = pbl_eg')
        call t%add('            end if')
        call t%add('        end if')
        call t%add('        in%ntok = pbl_first - 1')
        if (any([(tracked(info%fields(j)), j = 1, size(info%fields))])) then
            call t%add('        if (pbl_reuse) then')
            do j = 1, size(info%fields)
                if (.not. tracked(info%fields(j))) cycle
                call t%add('            if (.not. pbl_s' // itoa(j) // ') then')
                call clear_field(t, info%fields(j), '                ')
                call t%add('            end if')
            end do
            call t%add('        end if')
        end if
        do j = 1, size(info%fields)
            associate (f => info%fields(j))
                x = 'self%' // f%comp
                if (f%presence == P_MAP) call t%add('        if (pbl_c' // itoa(j) // ' > 1) call ' // f%put_proc // &
                    '(' // x // ', pbl_c' // itoa(j) // ')')
                if (f%presence == P_MAP .or. (f%presence == P_REPEATED .and. is_msg(f%type))) then
                    call t%add('        if (.not. allocated(' // x // ')) allocate(' // x // '(0))')
                    call t%add('        if (size(' // x // ') /= pbl_c' // itoa(j) // ') ' // x // ' = ' // x // &
                        '(1:pbl_c' // itoa(j) // ')')
                else if (f%presence == P_REPEATED) then
                    call t%add('        call pb_shrink(' // x // ', pbl_c' // itoa(j) // ')')
                end if
            end associate
        end do
        call t%add('    end subroutine ' // info%p_parse)

    contains

        subroutine add_key(num, wt, slot)
            integer(int32), intent(in) :: num
            integer, intent(in) :: wt, slot
            integer(int64) :: k
            k = int(num, int64) * 8 + wt
            if (k < 128) then
                dense(k) = slot
            else
                keys = [keys, k]
                kslots = [kslots, slot]
            end if
        end subroutine add_key

        subroutine sort_keys()
            integer :: i, jj, ts
            integer(int64) :: tk
            do i = 2, size(keys)
                tk = keys(i)
                ts = kslots(i)
                jj = i - 1
                do while (jj >= 1)
                    if (keys(jj) <= tk) exit
                    keys(jj + 1) = keys(jj)
                    kslots(jj + 1) = kslots(jj)
                    jj = jj - 1
                end do
                keys(jj + 1) = tk
                kslots(jj + 1) = ts
            end do
        end subroutine sort_keys

    end subroutine emit_parse

    !> Fast parse of a flat message (see is_flat), for a nested message: it
    !> decodes the body in data(pos:limit) directly, without pb_scan's tokens
    !> or any runtime call. It handles only fields with known keys and
    !> well-formed values; on anything else (an unknown field, a wrong wire
    !> type, a truncated value) it stops with ok = .false. and the caller
    !> parses the body again with parse_from. Fields read before that are
    !> simply read again: they are scalars, and the last value wins.
    subroutine emit_parse_flat(t, info)
        type(text_t), intent(inout) :: t
        type(minfo_t), intent(in) :: info
        integer :: j, wt

        call t%add('    !> Fast path of ' // info%p_parse // ' for a body in data(pos:limit) of known')
        call t%add('    !> fields with well-formed values. Sets `ok` to .false. on anything else,')
        call t%add('    !> leaving `self` partly read: then parse the body with ' // info%p_parse // '.')
        call t%add('    subroutine ' // info%p_flat // '(self, data, pos, limit, reuse, ok)')
        call t%add('        type(' // msgs(info%m)%fname // '), intent(inout) :: self')
        call t%add('        integer(int8), intent(in) :: data(*)')
        call t%add('        integer, intent(in) :: pos, limit')
        call t%add('        logical, intent(in) :: reuse')
        call t%add('        logical, intent(out) :: ok')
        call t%add('        integer :: pbl_p, pbl_k')
        call t%add('        integer(int64) :: pbl_v')
        if (len(keys_of(PB_WT_VARINT)) > 0) then
            call t%add('        integer :: pbl_i')
            call t%add('        integer(int64) :: pbl_b')
        end if
        call t%add('        if (reuse) then')
        do j = 1, size(info%fields)
            call clear_field(t, info%fields(j), '            ')
        end do
        call t%add('            if (allocated(self%unknown_fields)) deallocate(self%unknown_fields)')
        call t%add('        end if')
        call t%add('        ok = .false.')
        call t%add('        pbl_p = pos')
        call t%add('        do while (pbl_p <= limit)')
        call t%add('            pbl_k = data(pbl_p)')
        call t%add('            pbl_p = pbl_p + 1')
        call t%add('            select case (pbl_k)')
        ! read the value by wire type
        do wt = PB_WT_VARINT, PB_WT_I32
            if (len(keys_of(wt)) == 0) cycle
            call t%add('            case (' // keys_of(wt) // ')')
            select case (wt)
            case (PB_WT_VARINT)
                call t%add('                pbl_v = 0')
                call t%add('                do pbl_i = 0, 9')
                call t%add('                    if (pbl_p + pbl_i > limit) return')
                call t%add('                    pbl_b = data(pbl_p + pbl_i)')
                call t%add('                    if (pbl_b >= 0) exit')
                call t%add('                    pbl_v = ior(pbl_v, ishft(iand(pbl_b, 127_int64), 7*pbl_i))')
                call t%add('                end do')
                call t%add('                if (pbl_i > 9) return')
                call t%add('                if (pbl_i == 9 .and. pbl_b > 1) return')
                call t%add('                pbl_v = ior(pbl_v, ishft(pbl_b, 7*pbl_i))')
                call t%add('                pbl_p = pbl_p + pbl_i + 1')
            case (PB_WT_I64)
                call t%add('                if (.not. PB_LITTLE_ENDIAN .or. limit - pbl_p < 7) return')
                call t%add('                pbl_v = transfer(data(pbl_p:pbl_p + 7), pbl_v)')
                call t%add('                pbl_p = pbl_p + 8')
            case (PB_WT_I32)
                call t%add('                if (.not. PB_LITTLE_ENDIAN .or. limit - pbl_p < 3) return')
                call t%add('                pbl_v = iand(int(transfer(data(pbl_p:pbl_p + 3), 0_int32), int64), ' // &
                    '4294967295_int64)')
                call t%add('                pbl_p = pbl_p + 4')
            end select
        end do
        call t%add('            case default')
        call t%add('                return')
        call t%add('            end select')
        ! store it in its field
        call t%add('            select case (pbl_k)')
        do j = 1, size(info%fields)
            associate (f => info%fields(j))
                call t%add('            case (' // itoa(int(f%num, int64) * 8 + wire_type(f%type)) // ')   ! ' // f%comp)
                if (f%presence == P_HAS) call t%add('                self%' // f%has_comp // ' = .true.')
                call t%add('                self%' // f%comp // ' = ' // tok_value(f%type))
            end associate
        end do
        call t%add('            end select')
        call t%add('        end do')
        call t%add('        ok = .true.')
        call t%add('    end subroutine ' // info%p_flat)

    contains

        !> Keys (field*8 + wire type) of the fields with wire type `w`, comma-separated.
        function keys_of(w) result(s)
            integer, intent(in) :: w
            character(len=:), allocatable :: s
            integer :: jj
            s = ''
            do jj = 1, size(info%fields)
                if (wire_type(info%fields(jj)%type) /= w) cycle
                if (len(s) > 0) s = s // ', '
                s = s // itoa(int(info%fields(jj)%num, int64) * 8 + w)
            end do
        end function keys_of
    end subroutine emit_parse_flat

    !> Fortran array constructor of int64 values (empty: a typed empty constructor).
    function int64_list(a) result(s)
        integer(int64), intent(in) :: a(:)
        character(len=:), allocatable :: s
        integer :: i
        if (size(a) == 0) then
            s = '[integer(int64) ::]'
            return
        end if
        s = '['
        do i = 1, size(a)
            s = s // itoa(a(i)) // '_int64' // merge(', ', '] ', i < size(a))
        end do
        s = trim(s)
    end function int64_list

    !> Fortran array constructor of default integers.
    function int_list(a) result(s)
        integer, intent(in) :: a(:)
        character(len=:), allocatable :: s
        integer :: i
        if (size(a) == 0) then
            s = '[integer ::]'
            return
        end if
        s = '['
        do i = 1, size(a)
            s = s // itoa(a(i)) // merge(', ', '] ', i < size(a))
        end do
        s = trim(s)
    end function int_list

    !> Mark field `f` present before its value is read (has_ flag or oneof case).
    subroutine set_presence(b, ind, info, f)
        type(text_t), intent(inout) :: b
        character(len=*), intent(in) :: ind
        type(minfo_t), intent(in) :: info
        type(field_t), intent(in) :: f
        if (f%presence == P_HAS) then
            call b%add(ind // 'self%' // f%has_comp // ' = .true.')
        else if (f%presence == P_ONEOF) then
            call b%add(ind // 'call ' // info%oneofs(f%oneof)%clear_proc // '(self)')
            call b%add(ind // 'self%' // info%oneofs(f%oneof)%case_comp // ' = ' // itoa(f%num))
        end if
    end subroutine set_presence

    subroutine push_value(b, ind, f, x, cnt, tmp)
        type(text_t), intent(inout) :: b
        character(len=*), intent(in) :: ind, x, cnt, tmp
        type(field_t), intent(in) :: f
        if (f%type == T_ENUM .and. f%closed_enum) then
            call b%add(ind // 'if (stat == PB_OK) then')
            call b%add(ind // '    if (' // enum_check(f, tmp) // ') then')
            call b%add(ind // '        call pb_push(' // x // ', ' // cnt // ', ' // tmp // ')')
            call b%add(ind // '    else')
            call b%add(ind // '        call pb_add_unknown_varint(self%unknown_fields, ' // itoa(f%num) // &
                '_int32, int(' // tmp // ', int64))')
            call b%add(ind // '    end if')
            call b%add(ind // 'end if')
        else
            call b%add(ind // 'if (stat == PB_OK) call pb_push(' // x // ', ' // cnt // ', ' // tmp // ')')
        end if
    end subroutine push_value

    subroutine emit_clear(t, info)
        type(text_t), intent(inout) :: t
        type(minfo_t), intent(in) :: info
        integer :: j, k
        call t%add('    recursive subroutine ' // info%p_clear // '(self)')
        call t%add('        class(' // msgs(info%m)%fname // '), intent(inout) :: self')
        do j = 1, size(info%fields)
            associate (f => info%fields(j))
                if (f%oneof > 0) cycle
                call clear_field(t, f)
            end associate
        end do
        do k = 1, size(info%oneofs)
            if (info%oneofs(k)%real) call t%add('        call ' // info%oneofs(k)%clear_proc // '(self)')
        end do
        call t%add('        if (allocated(self%unknown_fields)) deallocate(self%unknown_fields)')
        call t%add('    end subroutine ' // info%p_clear)
    end subroutine emit_clear

    !> Statements resetting field `f` of `self` to its default (indented by `indent`).
    subroutine clear_field(t, f, indent)
        type(text_t), intent(inout) :: t
        type(field_t), intent(in) :: f
        character(len=*), intent(in), optional :: indent
        character(len=:), allocatable :: ind
        ind = '        '
        if (present(indent)) ind = indent
        if (f%presence == P_HAS .and. (f%type == T_STRING .or. f%type == T_BYTES) .and. &
            len(f%default_expr) > 0) then
            call t%add(ind // 'self%' // f%comp // ' = ' // f%default_expr)
        else if (f%presence == P_REPEATED .or. f%presence == P_MAP .or. is_msg(f%type) .or. &
            f%type == T_STRING .or. f%type == T_BYTES) then
            call t%add(ind // 'if (allocated(self%' // f%comp // ')) deallocate(self%' // f%comp // ')')
        else
            call t%add(ind // 'self%' // f%comp // ' = ' // f%default_expr)
        end if
        if (f%presence == P_HAS) call t%add(ind // 'self%' // f%has_comp // ' = .false.')
    end subroutine clear_field

    subroutine emit_clear_oneof(t, info, k)
        type(text_t), intent(inout) :: t
        type(minfo_t), intent(in) :: info
        integer, intent(in) :: k
        integer :: j
        call t%add('    !> Unset oneof ' // info%oneofs(k)%name // ' and release its members.')
        call t%add('    subroutine ' // info%oneofs(k)%clear_proc // '(self)')
        call t%add('        class(' // msgs(info%m)%fname // '), intent(inout) :: self')
        call t%add('        self%' // info%oneofs(k)%case_comp // ' = 0')
        do j = 1, size(info%fields)
            if (info%fields(j)%oneof == k) call clear_field(t, info%fields(j))
        end do
        call t%add('    end subroutine ' // info%oneofs(k)%clear_proc)
    end subroutine emit_clear_oneof

    !> Remove entries whose key appears again later (the last value wins).
    subroutine emit_map_dedupe(t, info, j)
        type(text_t), intent(inout) :: t
        type(minfo_t), intent(in) :: info
        integer, intent(in) :: j
        type(field_t) :: key
        character(len=:), allocatable :: k, eq, h

        associate (f => info%fields(j))
            key = entry_field(f, 1_int32)
            select case (key%type)
            case (T_STRING)
                k = 'pb_string(pb_str(a(pbl_i)%' // key%comp // '))'
                eq = 'pb_same_string(a(pbl_i)%' // key%comp // ', a(pbl_j)%' // key%comp // ')'
                h = 'pb_string_hash(a(pbl_i)%' // key%comp // ')'
            case (T_BOOL)
                k = 'merge(1_int64, 0_int64, a(pbl_i)%' // key%comp // ')'
                eq = 'a(pbl_i)%' // key%comp // ' .eqv. a(pbl_j)%' // key%comp
                h = k
            case default
                k = 'int(a(pbl_i)%' // key%comp // ', int64)'
                eq = 'a(pbl_i)%' // key%comp // ' == a(pbl_j)%' // key%comp
                h = k
            end select
            call t%add('    !> Keep the last ' // f%proto_name // ' entry for each key, as a repeated key replaces the value.')
            call t%add('    subroutine ' // f%put_proc // '(a, n)')
            call t%add('        type(' // f%tname // '), allocatable, intent(inout) :: a(:)')
            call t%add('        integer, intent(inout) :: n')
            call t%add('        logical, allocatable :: pbl_keep(:)')
            call t%add('        integer(int64), allocatable :: pbl_h(:)')
            call t%add('        integer, allocatable :: pbl_next(:)')
            call t%add('        logical :: pbl_dup, pbl_ok')
            call t%add('        integer :: pbl_i, pbl_j, pbl_miss')
            call t%add('        if (n <= 16) then    ! small maps: compare pairwise, without allocating')
            call t%add('            pbl_dup = .false.')
            call t%add('            do pbl_i = 2, n')
            call t%add('                do pbl_j = 1, pbl_i - 1')
            call t%add('                    if (' // eq // ') pbl_dup = .true.')
            call t%add('                end do')
            call t%add('            end do')
            call t%add('            if (.not. pbl_dup) return')
            call t%add('        end if')
            ! Entries are linked by key hash; only entries of equal hash are compared.
            ! If many different keys share a hash (keys made to collide), sort instead.
            call t%add('        allocate(pbl_h(n))')
            call t%add('        do pbl_i = 1, n')
            call t%add('            pbl_h(pbl_i) = ' // h)
            call t%add('        end do')
            call t%add('        call pb_hash_chain(pbl_h, pbl_next, pbl_ok)')
            call t%add('        if (pbl_ok) then')
            call t%add('            if (all(pbl_next == 0)) return')
            call t%add('            allocate(pbl_keep(n))')
            call t%add('            pbl_keep = .true.')
            call t%add('            pbl_miss = 0     ! comparisons of different keys with equal hashes')
            call t%add('            chains: do pbl_i = 1, n')
            call t%add('                pbl_j = pbl_next(pbl_i)')
            call t%add('                do while (pbl_j > 0)')
            call t%add('                    if (' // eq // ') then')
            call t%add('                        pbl_keep(pbl_i) = .false.')
            call t%add('                        exit')
            call t%add('                    end if')
            call t%add('                    pbl_miss = pbl_miss + 1')
            call t%add('                    if (pbl_miss > 4*n) exit chains')
            call t%add('                    pbl_j = pbl_next(pbl_j)')
            call t%add('                end do')
            call t%add('            end do chains')
            call t%add('            pbl_ok = pbl_miss <= 4*n')
            call t%add('        end if')
            call t%add('        if (.not. pbl_ok) call pb_map_keep_last([(' // k // ', pbl_i = 1, n)], pbl_keep)')
            call t%add('        if (all(pbl_keep)) return')
            call t%add('        a = pack(a(1:n), pbl_keep)')
            call t%add('        n = size(a)')
            call t%add('    end subroutine ' // f%put_proc)
        end associate
    end subroutine emit_map_dedupe

    !> Repeated fields counted before parsing, so they are allocated once.
    logical function counted(f)
        type(field_t), intent(in) :: f
        counted = f%presence == P_MAP .or. (f%presence == P_REPEATED .and. &
            (is_msg(f%type) .or. f%type == T_STRING .or. f%type == T_BYTES))
    end function counted

    !> Suffix of the runtime's packed reader for scalar type `t`.
    function packed_name(t) result(s)
        integer, intent(in) :: t
        character(len=:), allocatable :: s
        select case (t)
        case (T_INT32, T_ENUM);   s = 'int32'
        case (T_INT64);           s = 'int64'
        case (T_UINT32);          s = 'uint32'
        case (T_UINT64);          s = 'uint64'
        case (T_SINT32);          s = 'sint32'
        case (T_SINT64);          s = 'sint64'
        case (T_BOOL);            s = 'bool'
        case (T_FIXED32);         s = 'fixed32'
        case (T_SFIXED32);        s = 'sfixed32'
        case (T_FLOAT);           s = 'float'
        case (T_FIXED64, T_SFIXED64); s = 'fixed64'
        case default;             s = 'double'
        end select
    end function packed_name

    !> Field `num` (1: key, 2: value) of the entry type of map field `f`.
    !> Map entry types are nested in the message, so they are in this file.
    function entry_field(f, num) result(r)
        type(field_t), intent(in) :: f
        integer(int32), intent(in) :: num
        type(field_t) :: r
        integer :: k, e
        e = 0
        do k = 1, size(infos)
            if (infos(k)%m == f%msg) e = k
        end do
        do k = 1, size(infos(e)%fields)
            if (infos(e)%fields(k)%num == num) r = infos(e)%fields(k)
        end do
    end function entry_field

    function map_value(f) result(r)
        type(field_t), intent(in) :: f
        type(field_t) :: r
        r = entry_field(f, 2_int32)
    end function map_value

    !> is_initialized for a message that has required fields, directly or in
    !> the messages it contains.
    subroutine emit_is_initialized(t, info)
        type(text_t), intent(inout) :: t
        type(minfo_t), intent(in) :: info
        type(text_t) :: b
        integer :: j
        logical :: uses_i
        character(len=:), allocatable :: x, ind, sub

        uses_i = .false.
        ! required fields first, in field-number order, then contained messages
        do j = 1, size(info%by_number)
            associate (f => info%fields(info%by_number(j)))
                if (.not. f%required) cycle
                if (is_msg(f%type)) then
                    call b%add('        if (.not. allocated(self%' // f%comp // ')) then')
                else
                    call b%add('        if (.not. self%' // f%has_comp // ') then')
                end if
                call b%add("            if (present(missing)) missing = '" // f%proto_name // "'")
                call b%add('            return')
                call b%add('        end if')
            end associate
        end do
        do j = 1, size(info%by_number)
            associate (f => info%fields(info%by_number(j)))
                if (.not. is_msg(f%type)) cycle
                if (.not. msgs(f%msg)%needs_init) cycle
                x = 'self%' // f%comp
                ind = '        '
                if (f%presence == P_ONEOF) then
                    call b%add(ind // 'if (self%' // info%oneofs(f%oneof)%case_comp // ' == ' // itoa(f%num) // ') then')
                    ind = ind // '    '
                end if
                if (f%presence == P_ALWAYS) then
                    ! map value: absent means an empty message, which lacks its required fields
                    call b%add(ind // 'if (.not. allocated(' // x // ')) then')
                    call b%add(ind // "    if (present(missing)) missing = '" // f%proto_name // "'")
                    call b%add(ind // '    return')
                    call b%add(ind // 'end if')
                end if
                call b%add(ind // 'if (allocated(' // x // ')) then')
                if (f%presence == P_REPEATED .or. f%presence == P_MAP) then
                    uses_i = .true.
                    call b%add(ind // '    do pbl_i = 1, size(' // x // ')')
                    sub = x // '(pbl_i)'
                    ind = ind // '    '
                else
                    sub = x
                end if
                call b%add(ind // '    if (.not. ' // sub // '%is_initialized(missing)) then')
                call b%add(ind // "        if (present(missing)) missing = '" // f%proto_name // ".' // missing")
                call b%add(ind // '        return')
                call b%add(ind // '    end if')
                if (f%presence == P_REPEATED .or. f%presence == P_MAP) then
                    ind = ind(5:)
                    call b%add(ind // '    end do')
                end if
                call b%add(ind // 'end if')
                if (f%presence == P_ONEOF) call b%add('        end if')
            end associate
        end do

        call t%add('    !> True when every required field, here and in contained messages, is present;')
        call t%add('    !> otherwise `missing` names the first one that is not.')
        call t%add('    recursive logical function ' // info%p_init // '(self, missing) result(pbl_ok)')
        call t%add('        class(' // msgs(info%m)%fname // '), intent(in) :: self')
        call t%add('        character(len=:), allocatable, intent(out), optional :: missing')
        if (uses_i) call t%add('        integer :: pbl_i')
        call t%add('        pbl_ok = .false.')
        call t%add_text(b)
        call t%add('        pbl_ok = .true.')
        call t%add('        if (present(missing)) missing = ''''')
        call t%add('    end function ' // info%p_init)
    end subroutine emit_is_initialized

    subroutine emit_grow(t, tname, proc)
        type(text_t), intent(inout) :: t
        character(len=*), intent(in) :: tname, proc
        call t%add('    !> Make room in a repeated ' // tname // ' field for `extra` elements after the `n` in use.')
        call t%add('    subroutine ' // proc // '(a, n, extra)')
        call t%add('        type(' // tname // '), allocatable, intent(inout) :: a(:)')
        call t%add('        integer, intent(in) :: n, extra')
        call t%add('        type(' // tname // '), allocatable :: pbl_tmp(:)')
        call t%add('        if (.not. allocated(a)) then')
        call t%add('            allocate(a(extra))')
        call t%add('        else if (n + extra > size(a)) then')
        call t%add('            allocate(pbl_tmp(n + extra))')
        call t%add('            pbl_tmp(1:n) = a(1:n)')
        call t%add('            call move_alloc(pbl_tmp, a)')
        call t%add('        end if')
        call t%add('    end subroutine ' // proc)
    end subroutine emit_grow

    !> Advance count `cnt` of repeated message field `f` (component `x`), growing
    !> it if the elements counted before parsing are used up.
    subroutine next_element(b, ind, f, x, cnt)
        type(text_t), intent(inout) :: b
        character(len=*), intent(in) :: ind, x, cnt
        type(field_t), intent(in) :: f
        call b%add(ind // cnt // ' = ' // cnt // ' + 1')
        call b%add(ind // 'if (' // cnt // ' > size(' // x // ')) call ' // grow_of(f%tname) // '(' // x // ', ' // &
            cnt // ' - 1, max(8, ' // cnt // '))')
    end subroutine next_element

end module pbgen_generator
