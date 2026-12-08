# Generated code

`protoc-gen-fortran` turns each `.proto` file into one Fortran module. This page describes what that module contains. Examples are from [test/protos/sample.proto](../test/protos/sample.proto) and its output, [test/generated/sample_pb.f90](../test/generated/sample_pb.f90).

## Running the plugin

```sh
pixi run plugin    # builds build/install/bin/protoc-gen-fortran
protoc --plugin=protoc-gen-fortran=build/install/bin/protoc-gen-fortran \
       --fortran_out=gen -I protos protos/sample.proto
```

`foo/bar.proto` produces `foo/bar_pb.f90`. Compile it together with this library (for example, put it in your fpm project's `src/`).

Options go in `--fortran_opt`:

| Option | Effect |
|---|---|
| `module_prefix=<p>` | Prefix every module name with `<p>`. |

## Modules and names

| Proto | Fortran |
|---|---|
| file `sample.proto`, package `pbtest` | `module pbtest_sample_pb` (package dots become `_`; no package: `sample_pb`) |
| message `Sample` | `type, extends(pb_message) :: sample` |
| nested message `Sample.CountsEntry` | `sample_counts_entry` (CamelCase becomes snake_case, nesting is joined with `_`) |
| top-level enum value `RED` | `integer(int32), parameter :: RED` |
| nested enum value `Outer.Kind.FOO` | `OUTER_FOO`, so nested values with the same name don't clash, as in C++ |
| field `i32` | component `i32` |

Fortran is case-insensitive and limits names to 63 characters, so the generator makes every name unique and valid:

- Names that differ only in case, or that clash with another generated name, get a suffix: `fooBar` and `foobar` become `foobar` and `foobar_2`.
- A field named after a type-bound procedure (`clear`, `parse`, `serialize`, ...) or `unknown_fields` gets a suffix: `clear_2`.
- A message named like something every module uses (`Int32`, `Stat`, `In`, `Type`, ...) gets a suffix: `int32_2`.
- Names longer than 63 characters are shortened and end in a hash of the full name.
- Names starting with `pb_` or `pbl_` are reserved for the runtime and for locals in generated code.

The renaming is deterministic. Generated files say where each component comes from (`!! fooBar = 6`).

**Use `only:`** when using generated modules. They export every message type, enum value and oneof constant, and plain `use` can bring in names that clash with your own (for example, `plugin.proto` defines a message `Version`).

## Types and fields

Every message type extends `pb_message` and has these type-bound procedures:

| Procedure | |
|---|---|
| `bytes = m%serialize()` | Encode to an `integer(int8)` array. |
| `call m%parse(bytes, stat [, errmsg])` | Clear, then decode. `stat` is `PB_OK` or a `PB_ERR_*` code; the program never stops on bad input. |
| `call m%serialize_to(out)` / `call m%parse_from(in, stat)` | Stream versions over `pb_output` / `pb_input`; `parse_from` merges into existing values. |
| `n = m%byte_size()` | Encoded size. |
| `call m%clear()` | Reset every field to its default. |

Fields are plain public components:

| Field | Component |
|---|---|
| `int32`, `sint32`, `sfixed32`, enum | `integer(int32)` |
| `int64`, `sint64`, `sfixed64` | `integer(int64)` |
| `uint32`, `fixed32` | `integer(int64)`, 0 to 2³²−1 |
| `uint64`, `fixed64` | `integer(int64)` holding the bit pattern (values above 2⁶³−1 appear negative) |
| `float` / `double` | `real(real32)` / `real(real64)` |
| `bool` | `logical` |
| `string` | `character(len=:), allocatable`; unallocated means empty |
| `bytes` | `integer(int8), allocatable :: x(:)`; unallocated means empty |
| message | `type(T), allocatable`; allocated means present |
| `repeated` scalar | allocatable rank-1 array |
| `repeated string` / `bytes` | arrays of `pb_string` (`%s`) / `pb_bytes` (`%b`) |
| `repeated` message | `type(T), allocatable :: x(:)` |
| `map<K, V>` | array of the entry type (`%key`, `%value`); parsing a repeated key keeps the last value |

After parsing, every repeated field is allocated with exactly the number of elements read.

## Presence

| Field | Present when |
|---|---|
| proto3 scalar | its value is not the default (0, `.false.`, empty; `-0.0` counts as set) |
| proto3 `optional`, any proto2 `optional`/`required` scalar | `has_<name>` is `.true.` (set it yourself when assigning) |
| message field | the component is allocated |
| oneof member | `<oneof>_case` equals its constant `<MESSAGE>_<ONEOF>_<MEMBER>` (the field number); `<MESSAGE>_<ONEOF>_NOT_SET` is 0 |

When parsing, the last oneof member on the wire wins and the others are deallocated.

## proto2

- `[default = ...]` sets the component's initial value and what `clear()` restores. Numbers, `inf`, `-inf`, `nan`, `bool` and enum defaults are supported; **string and bytes defaults are not yet** (the field starts empty).
- An enum field without a default starts at the enum's first value.
- Enums from proto2 files are closed: a value the enum doesn't define is kept in `unknown_fields` instead of being stored, as upstream does.
- Repeated scalars are unpacked unless `[packed = true]`. Both forms are accepted when parsing.
- `required` fields are written like `optional` ones; there is no initialization check yet.

## Unknown fields

Fields the message doesn't know (including a known field with an unexpected wire type) are kept byte for byte in `unknown_fields` and written back at the end of the message.

## Not supported yet

- Groups (proto2): the plugin reports an error.
- Protobuf editions: the plugin reports an error.
- String and bytes default values.
- Extensions: they are parsed and kept as unknown fields.
- Services: ignored.

## Compiler notes

Mutually recursive messages (`A` contains `B`, `B` contains `A`) crash gfortran 14 with an internal compiler error; gfortran 16 compiles them. Types are emitted in dependency order, so other messages are not affected. A message that contains itself is fine on both.
