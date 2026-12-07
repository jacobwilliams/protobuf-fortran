# protobuf-fortran: Implementation Plan

A pure modern Fortran (2008/2018) implementation of [Protocol Buffers](https://github.com/protocolbuffers/protobuf):
a runtime library for the binary wire format, plus a `protoc` plugin that generates Fortran modules from `.proto` files.

## Goals

- Encode and decode the protobuf binary wire format in pure Fortran, with no C dependency.
- Generate idiomatic Fortran derived types from `.proto` files using `protoc-gen-fortran`.
- Support proto3 fully, then proto2 (required fields, defaults, closed enums).
- Measure correctness with the official protobuf conformance suite.
- Build with `fpm`. Support gfortran, Intel ifx and LLVM flang.

## Non-goals (for now)

- JSON and text format.
- Runtime reflection and dynamic messages.
- gRPC services and generated service stubs.
- Proto2 extensions and protobuf editions (may come later).

---

## Architecture

```
            .proto files
                 │
                 ▼
     protoc ── CodeGeneratorRequest (stdin) ──▶ protoc-gen-fortran
                                                      │
                          CodeGeneratorResponse ◀─────┘
                                 │
                                 ▼
                     generated *_pb.f90 modules
                                 │ use
                                 ▼
                 pb_runtime (wire-format library)
```

### Proposed layout

```
protobuf-fortran/
├── fpm.toml
├── src/
│   ├── pb_kinds.f90          ! kind parameters, error codes
│   ├── pb_wire.f90           ! varint/zigzag/fixed encode & decode primitives
│   ├── pb_buffer.f90         ! growable output buffer, input cursor
│   ├── pb_message.f90        ! abstract base type pb_message
│   └── pb_runtime.f90        ! single umbrella module re-exporting the above
├── plugin/
│   └── protoc_gen_fortran/   ! code generator (Python first, Fortran later)
├── test/
│   ├── test_wire.f90         ! unit tests for primitives
│   ├── test_handwritten.f90  ! round-trip tests on hand-written message
│   └── protos/               ! .proto fixtures for generator tests
├── conformance/
│   └── conformance_fortran.f90  ! testee program for conformance_test_runner
└── examples/
```

---

## Mapping protobuf types to Fortran

| Protobuf | Fortran representation |
|---|---|
| `int32`, `sint32`, `sfixed32` | `integer(int32)` |
| `int64`, `sint64`, `sfixed64` | `integer(int64)` |
| `uint32`, `fixed32` | `integer(int64)` (holds the full range) |
| `uint64`, `fixed64` | `integer(int64)`, two's-complement bit pattern (documented) |
| `float` / `double` | `real(real32)` / `real(real64)` |
| `bool` | `logical` |
| `string` | `character(:), allocatable` (UTF-8 bytes) |
| `bytes` | `integer(int8), allocatable :: x(:)` |
| `enum` | `integer(int32)` field plus named `parameter` constants (open enums keep unknown values) |
| message | derived type extending `pb_message` |
| `repeated T` | allocatable rank-1 array, grown by doubling while parsing |
| `optional T` / presence | value field plus `logical :: has_<name>` |
| `oneof` | `integer :: <oneof>_case` plus one field per member |
| `map<K,V>` | allocatable array of a generated `<Name>Entry` type (`key`, `value`) |
| unknown fields | `integer(int8), allocatable :: unknown_fields(:)`, kept on round trip |

### Base type sketch

```fortran
type, abstract :: pb_message
    integer(int8), allocatable :: unknown_fields(:)
contains
    procedure(serialize_iface), deferred :: serialize_to   ! writes into pb_buffer
    procedure(parse_iface),     deferred :: parse_from     ! reads from pb_cursor
    procedure(size_iface),      deferred :: byte_size
    procedure(clear_iface),     deferred :: clear
    procedure :: serialize   ! convenience: returns integer(int8), allocatable :: (:)
    procedure :: parse       ! convenience: parses from an int8 array, returns status
end type
```

Errors are reported through an `integer :: stat` argument plus an optional `character(:), allocatable :: errmsg`, the same pattern as Fortran intrinsics. The library never calls `stop` or `error stop` on malformed input.

---

## Phases

### Phase 0: Toolchain and scaffolding

- Install the compilers and `protoc`: `conda install -c conda-forge gfortran libprotobuf` (provides `protoc`).
- `fpm new`, add `.gitignore`, `git init`, and a README.
- Set up CI with a GitHub Actions matrix: gfortran (13, 14), ifx and flang on Linux, plus gfortran on macOS.
- Choose a test framework: plain `fpm test` with a small assert module, or test-drive.

**Done when:** `fpm build` and `fpm test` pass locally and in CI on an empty skeleton.

### Phase 1: Wire-format runtime

- Varint encode/decode for 32- and 64-bit values, including negative `int32` (sign-extended to 10 bytes).
- ZigZag encode/decode for `sint32`/`sint64`.
- Little-endian fixed32/fixed64, built byte by byte with shifts so it doesn't depend on host byte order.
- `float`/`double` through `transfer` to and from `int32`/`int64`.
- Tags: `(field_number << 3) | wire_type`, with field number validation (1 to 2²⁹−1, reserved range 19000–19999).
- Length-delimited read/write, and skipping of unknown fields for every wire type (including deprecated groups, SGROUP/EGROUP).
- Output buffer with amortized growth, and an input cursor with bounds checks.
- Packed and unpacked repeated scalars; the decoder must accept both.

**Done when:** unit tests cover boundary values (0, 1, 127, 128, max and min of each type, −1 as int32 and int64, NaN and ±Inf, truncated input, overlong varints), and the encoded bytes match what `protoc --encode` produces.

### Phase 2: Hand-written reference message

Write by hand the code that the generator will later emit, for a message that exercises every feature:

```proto
syntax = "proto3";
message Sample {
  int32 i32 = 1;  sint64 s64 = 2;  fixed32 f32 = 3;  double d = 4;
  bool b = 5;  string s = 6;  bytes raw = 7;
  Color color = 8;  Sample child = 9;  repeated int32 nums = 10;
  repeated string tags = 11;  optional int64 maybe = 12;
  oneof pick { string a = 13; Sample b_msg = 14; }
  map<string, int32> counts = 15;
}
enum Color { COLOR_UNSPECIFIED = 0; RED = 1; }
```

- Settle the style of the generated code: naming, procedure names, how getters and setters look (or plain public components).
- Round-trip tests: Fortran → bytes → `protoc --decode` → text, and the reverse direction.
- Confirm that the recursive `child` component compiles on all three compilers. If gfortran has trouble, fall back to a `pointer` or wrapper type.

**Done when:** the round-trip tests pass on all CI compilers and the code style is reviewed and frozen as the generator's target.

### Phase 3: Code generator (`protoc-gen-fortran`, Python)

- Read `CodeGeneratorRequest` from stdin using the Python `protobuf` package's `descriptor_pb2` and `plugin_pb2`.
- Generate one Fortran module per `.proto` file (`<package>_<file>_pb`). Imports become `use` statements.
- Name mangling:
  - Flatten nested names: `Outer.Inner` → `outer_inner`.
  - Detect collisions that only differ in case, and add a disambiguating suffix.
  - Names over 63 characters are shortened with a stable hash suffix.
  - Escape names that clash with Fortran intrinsics or keywords used in generated code.
- Order type definitions so that types are defined before use. For mutually recursive messages, use allocatable or pointer components and test against the forward-reference rules.
- Support plugin parameters: `--fortran_opt=module_prefix=...,real_kind=...`.
- Snapshot tests: generate code from fixture `.proto` files, compare against checked-in expected output, and compile it.

**Done when:** the generated `Sample` is equivalent to the hand-written one from Phase 2 and passes the same tests, and the plugin handles the well-known types (`google/protobuf/*.proto`).

### Phase 4: Conformance testing

- Build `conformance_test_runner` from the protobuf repo.
- Write a Fortran testee program for `conformance/conformance.proto`. The runner talks to it over stdin/stdout with length-prefixed messages.
- Generate the code for `test_messages_proto3.proto` and `test_messages_proto2.proto`.
- Keep a failure list (JSON and text-format tests are expected to fail) and drive the binary-format failures to zero.

**Done when:** 100% of the binary-format conformance tests pass for proto3, and the failure list is checked in and enforced in CI.

### Phase 5: proto2 and polish

- proto2: `required` fields (with an `is_initialized` check), explicit `[default = ...]`, closed enums (unknown values go to the unknown fields), and groups.
- Performance: avoid reallocating buffers, precompute sizes (`byte_size`) so each message is written in a single pass, and add benchmarks against the C++ implementation.
- Documentation: user guide, API reference (FORD), and examples.
- Publish to the fpm registry.

### Phase 6 (optional): Self-hosted plugin

- Generate Fortran code for `descriptor.proto` and `plugin.proto` with the Python plugin.
- Rewrite `protoc-gen-fortran` in Fortran on top of that code, so users don't need Python.
- Check that the Fortran plugin produces the same output as the Python one on all fixtures.

---

## Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| No unsigned integers in standard Fortran | `uint64` values above 2⁶³ appear negative | Document the bit-pattern semantics and provide `pb_uint64_to_string`-style helpers. Consider a compiler-specific `UNSIGNED` option later. |
| Compiler bugs with recursive allocatable components or deep `extends` | Generated code fails to compile on some compilers | Test the Phase 2 code on every compiler early, and keep a pointer-based fallback. |
| Case-insensitive names and the 63-character limit | Name collisions in generated code | Deterministic mangling with collision detection, covered by tests. |
| `oneof` without unions | Higher memory use | Accept for v1. Deallocate inactive allocatable members when the case changes. |
| Large or deeply nested inputs | Stack overflow or excessive allocation | Recursion depth limit (default 100, same as upstream) and length checks before allocating. |
| Scope creep (JSON, reflection, gRPC) | Delays a usable v1 | Listed as non-goals and kept out until Phase 5 is done. |

## Milestones

| Milestone | Contents |
|---|---|
| **v0.1** | Phases 0–2: wire runtime and a working hand-written message |
| **v0.2** | Phase 3: Python plugin generates working code for proto3 |
| **v0.5** | Phase 4: proto3 binary conformance passes |
| **v1.0** | Phase 5: proto2, docs, published to the fpm registry |
| **v1.x** | Phase 6: self-hosted Fortran plugin |

## Open questions

- Components: plain public components (simplest) or accessor methods?
- Minimum compiler versions? This determines which F2018 features can be used.
- License: BSD-3-Clause to match upstream protobuf?
- Make Python a hard requirement for code generation in v1, or prioritize Phase 6?
