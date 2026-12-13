!> Growable output buffer and bounds-checked input cursor.
module pb_buffer
    use pb_kinds
    implicit none
    private

    integer, parameter :: INITIAL_CAPACITY = 64

    !> Output buffer. Bytes are appended; storage grows by doubling.
    type, public :: pb_output
        integer(int8), allocatable :: data(:)
        integer :: n = 0   !! number of bytes written
    contains
        procedure :: reserve   => output_reserve
        procedure :: put_byte  => output_put_byte
        procedure :: put_bytes => output_put_bytes
        procedure :: bytes     => output_bytes
        procedure :: clear     => output_clear
    end type pb_output

    !> Input cursor over a byte array. `pos` is the index of the next byte;
    !> `limit` is the index of the last byte that may be read, which is
    !> lowered while parsing a length-delimited submessage.
    type, public :: pb_input
        integer(int8), allocatable :: data(:)
        integer :: pos   = 1
        integer :: limit = 0
        integer :: depth = 0   !! current nesting depth
        !> Set by a generated `parse_from` that stopped at an end-group tag:
        !> the field number of that tag (0 if parsing stopped at the limit).
        integer :: end_group = 0
        integer :: recursion_limit = PB_DEFAULT_RECURSION_LIMIT
        !> Set while a generated `parse_from` should replace the message's
        !> contents instead of merging into them, reusing its allocated storage
        !> (repeated fields are refilled from the first element). `parse` sets
        !> it; generated code sets it for each nested message.
        logical :: reuse = .false.
        !> Fields read by `pb_scan`: a stack of tokens shared by the nested
        !> messages being parsed, `ntok` in use. For each field, `tok_slot` is
        !> its slot (0: unknown field); `tok_at` the position after its tag (of
        !> the tag, for an unknown field); `tok_val` its value: a varint's value,
        !> a fixed-size value's bits (zero-extended), or for a length-delimited
        !> field the position of its body times 2**32 plus its length.
        integer, allocatable :: tok_slot(:), tok_at(:)
        integer(int64), allocatable :: tok_val(:)
        integer :: ntok = 0
    contains
        procedure :: init       => input_init
        procedure :: remaining  => input_remaining
        procedure :: at_end     => input_at_end
        procedure :: push_limit => input_push_limit
        procedure :: pop_limit  => input_pop_limit
    end type pb_input

contains

    ! ---- output ------------------------------------------------------------

    !> Ensure room for at least `extra` more bytes.
    pure subroutine output_reserve(self, extra)
        class(pb_output), intent(inout) :: self
        integer, intent(in) :: extra
        integer(int8), allocatable :: tmp(:)
        integer :: needed, cap

        needed = self%n + extra
        if (.not. allocated(self%data)) then
            allocate(self%data(max(INITIAL_CAPACITY, needed)))
            return
        end if
        cap = size(self%data)
        if (needed <= cap) return
        do while (cap < needed)
            cap = 2*cap
        end do
        allocate(tmp(cap))
        tmp(1:self%n) = self%data(1:self%n)
        call move_alloc(tmp, self%data)
    end subroutine output_reserve

    !> Append one byte.
    pure subroutine output_put_byte(self, b)
        class(pb_output), intent(inout) :: self
        integer(int8), intent(in) :: b
        call self%reserve(1)
        self%n = self%n + 1
        self%data(self%n) = b
    end subroutine output_put_byte

    !> Append bytes.
    pure subroutine output_put_bytes(self, b)
        class(pb_output), intent(inout) :: self
        integer(int8), intent(in) :: b(:)
        integer :: m
        m = size(b)
        if (m == 0) return
        call self%reserve(m)
        self%data(self%n+1:self%n+m) = b
        self%n = self%n + m
    end subroutine output_put_bytes

    !> Copy of the bytes written so far.
    pure function output_bytes(self) result(b)
        class(pb_output), intent(in) :: self
        integer(int8), allocatable :: b(:)
        if (allocated(self%data)) then
            b = self%data(1:self%n)
        else
            allocate(b(0))
        end if
    end function output_bytes

    !> Forget the contents but keep the storage.
    pure subroutine output_clear(self)
        class(pb_output), intent(inout) :: self
        self%n = 0
    end subroutine output_clear

    ! ---- input -------------------------------------------------------------

    !> Start reading `bytes` (copied) from the beginning, with no limit beyond their end.
    pure subroutine input_init(self, bytes)
        class(pb_input), intent(inout) :: self
        integer(int8), intent(in) :: bytes(:)
        self%data  = bytes
        self%pos   = 1
        self%limit = size(bytes)
        self%depth = 0
        self%end_group = 0
        self%reuse = .false.
        self%ntok = 0
    end subroutine input_init

    !> Bytes left before the current limit.
    elemental integer function input_remaining(self) result(r)
        class(pb_input), intent(in) :: self
        r = self%limit - self%pos + 1
    end function input_remaining

    !> True when no bytes are left before the current limit.
    elemental logical function input_at_end(self)
        class(pb_input), intent(in) :: self
        input_at_end = self%pos > self%limit
    end function input_at_end

    !> Restrict reading to the next `length` bytes. The previous limit is
    !> returned in `old_limit` and must be restored with `pop_limit`.
    pure subroutine input_push_limit(self, length, old_limit, stat)
        class(pb_input), intent(inout) :: self
        integer, intent(in) :: length
        integer, intent(out) :: old_limit
        integer, intent(out) :: stat
        old_limit = self%limit
        if (length < 0 .or. length > self%remaining()) then
            stat = PB_ERR_TRUNCATED
            return
        end if
        self%limit = self%pos + length - 1
        stat = PB_OK
    end subroutine input_push_limit

    !> Restore the limit returned by `push_limit`.
    pure subroutine input_pop_limit(self, old_limit)
        class(pb_input), intent(inout) :: self
        integer, intent(in) :: old_limit
        self%limit = old_limit
    end subroutine input_pop_limit

end module pb_buffer
