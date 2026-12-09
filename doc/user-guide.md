# User guide

This guide shows how to use protobuf-fortran in a Fortran program: add the library, generate code from a `.proto` file, and read and write messages. [generated-code.md](generated-code.md) is the reference for what the generated modules contain. The API reference is built with FORD (`pixi run -e docs docs`, then open `build/doc/index.html`).

The examples come from [example/](../example/), which you can run from a clone of this repository:

```sh
pixi run fpm run --example station_file
pixi run fpm run --example delimited
```

## Setup

You need a Fortran compiler, [fpm](https://fpm.fortran-lang.org) and `protoc` (from a protobuf release, conda-forge, Homebrew or a Linux distribution). pixi is used to develop this library, but your project does not need it.

**1. Add the library** to your project's `fpm.toml`:

```toml
[dependencies]
protobuf-fortran = { git = "https://github.com/jacobwilliams/protobuf-fortran" }
```

**2. Build the plugin** once. `fpm install` puts `protoc-gen-fortran` in `~/.local/bin`; if that directory is on your `PATH`, `protoc` finds the plugin by its name:

```sh
git clone https://github.com/jacobwilliams/protobuf-fortran
cd protobuf-fortran
fpm install --profile release
```

To install it elsewhere, use `--prefix <dir>` and pass `--plugin=protoc-gen-fortran=<dir>/bin/protoc-gen-fortran` to `protoc`.

**3. Generate code** into your project's `src/`:

```sh
protoc --fortran_out=src/generated -I protos protos/weather.proto
```

`weather.proto` becomes `src/generated/weather_pb.f90` with the module `weather_weather_pb` (package `weather`, file `weather`). fpm compiles it with the rest of your sources. fpm cannot run `protoc` itself, so run it again whenever a `.proto` changes and commit the generated files, as you would any other source.

## Writing a message

Message fields are public components. You assign them directly:

```fortran
use pb_runtime, only: int8, int64, real64
use weather_weather_pb, only: station, reading, station_tags_entry, CLEAR, &
    STATION_POWER_BATTERY_VOLTS

type(station) :: s
integer(int8), allocatable :: bytes(:)

s%id = 'KBOS'                        ! string: character(len=:), allocatable
allocate(s%location)                 ! a message field is present when allocated
s%location%lat = 42.3656_real64

allocate(s%readings(2))              ! repeated message: an allocatable array
s%readings(1)%temperature = -3.5_real64
s%readings(1)%sky = CLEAR            ! enum values are integer parameters
s%readings(1)%wind = 4.1_real64
s%readings(1)%has_wind = .true.      ! `optional` field: set has_ yourself
s%readings(2)%rain_mm = [0.2, 0.0, 0.6]

s%tags = [station_tags_entry(key='network', value='ASOS')]   ! map: array of entries

s%power_case = STATION_POWER_BATTERY_VOLTS   ! oneof: set the case and the member
s%battery_volts = 12.6_real64

bytes = s%serialize()
```

A few rules:

- **Presence.** A plain proto3 scalar is written only if it is not zero, `.false.` or empty. An `optional` (or proto2) scalar is written when its `has_<name>` flag is `.true.`. A message field is written when it is allocated. Exactly one oneof member is written: the one that `<oneof>_case` names.
- **Unsigned integers.** `uint32` and `fixed32` are `integer(int64)`. `uint64` and `fixed64` are `integer(int64)` holding the bit pattern, so values above 2⁶³−1 read as negative.
- **Repeated strings and bytes** are arrays of `pb_string` (component `%s`) and `pb_bytes` (component `%b`), because Fortran has no arrays of strings of different lengths: `m%names = [pb_string('a'), pb_string('bc')]`.
- **Maps** are arrays of entry types with `%key` and `%value`. Writing the same key twice is allowed on the wire. When parsing, the last value wins and the array ends up with one entry per key. Entry order is not preserved by other implementations, so don't rely on it.
- `serialize` never fails. It does not check proto2 `required` fields; call `m%is_initialized()` first if you need that.

## Reading a message

```fortran
use pb_runtime, only: PB_OK
type(station) :: s
character(len=:), allocatable :: errmsg
integer :: stat

call s%parse(bytes, stat, errmsg)
if (stat /= PB_OK) error stop 'cannot read station: ' // errmsg
```

`parse` replaces the message's contents: the result is the same as clearing it and then reading every field. It keeps the storage the message already holds (arrays, their elements, strings of the same length) and fills it again, so reading many similar messages into one variable in a loop is much faster than using a new variable each time. It never stops the program, whatever the input: on malformed data `stat` is one of the `PB_ERR_*` codes from `pb_kinds`, and `errmsg` (optional) or `pb_error_message(stat)` describes it. After an error, the fields read before it are kept, but the message as a whole should not be trusted.

After a successful parse:

- every repeated field and map is allocated, possibly with size 0, so `size(m%readings)` is always valid;
- string and bytes fields that were absent stay unallocated. Use `allocated(m%id)` to tell, or `pb_len`/`pb_str` from `pb_runtime`, which treat unallocated as empty;
- fields this program's `.proto` doesn't know (for example, ones added by a newer version of the sender) are kept in `m%unknown_fields` and written back by `serialize`.

Nesting deeper than 100 levels is rejected with `PB_ERR_RECURSION`, as in the C++ library.

**proto2 `required` fields.** If one is missing, `parse` returns `PB_ERR_MISSING_REQUIRED` and `errmsg` names it (for example `required field missing: location.lat`). The fields that were read are kept. Pass `partial=.true.` to accept such input, and check later with `m%is_initialized(missing)`.

## Files, pipes and streams

The library works on byte arrays; reading and writing them is up to you. For a file, use stream access:

```fortran
open(newunit=u, file='station.bin', access='stream', form='unformatted', &
     status='replace', action='write')
write(u) bytes
close(u)

open(newunit=u, file='station.bin', access='stream', form='unformatted', &
     status='old', action='read')
inquire(unit=u, size=n)
allocate(bytes(n))
if (n > 0) read(u) bytes
close(u)
```

The result is the standard encoding, so other implementations read it. For example, `protoc` can print it:

```sh
protoc --decode=weather.Station -I example/protos weather.proto < station.bin
```

**Standard input and output.** Standard Fortran can't treat them as byte streams, so the library provides `pb_read_stdin(bytes, stat)` and `pb_write_stdout(bytes, stat)` (module `pb_stdio`, part of `pb_runtime`). The plugin itself reads `protoc`'s request this way.

**Several messages in one file.** The encoding has no end marker, so one message must not simply follow another. The usual convention, used by the C++ `SerializeDelimitedTo` and Java `writeDelimitedTo`, writes each message's length as a varint before the message. With a `pb_output` buffer, that is:

```fortran
type(pb_output) :: out
call pb_write_length(out, r%byte_size())
call r%serialize_to(out)          ! appends to out; repeat for each message
bytes = out%bytes()
```

To read them back:

```fortran
type(pb_input) :: in
call in%init(bytes)
do while (.not. in%at_end())
    call pb_read_length(in, n, stat)
    if (stat /= PB_OK) exit
    call r%parse(in%data(in%pos:in%pos + n - 1), stat)
    if (stat /= PB_OK) exit
    in%pos = in%pos + n
    ! ... use r
end do
```

`pb_read_length` checks that `n` bytes are actually left. The complete program is [example/delimited.f90](../example/delimited.f90).

## Reusing and combining messages

- `call m%clear()` resets every field to its default and frees what was allocated.
- Assignment (`b = a`) copies the whole message, including nested ones.
- Parsing into a message replaces its contents. To merge instead, as protobuf defines it (scalars overwrite, repeated fields append, message fields merge), use `parse_from` on a `pb_input`:

  ```fortran
  call in%init(more_bytes)
  call m%parse_from(in, stat)
  ```

  `parse_from` does not check required fields.
- `m%byte_size()` returns the encoded size without encoding.

## Well-known types

The library includes the generated well-known types (`google/protobuf/timestamp.proto`, `duration`, `any`, `struct`, `wrappers` and the rest). Their modules have names like `google_protobuf_timestamp_pb`. Code generated from a `.proto` that imports one of them uses these modules, so don't generate them again. `google.protobuf.Any` is the type `any_2`, because `any` is a Fortran intrinsic.

## Names

Generated names follow Fortran's rules: case-insensitive, at most 63 characters, no clash with Fortran keywords or the type-bound procedures. [generated-code.md](generated-code.md#modules-and-names) lists the rules. In short, `CamelCase` messages become `snake_case` types, nested types are joined with `_`, and a clash gets a numeric suffix. Each component's comment in the generated file gives its proto name and number.

Generated modules export every type, enum value and oneof constant. Use them with `only:` to avoid clashes with your own names.

## Limitations

- Binary format only. JSON and text format are not implemented.
- No reflection or descriptors at run time. Extensions are kept as unknown fields, and services are ignored.
- Protobuf editions are not supported yet: the plugin reports an error for `edition = ...` files.
- With gfortran, use version 16 or later. The library is tested with gfortran 16 and Intel ifx.
