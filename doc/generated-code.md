# Generated code

`protoc-gen-fortran` turns each `.proto` file into one Fortran module. This page describes what that module contains; [user-guide.md](user-guide.md) shows how to use it. Examples are from [test/protos/sample.proto](../test/protos/sample.proto) and its output, [test/generated/sample_pb.f90](../test/generated/sample_pb.f90).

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
- A field named after a type-bound procedure (`clear`, `parse`, `serialize`, `is_initialized`, ...) or `unknown_fields` gets a suffix: `clear_2`.
- A message named like something every module uses (`Int32`, `Stat`, `In`, `Type`, or an intrinsic the generated code calls, such as `Any`, `Size`, `Sum`) gets a suffix: `int32_2`, and the well-known type `google.protobuf.Any` is `any_2`.
- Names that don't start with a letter get an `x` prefix: field `_field_name3` becomes `x_field_name3`.
- Names longer than 63 characters are shortened and end in a hash of the full name.
- Names starting with `pb_` or `pbl_` are reserved for the runtime and for locals and private helpers in generated code.

The renaming is deterministic. Generated files say where each component comes from (`!! fooBar = 6`).

**Use `only:`** when using generated modules. They export every message type, enum value and oneof constant, and plain `use` can bring in names that clash with your own (for example, `plugin.proto` defines a message `Version`).

## Types and fields

Every message type extends `pb_message` and has these type-bound procedures:

| Procedure | |
|---|---|
| `bytes = m%serialize()` | Encode to an `integer(int8)` array. |
| `call m%parse(bytes, stat [, errmsg] [, partial])` | Replace the contents by decoding `bytes` (same result as `clear` then decode; the storage `m` already holds is reused). `stat` is `PB_OK` or a `PB_ERR_*` code; the program never stops on bad input. A missing proto2 `required` field is an error (`PB_ERR_MISSING_REQUIRED`, and `errmsg` names it) unless `partial=.true.`; the fields that were read are kept either way. |
| `call m%serialize_to(out)` / `call m%parse_from(in, stat)` | Stream versions over `pb_output` / `pb_input`; `parse_from` merges into existing values. |
| `n = m%byte_size()` | Encoded size. |
| `call m%clear()` | Reset every field to its default. |
| `ok = m%is_initialized([missing])` | `.true.` when every proto2 `required` field is present, here and in contained messages; otherwise `missing` is the path of the first one absent, such as `child.name`. Always `.true.` for proto3. |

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
| message | `type(T), allocatable`; allocated means present. `class(T), allocatable` when T contains the message again (see below) |
| `repeated` scalar | allocatable rank-1 array |
| `repeated string` / `bytes` | arrays of `pb_string` (`%s`) / `pb_bytes` (`%b`) |
| `repeated` message | `type(T), allocatable :: x(:)` |
| `map<K, V>` | array of the entry type (`%key`, `%value`); parsing a repeated key keeps the last value |

After parsing, every repeated field is allocated with exactly the number of elements read.

**Recursive messages.** A singular message field whose type can contain the enclosing message again (`Sample child = 9;` inside `Sample`, or `Value` ↔ `Struct`) is declared `class(T), allocatable` instead of `type(T), allocatable`. You use it the same way (`allocate(m%child)`, `m%child%x = 1`, pass it where a `type(T)` argument is expected). The reason is a gfortran 16 bug: intrinsic assignment of a type with a scalar `type(T), allocatable` component of its own type copies that component's contents shallowly, so the copy and the original share memory and it is freed twice. Polymorphic components are copied correctly.

## Presence

| Field | Present when |
|---|---|
| proto3 scalar | its value is not the default (0, `.false.`, empty; `-0.0` counts as set) |
| proto3 `optional`, any proto2 `optional`/`required` scalar | `has_<name>` is `.true.` (set it yourself when assigning) |
| message field | the component is allocated |
| oneof member | `<oneof>_case` equals its constant `<MESSAGE>_<ONEOF>_<MEMBER>` (the field number); `<MESSAGE>_<ONEOF>_NOT_SET` is 0 |

When parsing, the last oneof member on the wire wins and the others are deallocated.

## proto2

- `[default = ...]` sets the component's initial value and what `clear()` restores. String and bytes components are allocatable, which Fortran can't initialize in the type, so their defaults are assigned by `clear()` (and therefore by `parse`); a variable that was never cleared or parsed starts unallocated.
- An enum field without a default starts at the enum's first value.
- Enums from proto2 files are closed: a value the enum doesn't define is kept in `unknown_fields` instead of being stored, as upstream does. For a map with closed-enum values, the whole entry goes to `unknown_fields`.
- Repeated scalars are unpacked unless `[packed = true]`. Both forms are accepted when parsing.
- Groups are message components like any other; they are just encoded between start-group and end-group tags.
- `required` fields have a `has_` flag like `optional` ones. `parse` checks them (see `is_initialized` above); `serialize` writes whatever is present and does not check.

## Well-known types

The library includes the generated well-known types: `google_protobuf_any_pb` (type `any_2`), `..._api_pb`, `..._duration_pb`, `..._empty_pb`, `..._field_mask_pb`, `..._source_context_pb`, `..._struct_pb`, `..._timestamp_pb`, `..._type_pb`, `..._wrappers_pb`, plus `..._descriptor_pb` and `..._compiler_plugin_pb`. Code generated from a `.proto` that imports them uses these modules.

## Unknown fields

Fields the message doesn't know (including a known field with an unexpected wire type) are kept byte for byte in `unknown_fields` and written back at the end of the message.

## Not supported yet

- Protobuf editions: the plugin reports an error.
- Extensions: they are parsed and kept as unknown fields.
- Services: ignored.
