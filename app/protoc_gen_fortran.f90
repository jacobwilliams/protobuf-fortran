!> protoc plugin: reads a CodeGeneratorRequest on stdin and writes a
!> CodeGeneratorResponse with one Fortran module per .proto file to stdout.
!>
!>     protoc --plugin=protoc-gen-fortran=<path> --fortran_out=<dir> foo.proto
program protoc_gen_fortran
    use pb_runtime
    use google_protobuf_compiler_plugin_pb, only: code_generator_request, code_generator_response
    use pbgen_generator, only: generate
    implicit none

    type(code_generator_request) :: req
    type(code_generator_response) :: resp
    integer(int8), allocatable :: bytes(:)
    character(len=:), allocatable :: msg
    character(len=32) :: arg
    integer :: stat

    if (command_argument_count() > 0) then
        call get_command_argument(1, arg)
        if (arg == '--version') then
            write(*, '(a)') 'protoc-gen-fortran 0.1.0'
        else
            write(*, '(a)') 'protoc-gen-fortran is a protoc plugin; run it through protoc:'
            write(*, '(a)') '  protoc --plugin=protoc-gen-fortran=<path> --fortran_out=<dir> file.proto'
        end if
        stop
    end if

    call pb_read_stdin(bytes, stat)
    if (stat /= PB_OK) error stop 'protoc-gen-fortran: cannot read standard input'
    call req%parse(bytes, stat, msg)
    if (stat /= PB_OK) error stop 'protoc-gen-fortran: invalid CodeGeneratorRequest'
    call generate(req, resp)
    call pb_write_stdout(resp%serialize(), stat)
    if (stat /= PB_OK) error stop 'protoc-gen-fortran: cannot write standard output'
end program protoc_gen_fortran
