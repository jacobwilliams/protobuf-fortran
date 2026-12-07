!> Hand-written reference for the code `protoc-gen-fortran` will generate from
!> test/protos/sample.proto. Phase 3 must produce code equivalent to this.
!>
!> Conventions (the generator's target style):
!>
!> * Module `<package>_<file>_pb`; one derived type per message, extending
!>   `pb_message`. Names are snake_case: `Sample` -> `sample`,
!>   `Sample.CountsEntry` -> `sample_counts_entry`.
!> * Fields are plain public components named after the proto field.
!> * Unallocated `string` / `bytes` components mean "empty".
!> * Singular message fields are `allocatable`; allocated means present.
!> * `optional` scalars get a `has_<name>` logical.
!> * A oneof gets `<oneof>_case` plus one component per member; the case
!>   constants are `<MESSAGE>_<ONEOF>_<MEMBER>` and equal the field number.
!> * Enum fields are `integer(int32)`; values are named constants. Unknown
!>   values are kept (proto3 open enums).
!> * Repeated fields are allocatable rank-1 arrays, exactly sized after parsing.
!>   Repeated strings use `pb_string`, repeated bytes `pb_bytes`.
!> * Maps are arrays of entry types; parsing a duplicate key replaces the value.
module pbtest_sample_pb
    use pb_runtime
    implicit none
    private

    ! enum pbtest.Color
    integer(int32), parameter, public :: COLOR_UNSPECIFIED = 0
    integer(int32), parameter, public :: RED = 1

    ! oneof pbtest.Sample.pick
    integer, parameter, public :: SAMPLE_PICK_NOT_SET = 0
    integer, parameter, public :: SAMPLE_PICK_A       = 13
    integer, parameter, public :: SAMPLE_PICK_B_MSG   = 14

    !> pbtest.Sample.CountsEntry (map<string, int32> counts)
    type, extends(pb_message), public :: sample_counts_entry
        character(len=:), allocatable :: key
        integer(int32) :: value = 0
    contains
        procedure :: serialize_to => sample_counts_entry_serialize_to
        procedure :: parse_from   => sample_counts_entry_parse_from
        procedure :: byte_size    => sample_counts_entry_byte_size
        procedure :: clear        => sample_counts_entry_clear
    end type sample_counts_entry

    !> pbtest.Sample
    type, extends(pb_message), public :: sample
        integer(int32) :: i32 = 0
        integer(int64) :: s64 = 0
        integer(int64) :: f32 = 0                  !! fixed32 (unsigned, 0..2**32-1)
        real(real64) :: d = 0
        logical :: b = .false.
        character(len=:), allocatable :: s
        integer(int8), allocatable :: raw(:)
        integer(int32) :: color = COLOR_UNSPECIFIED
        type(sample), allocatable :: child
        integer(int32), allocatable :: nums(:)
        type(pb_string), allocatable :: tags(:)
        integer(int64) :: maybe = 0
        logical :: has_maybe = .false.
        integer :: pick_case = SAMPLE_PICK_NOT_SET
        character(len=:), allocatable :: a         !! oneof pick
        type(sample), allocatable :: b_msg         !! oneof pick
        type(sample_counts_entry), allocatable :: counts(:)
    contains
        procedure :: serialize_to => sample_serialize_to
        procedure :: parse_from   => sample_parse_from
        procedure :: byte_size    => sample_byte_size
        procedure :: clear        => sample_clear
    end type sample

contains

    ! =======================================================================
    !  sample_counts_entry
    ! =======================================================================

    !> Map entries always write both key and value, as upstream does.
    recursive subroutine sample_counts_entry_serialize_to(self, out)
        class(sample_counts_entry), intent(in) :: self
        type(pb_output), intent(inout) :: out
        call pb_write_tag(out, 1_int32, PB_WT_LEN)
        call pb_write_string(out, pb_str(self%key))
        call pb_write_tag(out, 2_int32, PB_WT_VARINT)
        call pb_write_int32(out, self%value)
    end subroutine sample_counts_entry_serialize_to

    recursive integer function sample_counts_entry_byte_size(self) result(n)
        class(sample_counts_entry), intent(in) :: self
        n = pb_tag_size(1_int32) + pb_bytes_size(pb_len(self%key)) &
          + pb_tag_size(2_int32) + pb_int32_size(self%value)
    end function sample_counts_entry_byte_size

    recursive subroutine sample_counts_entry_parse_from(self, in, stat)
        class(sample_counts_entry), intent(inout) :: self
        type(pb_input), intent(inout) :: in
        integer, intent(out) :: stat
        integer(int32) :: field
        integer :: wt
        stat = PB_OK
        do while (.not. in%at_end())
            call pb_read_tag(in, field, wt, stat)
            if (stat /= PB_OK) exit
            if (field == 1 .and. wt == PB_WT_LEN) then
                call pb_read_string(in, self%key, stat, check_utf8=.true.)
            else if (field == 2 .and. wt == PB_WT_VARINT) then
                call pb_read_int32(in, self%value, stat)
            else
                call pb_skip_field(in, field, wt, stat)   ! unknown fields in map entries are dropped
            end if
            if (stat /= PB_OK) exit
        end do
    end subroutine sample_counts_entry_parse_from

    recursive subroutine sample_counts_entry_clear(self)
        class(sample_counts_entry), intent(inout) :: self
        if (allocated(self%key)) deallocate(self%key)
        self%value = 0
        if (allocated(self%unknown_fields)) deallocate(self%unknown_fields)
    end subroutine sample_counts_entry_clear

    !> Insert `entry` into `counts(1:n)`, replacing an existing entry with the same key.
    subroutine sample_counts_put(counts, n, entry)
        type(sample_counts_entry), allocatable, intent(inout) :: counts(:)
        integer, intent(inout) :: n
        type(sample_counts_entry), intent(in) :: entry
        type(sample_counts_entry), allocatable :: tmp(:)
        integer :: i
        do i = 1, n
            if (pb_str(counts(i)%key) == pb_str(entry%key) .and. &
                pb_len(counts(i)%key) == pb_len(entry%key)) then
                counts(i)%value = entry%value
                return
            end if
        end do
        if (.not. allocated(counts)) allocate(counts(8))
        if (n >= size(counts)) then
            allocate(tmp(max(8, 2*size(counts))))
            tmp(1:n) = counts(1:n)
            call move_alloc(tmp, counts)
        end if
        n = n + 1
        counts(n) = entry
    end subroutine sample_counts_put

    ! =======================================================================
    !  sample
    ! =======================================================================

    recursive subroutine sample_serialize_to(self, out)
        class(sample), intent(in) :: self
        type(pb_output), intent(inout) :: out
        integer :: i

        if (self%i32 /= 0) then
            call pb_write_tag(out, 1_int32, PB_WT_VARINT)
            call pb_write_int32(out, self%i32)
        end if
        if (self%s64 /= 0) then
            call pb_write_tag(out, 2_int32, PB_WT_VARINT)
            call pb_write_sint64(out, self%s64)
        end if
        if (self%f32 /= 0) then
            call pb_write_tag(out, 3_int32, PB_WT_I32)
            call pb_write_fixed32(out, pb_low32(self%f32))
        end if
        if (transfer(self%d, 0_int64) /= 0) then   ! -0.0 is not the default
            call pb_write_tag(out, 4_int32, PB_WT_I64)
            call pb_write_double(out, self%d)
        end if
        if (self%b) then
            call pb_write_tag(out, 5_int32, PB_WT_VARINT)
            call pb_write_bool(out, self%b)
        end if
        if (pb_len(self%s) > 0) then
            call pb_write_tag(out, 6_int32, PB_WT_LEN)
            call pb_write_string(out, self%s)
        end if
        if (pb_size(self%raw) > 0) then
            call pb_write_tag(out, 7_int32, PB_WT_LEN)
            call pb_write_bytes(out, self%raw)
        end if
        if (self%color /= 0) then
            call pb_write_tag(out, 8_int32, PB_WT_VARINT)
            call pb_write_int32(out, self%color)
        end if
        if (allocated(self%child)) call pb_write_message(out, 9_int32, self%child)
        if (allocated(self%nums)) then
            if (size(self%nums) > 0) then
                call pb_write_tag(out, 10_int32, PB_WT_LEN)
                call pb_write_length(out, sum(pb_int32_size(self%nums)))
                do i = 1, size(self%nums)
                    call pb_write_int32(out, self%nums(i))
                end do
            end if
        end if
        if (allocated(self%tags)) then
            do i = 1, size(self%tags)
                call pb_write_tag(out, 11_int32, PB_WT_LEN)
                call pb_write_string(out, pb_str(self%tags(i)%s))
            end do
        end if
        if (self%has_maybe) then
            call pb_write_tag(out, 12_int32, PB_WT_VARINT)
            call pb_write_int64(out, self%maybe)
        end if
        select case (self%pick_case)
        case (SAMPLE_PICK_A)
            call pb_write_tag(out, 13_int32, PB_WT_LEN)
            call pb_write_string(out, pb_str(self%a))
        case (SAMPLE_PICK_B_MSG)
            if (allocated(self%b_msg)) then
                call pb_write_message(out, 14_int32, self%b_msg)
            else
                call pb_write_tag(out, 14_int32, PB_WT_LEN)   ! set but empty
                call pb_write_length(out, 0)
            end if
        end select
        if (allocated(self%counts)) then
            do i = 1, size(self%counts)
                call pb_write_message(out, 15_int32, self%counts(i))
            end do
        end if
        if (allocated(self%unknown_fields)) call out%put_bytes(self%unknown_fields)
    end subroutine sample_serialize_to

    recursive integer function sample_byte_size(self) result(n)
        class(sample), intent(in) :: self
        integer :: i

        n = 0
        if (self%i32 /= 0) n = n + 1 + pb_int32_size(self%i32)
        if (self%s64 /= 0) n = n + 1 + pb_sint64_size(self%s64)
        if (self%f32 /= 0) n = n + 1 + 4
        if (transfer(self%d, 0_int64) /= 0) n = n + 1 + 8
        if (self%b) n = n + 1 + 1
        if (pb_len(self%s) > 0) n = n + 1 + pb_bytes_size(len(self%s))
        if (pb_size(self%raw) > 0) n = n + 1 + pb_bytes_size(size(self%raw))
        if (self%color /= 0) n = n + 1 + pb_int32_size(self%color)
        if (allocated(self%child)) n = n + pb_message_field_size(9_int32, self%child)
        if (allocated(self%nums)) then
            if (size(self%nums) > 0) n = n + 1 + pb_bytes_size(sum(pb_int32_size(self%nums)))
        end if
        if (allocated(self%tags)) then
            do i = 1, size(self%tags)
                n = n + 1 + pb_bytes_size(pb_len(self%tags(i)%s))
            end do
        end if
        if (self%has_maybe) n = n + 1 + pb_varint_size(self%maybe)
        select case (self%pick_case)
        case (SAMPLE_PICK_A)
            n = n + 1 + pb_bytes_size(pb_len(self%a))
        case (SAMPLE_PICK_B_MSG)
            if (allocated(self%b_msg)) then
                n = n + pb_message_field_size(14_int32, self%b_msg)
            else
                n = n + 1 + 1
            end if
        end select
        if (allocated(self%counts)) then
            do i = 1, size(self%counts)
                n = n + pb_message_field_size(15_int32, self%counts(i))
            end do
        end if
        if (allocated(self%unknown_fields)) n = n + size(self%unknown_fields)
    end function sample_byte_size

    !> Merge fields from `in` into `self`: scalars are overwritten, repeated
    !> fields appended, messages merged, map entries inserted or replaced.
    !> A known field with an unexpected wire type is kept as an unknown field.
    recursive subroutine sample_parse_from(self, in, stat)
        class(sample), intent(inout) :: self
        type(pb_input), intent(inout) :: in
        integer, intent(out) :: stat
        integer(int32) :: field, t32
        integer :: wt, start, n, old_limit
        integer :: n_nums, n_tags, n_counts
        logical :: known
        character(len=:), allocatable :: str
        type(sample_counts_entry) :: entry

        n_nums = 0;   if (allocated(self%nums))   n_nums   = size(self%nums)
        n_tags = 0;   if (allocated(self%tags))   n_tags   = size(self%tags)
        n_counts = 0; if (allocated(self%counts)) n_counts = size(self%counts)

        stat = PB_OK
        do while (.not. in%at_end())
            start = in%pos
            call pb_read_tag(in, field, wt, stat)
            if (stat /= PB_OK) exit
            known = .true.
            select case (field)
            case (1)
                known = wt == PB_WT_VARINT
                if (known) call pb_read_int32(in, self%i32, stat)
            case (2)
                known = wt == PB_WT_VARINT
                if (known) call pb_read_sint64(in, self%s64, stat)
            case (3)
                known = wt == PB_WT_I32
                if (known) then
                    call pb_read_fixed32(in, t32, stat)
                    self%f32 = pb_u32(t32)
                end if
            case (4)
                known = wt == PB_WT_I64
                if (known) call pb_read_double(in, self%d, stat)
            case (5)
                known = wt == PB_WT_VARINT
                if (known) call pb_read_bool(in, self%b, stat)
            case (6)
                known = wt == PB_WT_LEN
                if (known) call pb_read_string(in, self%s, stat, check_utf8=.true.)
            case (7)
                known = wt == PB_WT_LEN
                if (known) call pb_read_bytes(in, self%raw, stat)
            case (8)
                known = wt == PB_WT_VARINT
                if (known) call pb_read_int32(in, self%color, stat)
            case (9)
                known = wt == PB_WT_LEN
                if (known) then
                    if (.not. allocated(self%child)) allocate(self%child)
                    call pb_read_message(in, self%child, stat)
                end if
            case (10)
                if (wt == PB_WT_LEN) then
                    call pb_read_length(in, n, stat)
                    if (stat /= PB_OK) exit
                    call in%push_limit(n, old_limit, stat)
                    do while (stat == PB_OK .and. .not. in%at_end())
                        call pb_read_int32(in, t32, stat)
                        if (stat == PB_OK) call pb_push(self%nums, n_nums, t32)
                    end do
                    call in%pop_limit(old_limit)
                else if (wt == PB_WT_VARINT) then
                    call pb_read_int32(in, t32, stat)
                    if (stat == PB_OK) call pb_push(self%nums, n_nums, t32)
                else
                    known = .false.
                end if
            case (11)
                known = wt == PB_WT_LEN
                if (known) then
                    call pb_read_string(in, str, stat, check_utf8=.true.)
                    if (stat == PB_OK) call pb_push(self%tags, n_tags, str)
                end if
            case (12)
                known = wt == PB_WT_VARINT
                if (known) then
                    call pb_read_int64(in, self%maybe, stat)
                    self%has_maybe = .true.
                end if
            case (13)
                known = wt == PB_WT_LEN
                if (known) then
                    call sample_clear_pick(self)
                    self%pick_case = SAMPLE_PICK_A
                    call pb_read_string(in, self%a, stat, check_utf8=.true.)
                end if
            case (14)
                known = wt == PB_WT_LEN
                if (known) then
                    if (self%pick_case /= SAMPLE_PICK_B_MSG) then
                        call sample_clear_pick(self)
                        self%pick_case = SAMPLE_PICK_B_MSG
                    end if
                    if (.not. allocated(self%b_msg)) allocate(self%b_msg)
                    call pb_read_message(in, self%b_msg, stat)
                end if
            case (15)
                known = wt == PB_WT_LEN
                if (known) then
                    call entry%clear()
                    call pb_read_message(in, entry, stat)
                    if (stat == PB_OK) call sample_counts_put(self%counts, n_counts, entry)
                end if
            case default
                known = .false.
            end select
            if (.not. known) call pb_keep_unknown(in, start, field, wt, self%unknown_fields, stat)
            if (stat /= PB_OK) exit
        end do

        call pb_shrink(self%nums, n_nums)
        call pb_shrink(self%tags, n_tags)
        if (.not. allocated(self%counts)) allocate(self%counts(0))
        if (size(self%counts) /= n_counts) self%counts = self%counts(1:n_counts)
    end subroutine sample_parse_from

    !> Unset oneof `pick` and release its members.
    subroutine sample_clear_pick(self)
        class(sample), intent(inout) :: self
        self%pick_case = SAMPLE_PICK_NOT_SET
        if (allocated(self%a)) deallocate(self%a)
        if (allocated(self%b_msg)) deallocate(self%b_msg)
    end subroutine sample_clear_pick

    recursive subroutine sample_clear(self)
        class(sample), intent(inout) :: self
        self%i32 = 0
        self%s64 = 0
        self%f32 = 0
        self%d = 0
        self%b = .false.
        if (allocated(self%s)) deallocate(self%s)
        if (allocated(self%raw)) deallocate(self%raw)
        self%color = COLOR_UNSPECIFIED
        if (allocated(self%child)) deallocate(self%child)
        if (allocated(self%nums)) deallocate(self%nums)
        if (allocated(self%tags)) deallocate(self%tags)
        self%maybe = 0
        self%has_maybe = .false.
        call sample_clear_pick(self)
        if (allocated(self%counts)) deallocate(self%counts)
        if (allocated(self%unknown_fields)) deallocate(self%unknown_fields)
    end subroutine sample_clear

end module pbtest_sample_pb
