!> Kind parameters, wire types, limits and status codes shared by the runtime.
module pb_kinds
    use, intrinsic :: iso_fortran_env, only: int8, int32, int64, real32, real64
    implicit none
    private

    public :: int8, int32, int64, real32, real64

    ! Wire types (https://protobuf.dev/programming-guides/encoding/)
    integer, parameter, public :: PB_WT_VARINT = 0
    integer, parameter, public :: PB_WT_I64    = 1
    integer, parameter, public :: PB_WT_LEN    = 2
    integer, parameter, public :: PB_WT_SGROUP = 3
    integer, parameter, public :: PB_WT_EGROUP = 4
    integer, parameter, public :: PB_WT_I32    = 5

    ! Field number limits
    integer(int32), parameter, public :: PB_FIELD_MIN = 1
    integer(int32), parameter, public :: PB_FIELD_MAX = 536870911   ! 2**29 - 1
    integer(int32), parameter, public :: PB_RESERVED_FIRST = 19000
    integer(int32), parameter, public :: PB_RESERVED_LAST  = 19999

    !> Host byte order: true on little-endian hosts (detected at compile time).
    logical, parameter, public :: PB_LITTLE_ENDIAN = transfer([1_int8, 0_int8, 0_int8, 0_int8], 0_int32) == 1

    !> Default limit on message/group nesting while parsing (same as upstream).
    integer, parameter, public :: PB_DEFAULT_RECURSION_LIMIT = 100

    ! Status codes. Zero is success; every error is positive.
    integer, parameter, public :: PB_OK                 = 0
    integer, parameter, public :: PB_ERR_TRUNCATED      = 1  !! input ended in the middle of a value
    integer, parameter, public :: PB_ERR_VARINT         = 2  !! varint longer than 10 bytes
    integer, parameter, public :: PB_ERR_TAG            = 3  !! invalid tag or field number
    integer, parameter, public :: PB_ERR_WIRE_TYPE      = 4  !! invalid or unexpected wire type
    integer, parameter, public :: PB_ERR_LENGTH         = 5  !! negative or out-of-range length
    integer, parameter, public :: PB_ERR_GROUP          = 6  !! unbalanced start/end group
    integer, parameter, public :: PB_ERR_RECURSION      = 7  !! nesting deeper than the limit
    integer, parameter, public :: PB_ERR_MISSING_REQUIRED = 8 !! proto2 required field not set
    integer, parameter, public :: PB_ERR_IO             = 9  !! file or stream I/O failure

    public :: pb_error_message

contains

    !> Human-readable text for a status code.
    pure function pb_error_message(stat) result(msg)
        integer, intent(in) :: stat
        character(len=:), allocatable :: msg
        select case (stat)
        case (PB_OK);               msg = 'success'
        case (PB_ERR_TRUNCATED);    msg = 'truncated input'
        case (PB_ERR_VARINT);       msg = 'malformed varint'
        case (PB_ERR_TAG);          msg = 'invalid tag or field number'
        case (PB_ERR_WIRE_TYPE);    msg = 'invalid wire type'
        case (PB_ERR_LENGTH);       msg = 'invalid length'
        case (PB_ERR_GROUP);        msg = 'unbalanced group'
        case (PB_ERR_RECURSION);    msg = 'recursion limit exceeded'
        case (PB_ERR_MISSING_REQUIRED); msg = 'required field missing'
        case (PB_ERR_IO);           msg = 'I/O error'
        case default;               msg = 'unknown error'
        end select
    end function pb_error_message

end module pb_kinds
