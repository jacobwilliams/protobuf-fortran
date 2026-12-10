!> Abstract base type for generated messages, and helpers for embedded messages
!> and unknown fields.
module pb_message_mod
    use pb_kinds
    use pb_buffer
    use pb_wire
    implicit none
    private

    !> Every generated message extends this type.
    type, abstract, public :: pb_message
        !> Raw bytes of fields this message did not recognise, kept on round trip.
        integer(int8), allocatable :: unknown_fields(:)
    contains
        procedure(serialize_to_iface), deferred :: serialize_to
        procedure(parse_from_iface),   deferred :: parse_from
        procedure(byte_size_iface),    deferred :: byte_size
        procedure(clear_iface),        deferred :: clear
        procedure :: serialize => message_serialize
        procedure :: parse     => message_parse
        procedure :: is_initialized => message_is_initialized
    end type pb_message

    abstract interface
        !> Append the encoding of `self` (without tag or length) to `out`.
        recursive subroutine serialize_to_iface(self, out)
            import :: pb_message, pb_output
            class(pb_message), intent(in) :: self
            type(pb_output), intent(inout) :: out
        end subroutine serialize_to_iface

        !> Merge fields read from `in` up to its current limit into `self`.
        !> If `in%reuse` is set, replace `self` instead (as `clear()` then merge
        !> would), keeping its allocated storage to fill again.
        recursive subroutine parse_from_iface(self, in, stat)
            import :: pb_message, pb_input
            class(pb_message), intent(inout) :: self
            type(pb_input), intent(inout) :: in
            integer, intent(out) :: stat
        end subroutine parse_from_iface

        !> Encoded size in bytes (without tag or length).
        recursive integer function byte_size_iface(self)
            import :: pb_message
            class(pb_message), intent(in) :: self
        end function byte_size_iface

        !> Reset every field to its default.
        recursive subroutine clear_iface(self)
            import :: pb_message
            class(pb_message), intent(inout) :: self
        end subroutine clear_iface
    end interface

    public :: pb_write_message, pb_message_field_size, pb_read_message
    public :: pb_begin_message, pb_end_message, pb_enter_message, pb_leave_message
    public :: pb_write_group, pb_group_field_size, pb_read_group
    public :: pb_keep_unknown, pb_keep_raw, pb_add_unknown_varint
    public :: pb_scan, pb_enter_token, pb_keep_raw_field

    integer(int64), parameter :: MASK32 = int(z'FFFFFFFF', int64)
    logical, parameter :: LITTLE_ENDIAN = transfer([1_int8, 0_int8, 0_int8, 0_int8], 0_int32) == 1
    integer, parameter :: SCAN_DONE = 0, SCAN_FULL = 1, SCAN_SLOW = 2

contains

    !> Encode `self` to a new byte array.
    function message_serialize(self) result(bytes)
        class(pb_message), intent(in) :: self
        integer(int8), allocatable :: bytes(:)
        type(pb_output) :: out
        ! Sizing first lets the result be returned without copying. Growing the
        ! buffer instead is faster for trees but slower for large flat messages
        ! (doc/performance.md).
        call out%reserve(self%byte_size())
        call self%serialize_to(out)
        if (.not. allocated(out%data)) then      ! empty message
            allocate(bytes(0))
        else if (out%n == size(out%data)) then
            call move_alloc(out%data, bytes)     ! exactly sized: no copy
        else
            bytes = out%data(1:out%n)
        end if
    end function message_serialize

    !> Replace `self` with the message in `bytes`: the result is that of
    !> `clear()` followed by parsing, but storage `self` already holds is
    !> reused (see `pb_input%reuse`). Unless `partial` is true, a
    !> missing `required` field (proto2) is an error, PB_ERR_MISSING_REQUIRED,
    !> and `errmsg` names it; the parsed fields are kept either way.
    subroutine message_parse(self, bytes, stat, errmsg, partial)
        class(pb_message), intent(inout) :: self
        integer(int8), intent(in) :: bytes(:)
        integer, intent(out) :: stat
        character(len=:), allocatable, intent(out), optional :: errmsg
        logical, intent(in), optional :: partial
        type(pb_input) :: in
        character(len=:), allocatable :: missing
        logical :: check
        ! Generated parse_from with in%reuse replaces the contents like clear()
        ! would, but keeps allocated storage to fill again.
        call in%init(bytes)
        in%reuse = .true.
        call self%parse_from(in, stat)
        if (stat == PB_OK .and. in%end_group /= 0) stat = PB_ERR_GROUP   ! stray end-group tag
        check = .true.
        if (present(partial)) check = .not. partial
        if (stat == PB_OK .and. check) then
            if (.not. self%is_initialized(missing)) then
                stat = PB_ERR_MISSING_REQUIRED
                if (present(errmsg)) errmsg = pb_error_message(stat) // ': ' // missing
                return
            end if
        end if
        if (present(errmsg)) errmsg = pb_error_message(stat)
    end subroutine message_parse

    !> True when every `required` field (proto2), in this message and in the
    !> messages it contains, is present. Otherwise `missing` is the path of the
    !> first missing field, such as `child.name`. Messages that can't have
    !> missing fields don't override this.
    recursive logical function message_is_initialized(self, missing) result(ok)
        class(pb_message), intent(in) :: self
        character(len=:), allocatable, intent(out), optional :: missing
        ok = .true.
        if (present(missing)) missing = ''
    end function message_is_initialized

    !> Write an embedded message field: tag, length, body.
    !>
    !> The body is written first, after a one-byte placeholder for its length,
    !> and moved right if the length needs more bytes. This avoids computing
    !> the size of every nested message (which made writing a tree cost
    !> nodes x depth).
    recursive subroutine pb_write_message(out, field, msg)
        type(pb_output), intent(inout) :: out
        integer(int32), intent(in) :: field
        class(pb_message), intent(in) :: msg
        integer :: at, n, k, i
        integer(int64) :: u
        call pb_write_tag(out, field, PB_WT_LEN)
        call pb_write_length(out, 0)          ! placeholder, one byte
        at = out%n
        call msg%serialize_to(out)
        n = out%n - at
        if (n < 128) then
            out%data(at) = int(n, int8)
            return
        end if
        k = pb_varint_size(int(n, int64))
        call out%reserve(k - 1)
        do i = out%n, at + 1, -1             ! move the body right by k - 1
            out%data(i + k - 1) = out%data(i)
        end do
        out%n = out%n + k - 1
        u = n
        do i = at, at + k - 1
            if (i < at + k - 1) then
                out%data(i) = pb_to_byte(ior(iand(u, 127_int64), 128_int64))
            else
                out%data(i) = pb_to_byte(u)
            end if
            u = ishft(u, -7)
        end do
    end subroutine pb_write_message

    !> Size of an embedded message field, including its tag and length.
    !> Start an embedded message field: write its key (`field*8 + 2`) and a
    !> one-byte length placeholder at `at`. Write the body, then call
    !> `pb_end_message(out, at)`. Generated code uses these around a direct call
    !> to the field type's serialize procedure.
    pure subroutine pb_begin_message(out, key, at)
        type(pb_output), intent(inout) :: out
        integer(int64), intent(in) :: key
        integer, intent(out) :: at
        call pb_write_key(out, key)
        call out%put_byte(0_int8)
        at = out%n
    end subroutine pb_begin_message

    !> Finish an embedded message started by `pb_begin_message`: store the
    !> body's length at `at`, moving the body right if it needs more bytes.
    pure subroutine pb_end_message(out, at)
        type(pb_output), intent(inout) :: out
        integer, intent(in) :: at
        integer :: n, k, i
        integer(int64) :: u
        n = out%n - at
        if (n < 128) then
            out%data(at) = int(n, int8)
            return
        end if
        k = pb_varint_size(int(n, int64))
        call out%reserve(k - 1)
        do i = out%n, at + 1, -1             ! move the body right by k - 1
            out%data(i + k - 1) = out%data(i)
        end do
        out%n = out%n + k - 1
        u = n
        do i = at, at + k - 2
            out%data(i) = pb_to_byte(ior(iand(u, 127_int64), 128_int64))
            u = ishft(u, -7)
        end do
        out%data(at + k - 1) = pb_to_byte(u)
    end subroutine pb_end_message

    !> Enter an embedded message whose tag was just read: read its length and
    !> limit `in` to it. Parse the body, then call `pb_leave_message` with the
    !> returned `old_limit` (only if `stat` is `PB_OK` here).
    pure subroutine pb_enter_message(in, old_limit, stat)
        type(pb_input), intent(inout) :: in
        integer, intent(out) :: old_limit
        integer, intent(out) :: stat
        integer :: n
        old_limit = in%limit
        if (in%depth >= in%recursion_limit) then
            stat = PB_ERR_RECURSION
            return
        end if
        call pb_read_length(in, n, stat)      ! checks n against the input left
        if (stat /= PB_OK) return
        in%limit = in%pos + n - 1
        in%depth = in%depth + 1
    end subroutine pb_enter_message

    !> Leave an embedded message entered with `pb_enter_message`. The body
    !> must have been read to its end.
    pure subroutine pb_leave_message(in, old_limit, stat)
        type(pb_input), intent(inout) :: in
        integer, intent(in) :: old_limit
        integer, intent(inout) :: stat
        in%depth = in%depth - 1
        if (stat == PB_OK .and. in%end_group /= 0) stat = PB_ERR_GROUP   ! stray end-group tag
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_LENGTH
        in%limit = old_limit
    end subroutine pb_leave_message

    recursive integer function pb_message_field_size(field, msg) result(n)
        integer(int32), intent(in) :: field
        class(pb_message), intent(in) :: msg
        n = pb_tag_size(field) + pb_bytes_size(msg%byte_size())
    end function pb_message_field_size

    !> Read a length-delimited embedded message and merge it into `msg`.
    recursive subroutine pb_read_message(in, msg, stat)
        type(pb_input), intent(inout) :: in
        class(pb_message), intent(inout) :: msg
        integer, intent(out) :: stat
        integer :: n, old_limit
        if (in%depth >= in%recursion_limit) then
            stat = PB_ERR_RECURSION
            return
        end if
        call pb_read_length(in, n, stat)      ! checks n against the input left
        if (stat /= PB_OK) return
        old_limit = in%limit
        in%limit = in%pos + n - 1
        in%depth = in%depth + 1
        call msg%parse_from(in, stat)
        in%depth = in%depth - 1
        if (stat == PB_OK .and. in%end_group /= 0) stat = PB_ERR_GROUP   ! stray end-group tag
        if (stat == PB_OK .and. in%pos <= in%limit) stat = PB_ERR_LENGTH
        in%limit = old_limit
    end subroutine pb_read_message

    !> Write a group field (proto2): start-group tag, body, end-group tag.
    recursive subroutine pb_write_group(out, field, msg)
        type(pb_output), intent(inout) :: out
        integer(int32), intent(in) :: field
        class(pb_message), intent(in) :: msg
        call pb_write_tag(out, field, PB_WT_SGROUP)
        call msg%serialize_to(out)
        call pb_write_tag(out, field, PB_WT_EGROUP)
    end subroutine pb_write_group

    !> Size of a group field, including both tags.
    recursive integer function pb_group_field_size(field, msg) result(n)
        integer(int32), intent(in) :: field
        class(pb_message), intent(in) :: msg
        n = 2*pb_tag_size(field) + msg%byte_size()
    end function pb_group_field_size

    !> Read a group body whose start-group tag (for `field`) was just read,
    !> up to and including the matching end-group tag, merging it into `msg`.
    recursive subroutine pb_read_group(in, field, msg, stat)
        type(pb_input), intent(inout) :: in
        integer(int32), intent(in) :: field
        class(pb_message), intent(inout) :: msg
        integer, intent(out) :: stat
        if (in%depth >= in%recursion_limit) then
            stat = PB_ERR_RECURSION
            return
        end if
        in%end_group = 0
        in%depth = in%depth + 1
        call msg%parse_from(in, stat)
        in%depth = in%depth - 1
        if (stat == PB_OK) then
            if (in%end_group == 0) then
                stat = PB_ERR_TRUNCATED        ! input ended before the end-group tag
            else if (in%end_group /= field) then
                stat = PB_ERR_GROUP
            end if
        end if
        in%end_group = 0
    end subroutine pb_read_group

    !> Skip the field whose tag started at index `tag_start` and append its
    !> raw bytes (tag included) to `unknown`.
    pure subroutine pb_keep_unknown(in, tag_start, field, wire_type, unknown, stat)
        type(pb_input), intent(inout) :: in
        integer, intent(in) :: tag_start
        integer(int32), intent(in) :: field
        integer, intent(in) :: wire_type
        integer(int8), allocatable, intent(inout) :: unknown(:)
        integer, intent(out) :: stat
        call pb_skip_field(in, field, wire_type, stat)
        if (stat /= PB_OK) return
        if (allocated(unknown)) then
            unknown = [unknown, in%data(tag_start:in%pos - 1)]
        else
            unknown = in%data(tag_start:in%pos - 1)
        end if
    end subroutine pb_keep_unknown

    !> Read the fields of the message being parsed, up to the input limit or
    !> an end-group tag, and push one token per field onto `in%tok_*` (see
    !> `pb_input`): tokens `first:last`. Generated `parse_from` then handles the
    !> tokens without decoding tags or scalar values again.
    !>
    !> Each known (field, wire type) pair has a slot. `dense(k)` is the slot of
    !> tag key k = field*8 + wire type for keys below 128 (fields 1 to 15);
    !> `keys`, sorted, and `kslots` give the others. A field of any other key
    !> gets slot 0 (unknown). `counts(slot)` is incremented for each field.
    pure subroutine pb_scan(in, dense, keys, kslots, first, last, counts, stat)
        type(pb_input), intent(inout) :: in
        integer, intent(in) :: dense(0:127)
        integer(int64), intent(in) :: keys(:)
        integer, intent(in) :: kslots(:)
        integer, intent(out) :: first, last
        integer, intent(inout) :: counts(:)
        integer, intent(out) :: stat
        integer :: why, n

        stat = PB_OK
        first = in%ntok + 1
        if (.not. allocated(in%tok_slot)) then
            n = max(64, (in%limit - in%pos + 1) / 16)
            allocate(in%tok_slot(n), in%tok_at(n), in%tok_val(n))
        end if
        do
            call scan_fast(in%data, in%pos, in%limit, dense, size(in%tok_slot), in%ntok, &
                           in%tok_slot, in%tok_at, in%tok_val, counts, why)
            select case (why)
            case (SCAN_DONE)
                exit
            case (SCAN_FULL)
                call grow_tokens(in)
            case default
                call scan_one(in, dense, keys, kslots, counts, stat)
                if (stat /= PB_OK .or. in%end_group /= 0) exit
            end select
        end do
        last = in%ntok
    end subroutine pb_scan

    !> The common cases of `pb_scan`, over plain arrays so that the compiler
    !> keeps positions in registers: one-byte tags of known fields with varint,
    !> fixed-size or length-delimited values. Stops at the limit (SCAN_DONE),
    !> when the token arrays are full (SCAN_FULL), or before any other field,
    !> or a malformed one (SCAN_SLOW), which `scan_one` handles.
    pure subroutine scan_fast(data, pos, limit, dense, cap, n, slot, at, val, counts, why)
        integer(int8), intent(in) :: data(*)
        integer, intent(inout) :: pos
        integer, intent(in) :: limit, dense(0:127), cap
        integer, intent(inout) :: n
        integer, intent(inout) :: slot(cap), at(cap)
        integer(int64), intent(inout) :: val(cap)
        integer, intent(inout) :: counts(*)
        integer, intent(out) :: why
        integer :: p, q, k, s, i
        integer(int64) :: t, b
        integer(int32) :: t32

        p = pos
        scan: do while (p <= limit)
            if (n == cap) then
                why = SCAN_FULL
                pos = p
                return
            end if
            k = data(p)
            if (k < 8) exit scan                ! multi-byte or invalid tag
            s = dense(k)
            if (s == 0) exit scan               ! unknown field or end-group tag
            q = p + 1                           ! start of the value
            select case (iand(k, 7))
            case (PB_WT_VARINT, PB_WT_LEN)
                t = 0
                do i = 0, 8                     ! up to 9 bytes; longer ones go to scan_one
                    if (q + i > limit) exit scan
                    b = data(q + i)
                    if (b >= 0) exit
                    t = ior(t, ishft(iand(b, 127_int64), 7*i))
                    if (i == 8) exit scan
                end do
                t = ior(t, ishft(b, 7*i))
                if (iand(k, 7) == PB_WT_LEN) then
                    if (t > limit - (q + i)) exit scan  ! truncated
                    t = ior(ishft(int(q + i + 1, int64), 32), t)
                    p = q + i + 1 + int(iand(t, MASK32))
                else
                    p = q + i + 1
                end if
            case (PB_WT_I64)
                if (.not. LITTLE_ENDIAN .or. limit - q < 7) exit scan
                t = transfer(data(q:q + 7), t)
                p = q + 8
            case (PB_WT_I32)
                if (.not. LITTLE_ENDIAN .or. limit - q < 3) exit scan
                t32 = transfer(data(q:q + 3), t32)
                t = iand(int(t32, int64), MASK32)
                p = q + 4
            case default                        ! groups
                exit scan
            end select
            n = n + 1
            slot(n) = s
            at(n) = q
            val(n) = t
            counts(s) = counts(s) + 1
        end do scan
        pos = p
        if (p > limit) then
            why = SCAN_DONE
        else
            why = SCAN_SLOW
        end if
    end subroutine scan_fast

    !> Scan one field of any kind (see `pb_scan`), or the end-group tag.
    pure subroutine scan_one(in, dense, keys, kslots, counts, stat)
        type(pb_input), intent(inout) :: in
        integer, intent(in) :: dense(0:127)
        integer(int64), intent(in) :: keys(:)
        integer, intent(in) :: kslots(:)
        integer, intent(inout) :: counts(:)
        integer, intent(out) :: stat
        integer :: start, slot, wt, n, lo, hi, mid
        integer(int32) :: field, v32
        integer(int64) :: key, t

        start = in%pos
        call pb_read_tag(in, field, wt, stat)
        if (stat /= PB_OK) return
        if (wt == PB_WT_EGROUP) then            ! end of the enclosing group
            in%end_group = field
            return
        end if
        key = int(field, int64) * 8 + wt
        slot = 0
        if (key < 128) then
            slot = dense(key)
        else
            lo = 1
            hi = size(keys)
            do while (lo <= hi)
                mid = (lo + hi) / 2
                if (keys(mid) < key) then
                    lo = mid + 1
                else if (keys(mid) > key) then
                    hi = mid - 1
                else
                    slot = kslots(mid)
                    exit
                end if
            end do
        end if
        if (in%ntok == size(in%tok_slot)) call grow_tokens(in)
        n = in%ntok + 1
        in%ntok = n
        in%tok_slot(n) = slot
        in%tok_val(n) = 0
        if (slot == 0) then
            in%tok_at(n) = start
            call pb_skip_field(in, field, wt, stat)
            return
        end if
        counts(slot) = counts(slot) + 1
        in%tok_at(n) = in%pos
        select case (wt)
        case (PB_WT_VARINT)
            call pb_read_varint(in, t, stat)
            in%tok_val(n) = t
        case (PB_WT_I64)
            call pb_read_fixed64(in, t, stat)
            in%tok_val(n) = t
        case (PB_WT_I32)
            call pb_read_fixed32(in, v32, stat)
            in%tok_val(n) = iand(int(v32, int64), MASK32)
        case (PB_WT_LEN)
            call pb_read_length(in, lo, stat)
            if (stat /= PB_OK) return
            in%tok_val(n) = ior(ishft(int(in%pos, int64), 32), int(lo, int64))
            in%pos = in%pos + lo
        case default                            ! start group: tok_at is its body
            call pb_skip_field(in, field, wt, stat)
        end select
    end subroutine scan_one

    pure subroutine grow_tokens(in)
        type(pb_input), intent(inout) :: in
        integer, allocatable :: ti(:)
        integer(int64), allocatable :: tv(:)
        integer :: n
        n = size(in%tok_slot)
        allocate(ti(2*n))
        ti(1:n) = in%tok_slot
        call move_alloc(ti, in%tok_slot)
        allocate(ti(2*n))
        ti(1:n) = in%tok_at
        call move_alloc(ti, in%tok_at)
        allocate(tv(2*n))
        tv(1:n) = in%tok_val
        call move_alloc(tv, in%tok_val)
    end subroutine grow_tokens


    !> Enter the embedded message of a length-delimited token with value `v`
    !> (see `pb_scan`). Leave it with `pb_leave_message`.
    pure subroutine pb_enter_token(in, v, old_limit, stat)
        type(pb_input), intent(inout) :: in
        integer(int64), intent(in) :: v
        integer, intent(out) :: old_limit
        integer, intent(out) :: stat
        old_limit = in%limit
        if (in%depth >= in%recursion_limit) then
            stat = PB_ERR_RECURSION
            return
        end if
        in%pos = int(ishft(v, -32))
        in%limit = in%pos + int(iand(v, MASK32)) - 1
        in%depth = in%depth + 1
        stat = PB_OK
    end subroutine pb_enter_token

    !> Append to `unknown` the tag of tag key `key` (field*8 + wire type)
    !> followed by the input from `start` up to the current position.
    pure subroutine pb_keep_raw_field(in, key, start, unknown)
        type(pb_input), intent(in) :: in
        integer(int64), intent(in) :: key
        integer, intent(in) :: start
        integer(int8), allocatable, intent(inout) :: unknown(:)
        integer(int8) :: tag(10)
        integer(int64) :: v
        integer :: n
        v = key
        n = 0
        do
            n = n + 1
            if (v < 128) then
                tag(n) = int(v, int8)
                exit
            end if
            tag(n) = int(ior(iand(v, 127_int64), 128_int64) - 256, int8)
            v = ishft(v, -7)
        end do
        if (allocated(unknown)) then
            unknown = [unknown, tag(1:n), in%data(start:in%pos - 1)]
        else
            unknown = [tag(1:n), in%data(start:in%pos - 1)]
        end if
    end subroutine pb_keep_raw_field

    !> Append the bytes from index `start` up to the current position to
    !> `unknown`. Used for map entries whose closed-enum value is unknown: the
    !> whole entry is kept, as upstream does.
    pure subroutine pb_keep_raw(in, start, unknown)
        type(pb_input), intent(in) :: in
        integer, intent(in) :: start
        integer(int8), allocatable, intent(inout) :: unknown(:)
        if (allocated(unknown)) then
            unknown = [unknown, in%data(start:in%pos - 1)]
        else
            unknown = in%data(start:in%pos - 1)
        end if
    end subroutine pb_keep_raw

    !> Append a varint field to `unknown`. Used for proto2 closed enums, whose
    !> unrecognised values are kept as unknown fields.
    pure subroutine pb_add_unknown_varint(unknown, field, v)
        integer(int8), allocatable, intent(inout) :: unknown(:)
        integer(int32), intent(in) :: field
        integer(int64), intent(in) :: v
        type(pb_output) :: out
        call pb_write_tag(out, field, PB_WT_VARINT)
        call pb_write_varint(out, v)
        if (allocated(unknown)) then
            unknown = [unknown, out%bytes()]
        else
            unknown = out%bytes()
        end if
    end subroutine pb_add_unknown_varint

end module pb_message_mod
