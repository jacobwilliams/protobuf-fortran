!> Umbrella module: `use pb_runtime` gives access to the whole runtime.
module pb_runtime
    use pb_kinds
    use pb_buffer
    use pb_wire
    use pb_repeated
    use pb_packed
    use pb_message_mod
    use pb_stdio
    implicit none
    public
end module pb_runtime
