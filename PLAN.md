# protobuf-fortran: Implementation Plan

A pure modern Fortran (2008/2018) implementation of [Protocol Buffers](https://github.com/protocolbuffers/protobuf):
a runtime library for the binary wire format, plus a `protoc` plugin that generates Fortran modules from `.proto` files.

## Status (2026-12-06)

- **Phase 0: mostly done.** `pixi.toml` and the lock cover every environment; fpm skeleton, README and the CI workflow are in place. CI has not run yet (no remote). flang is deferred for now: its environment is defined but it is not in the CI matrix.
- **Phase 1: done locally.** The runtime is in `src/`. 224 checks pass on gfortran 16 and 14, in debug and release builds, including byte-for-byte matches with `protoc --encode`. Still needs a CI run with ifx.
- **Phase 2: done locally.** `test/sample_pb.f90` is the hand-written `Sample` and the frozen style for the generator (conventions are in its header comment). 313 checks pass on gfortran 16 and 14 (debug, release, and `pixi run test-checked` with `-fcheck=all -Werror`). The recursive `child` component works on gfortran without a pointer fallback. Still needs ifx in CI; flang deferred.
- **Next:** Phase 3 (the Python `protoc-gen-fortran`).

## Goals

- Encode and decode the protobuf binary wire format in pure Fortran, with no C dependency.
- Generate idiomatic Fortran derived types from `.proto` files using `protoc-gen-fortran`.
- Support proto3 fully, then proto2 (required fields, defaults, closed enums).
- Measure correctness with the official protobuf conformance suite.
- Build with `fpm`. Support gfortran, Intel ifx and LLVM flang.
- One reproducible toolchain: every compiler, `protoc`, Python and build tool comes from the [pixi](https://pixi.sh) environment (conda-forge), locally and in CI. Nothing is installed system-wide.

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
├── pixi.toml                 ! toolchain: compilers, protoc, python, tasks
├── pixi.lock                 ! committed, so CI and every developer resolve the same versions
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

## Development environment (pixi)

All tools come from conda-forge through `pixi.toml`. The workspace currently lists `gfortran`, `fpm` and `libprotobuf` (which provides `protoc`). Every environment shares fpm, libprotobuf, Python and the Python `protobuf` package; each adds exactly one Fortran compiler plus whatever else it needs:

| Environment | Adds | Used for |
|---|---|---|
| `default` | gfortran 16 | Everyday build, test and code generation |
| `gfortran-min` | oldest supported gfortran | Checks the minimum compiler version (see open questions) |
| `flang` | `flang` (LLVM; linux-64 and win-64 only, since conda-forge has no macOS build) | Second compiler (deferred, not in CI yet) |
| `ifx` | `ifx_linux-64` (linux-64 only) | Intel compiler |
| `conformance` | gfortran + cmake, ninja, `cxx-compiler`, git | Builds and runs `conformance_test_runner` |
| `docs` | gfortran + `ford` | API reference |

Sketch of `pixi.toml` (gfortran moves out of the base dependencies into its own feature, so the `flang` and `ifx` environments contain only one Fortran compiler):

```toml
[dependencies]                 # shared by every environment
fpm = ">=0.14.0,<0.15"
libprotobuf = ">=7.36.2,<8"    # provides protoc and the C++ library
python = "3.13.*"
protobuf = "*"                 # Python runtime for protoc-gen-fortran; same release line as libprotobuf

[feature.gfortran.dependencies]
gfortran = ">=16.2.0,<16.3"
[feature.gfortran.activation.env]
FPM_FC = "gfortran"

[feature.gfortran-min.dependencies]
gfortran = "14.*"              # oldest supported version, decided in Phase 0
[feature.gfortran-min.activation.env]
FPM_FC = "gfortran"

[feature.flang.dependencies]
flang = "*"
[feature.flang.activation.env]
FPM_FC = "flang"

[feature.ifx]
platforms = ["linux-64"]
[feature.ifx.dependencies]
ifx_linux-64 = "*"
[feature.ifx.activation.env]
FPM_FC = "ifx"

[feature.conformance.dependencies]
cmake = "*"
ninja = "*"
cxx-compiler = "*"
git = "*"

[feature.docs.dependencies]
ford = "*"

[environments]
default = ["gfortran"]
gfortran-min = ["gfortran-min"]
flang = ["flang"]
ifx = ["ifx"]
conformance = ["gfortran", "conformance"]
docs = ["gfortran", "docs"]

[tasks]
build = "fpm build"
test = "fpm test"
gen = { cmd = "protoc --plugin=protoc-gen-fortran=plugin/protoc-gen-fortran --fortran_out=build/gen", description = "Run protoc with the Fortran plugin" }
```

Notes:

- fpm picks the compiler from `FPM_FC`, which each compiler feature sets on activation. Each feature also sets `FPM_BUILD_DIR=build/<feature>`: fpm keys its build cache on the compiler *name*, so without this, gfortran 14 and 16 would silently reuse each other's objects. Compiler flags go in `FPM_FFLAGS` the same way if a compiler needs extra ones.
- Check that every compiler resolves on every listed platform (`pixi lock` fails if not). gfortran on `win-64` and flang on `osx-64` may not be available. Restrict per feature with `platforms = [...]` instead of dropping the platform from the workspace.
- `protoc` from `libprotobuf` and the Python `protobuf` package must agree on the protobuf release, so the plugin parses what `protoc` sends. Pin both together when upgrading.
- Tasks use `protoc`, `fpm` and the compilers from the environment, so `pixi run test` and `pixi run -e flang test` are the only commands a developer or CI job needs.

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

- Toolchain: extend the existing `pixi.toml` into the features and environments described in [Development environment](#development-environment-pixi). Run `pixi lock` and commit `pixi.lock`. Fix or restrict any compiler that does not resolve on a listed platform.
- `fpm new` (run as `pixi run fpm new --src .` so the environment's fpm is used), and add a README. `.gitignore` already ignores `.pixi/`; add `build/`.
- Add `build`, `test` and `gen` pixi tasks so nobody calls fpm or protoc outside the environment.
- Set up CI with GitHub Actions and [`prefix-dev/setup-pixi`](https://github.com/prefix-dev/setup-pixi) (caches on `pixi.lock`). The matrix is over pixi environments rather than hand-installed compilers: `default` (gfortran 16) on Linux, macOS and Windows; `gfortran-min` and `ifx` on Linux (`flang` to be added later). Each job runs `pixi run -e <env> test`. Use `--locked` so CI fails if `pixi.lock` is out of date.
- Test framework: plain `fpm test` with a small assert module (`test/pb_assert.f90`), so there are no extra dependencies.
- Golden test data: `test/data/*.txtpb` are encoded by `protoc` into `*.bin` (`pixi run test-data`, a Python script so it also runs on Windows). The `.bin` files are committed, so tests don't need `protoc` at run time; a CI job checks they are up to date.

**Done when:** `pixi run test` passes locally for every environment available on the developer's platform, and the CI matrix passes on an empty skeleton.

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

- Settle the style of the generated code: naming, procedure names, how getters and setters look (or plain public components). **Decided:** plain public components; unallocated strings/bytes mean empty; `has_<name>` for optional scalars; `<oneof>_case` with constants equal to field numbers; `pb_string`/`pb_bytes` wrappers for repeated strings/bytes; maps as arrays of entry types with replace-on-duplicate-key parsing.
- Round-trip tests: Fortran → bytes → `protoc --decode` → text, and the reverse direction. (Done as byte comparisons against `protoc --encode` output, so tests need no `protoc` at run time: Fortran-built messages must match protoc's bytes exactly, and protoc's bytes must survive parse → serialize unchanged. Map golden data has one entry per message, since upstream map order is unspecified.) `protoc` is the one from the pixi environment, so the expected bytes do not depend on whatever is installed on the machine.
- Confirm that the recursive `child` component compiles on all three compilers (`pixi run test`, `pixi run -e flang test`, `pixi run -e ifx test`). If gfortran has trouble, fall back to a `pointer` or wrapper type.

**Done when:** the round-trip tests pass on all CI compilers and the code style is reviewed and frozen as the generator's target.

### Phase 3: Code generator (`protoc-gen-fortran`, Python)

- Read `CodeGeneratorRequest` from stdin using the Python `protobuf` package's `descriptor_pb2` and `plugin_pb2`. Python and `protobuf` come from the pixi environment, so the plugin needs no `pip install` and matches the `protoc` version.
- `plugin/protoc-gen-fortran` is a small launcher script; the `gen` task passes it to `protoc` with `--plugin`, so it works without being on `PATH`.
- Generate one Fortran module per `.proto` file (`<package>_<file>_pb`). Imports become `use` statements.
- Name mangling:
  - Flatten nested names: `Outer.Inner` → `outer_inner`.
  - Detect collisions that only differ in case, and add a disambiguating suffix.
  - Names over 63 characters are shortened with a stable hash suffix.
  - Escape names that clash with Fortran intrinsics or keywords used in generated code.
- Order type definitions so that types are defined before use. For mutually recursive messages, use allocatable or pointer components and test against the forward-reference rules.
- Support plugin parameters: `--fortran_opt=module_prefix=...,real_kind=...`.
- Snapshot tests: generate code from fixture `.proto` files, compare against checked-in expected output, and compile it. Add a `test-gen` pixi task that runs the generator and then `fpm test`.
- The well-known types are read from the `include/google/protobuf/` directory that `libprotobuf` installs into the environment (`$CONDA_PREFIX/include`), not from a separate checkout.

**Done when:** the generated `Sample` is equivalent to the hand-written one from Phase 2 and passes the same tests, and the plugin handles the well-known types (`google/protobuf/*.proto`).

### Phase 4: Conformance testing

- Build `conformance_test_runner` in the `conformance` environment: a `build-conformance` task clones the protobuf tag that matches the locked `libprotobuf` version, and builds it with the environment's cmake, ninja and C++ compiler (`-Dprotobuf_BUILD_CONFORMANCE=ON`, abseil from conda-forge if possible). The binary is cached under `build/conformance/`. conda-forge does not ship the runner, so this cannot be a plain dependency.
- Write a Fortran testee program for `conformance/conformance.proto`. The runner talks to it over stdin/stdout with length-prefixed messages.
- Generate the code for `test_messages_proto3.proto` and `test_messages_proto2.proto`.
- Keep a failure list (JSON and text-format tests are expected to fail) and drive the binary-format failures to zero.

- A `conformance` task runs the runner against the Fortran testee with the failure list: `pixi run -e conformance conformance`.

**Done when:** 100% of the binary-format conformance tests pass for proto3, and the failure list is checked in and enforced in CI (a CI job on the `conformance` environment, caching the runner build).

### Phase 5: proto2 and polish

- proto2: `required` fields (with an `is_initialized` check), explicit `[default = ...]`, closed enums (unknown values go to the unknown fields), and groups.
- Performance: avoid reallocating buffers, precompute sizes (`byte_size`) so each message is written in a single pass, and add benchmarks against the C++ implementation, linking the C++ side against the environment's `libprotobuf`.
- Documentation: user guide, API reference (FORD, from the `docs` environment: `pixi run -e docs docs`), and examples.
- Users of the library need only fpm and a Fortran compiler; pixi is the development toolchain, not a dependency of the published package. Generating code does need `protoc` and Python, so document how to get them (pixi, or any other install).
- Publish to the fpm registry.

### Phase 6 (optional): Self-hosted plugin

- Generate Fortran code for `descriptor.proto` and `plugin.proto` with the Python plugin.
- Rewrite `protoc-gen-fortran` in Fortran on top of that code, so users don't need Python. Python and `protobuf` then move out of the base dependencies into a `py-plugin` feature that is only used to compare the two plugins.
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
| A compiler is missing from conda-forge on some platform (for example gfortran on `win-64`, flang on `osx-64`, ifx outside Linux) | That platform is not tested with that compiler | Restrict the feature's `platforms` and note the gap in the README. Do not install compilers outside pixi in CI. |
| `protoc` and Python `protobuf` drift apart, or upstream changes after an upgrade | Plugin or conformance results change unexpectedly | Upgrades happen only through `pixi update` in a dedicated PR; `pixi.lock` is committed and CI runs with `--locked`. |

## Milestones

| Milestone | Contents |
|---|---|
| **v0.1** | Phases 0–2: wire runtime and a working hand-written message |
| **v0.2** | Phase 3: Python plugin generates working code for proto3 |
| **v0.5** | Phase 4: proto3 binary conformance passes |
| **v1.0** | Phase 5: proto2, docs, published to the fpm registry |
| **v1.x** | Phase 6: self-hosted Fortran plugin |

## Open questions

- ~~Components: plain public components (simplest) or accessor methods?~~ Plain public components (decided in Phase 2).
- Minimum compiler versions? This determines which F2018 features can be used, and the pin in the `gfortran-min` environment (and whether flang and ifx need minimum pins too).
- License: BSD-3-Clause to match upstream protobuf?
- Make Python a hard requirement for code generation in v1, or prioritize Phase 6?
