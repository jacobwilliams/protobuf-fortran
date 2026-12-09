# protobuf-fortran: Implementation Plan

A pure modern Fortran (2008/2018) implementation of [Protocol Buffers](https://github.com/protocolbuffers/protobuf):
a runtime library for the binary wire format, plus a `protoc` plugin that generates Fortran modules from `.proto` files.

## Status (2026-12-06)

- **Phase 0: mostly done.** `pixi.toml` and the lock cover every environment; fpm skeleton, README and the CI workflow are in place. CI has not run yet (no remote). flang is deferred for now: its environment is defined but it is not in the CI matrix.
- **Phase 1: done locally.** The runtime is in `src/`. 224 checks pass on gfortran 16 and 14, in debug and release builds, including byte-for-byte matches with `protoc --encode`. Still needs a CI run with ifx.
- **Phase 2: done locally.** `test/sample_pb.f90` is the hand-written `Sample` and the frozen style for the generator (conventions are in its header comment). 313 checks pass on gfortran 16 and 14 (debug, release, and `pixi run test-checked` with `-fcheck=all -Werror`). The recursive `child` component works on gfortran without a pointer fallback. Still needs ifx in CI; flang deferred.
- **Phase 3: done locally (2026-12-07), as a Fortran plugin.** Python was dropped as a dependency: the plugin is written in Fortran and self-hosted (it reads requests with types it generated from `descriptor.proto` and `plugin.proto`; regenerating them reproduces them exactly). It generates `Sample` equivalently to the Phase 2 hand-written version (the 89 Phase 2 checks pass on the generated module) plus a proto2 fixture. 387 checks pass on gfortran 16 and 14, debug, release and checked. Old Phase 6 is folded into this phase.
- **Phase 4: done locally (2026-12-07).** All 1414 binary-format conformance tests (proto2 and proto3, required and recommended) pass with an empty failure list. JSON/text-format tests are skipped. Groups and the well-known types were added along the way.
- **Phase 5: in progress.** Done: `required` checking (`is_initialized`, `parse` fails unless `partial=.true.`), string/bytes defaults, closed-enum map values, a workaround for a gfortran 16 bug in copying recursive types (see Risks), and performance work with a benchmark against C++ ([doc/performance.md](doc/performance.md): serialize 0.6–1.2× of C++, parse into a new object 0.3–0.8×). Documentation: user guide ([doc/user-guide.md](doc/user-guide.md)), FORD API reference (`pixi run -e docs docs`, built in CI) and runnable examples (`example/`, run in CI). Coverage (Codecov): the ubuntu CI job runs the tests, the plugin on every checked-in `.proto` and the conformance suite instrumented, and reports `src/` only; well-known types and descriptor types are tested against protoc bytes (`test_wkt`), every repeated scalar type packed and unpacked (`test_repeated`). Next: fpm registry.

## Goals

- Encode and decode the protobuf binary wire format in pure Fortran, with no C dependency.
- Generate idiomatic Fortran derived types from `.proto` files using `protoc-gen-fortran`.
- Support proto3 fully, then proto2 (required fields, defaults, closed enums).
- Measure correctness with the official protobuf conformance suite.
- Build with `fpm`. Support gfortran, Intel ifx and LLVM flang.
- No runtime dependency beyond a Fortran compiler; code generation needs only `protoc`.
- One reproducible toolchain: every compiler, `protoc`, (development-only) Python and build tool comes from the [pixi](https://pixi.sh) environment (conda-forge), locally and in CI. Nothing is installed system-wide.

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
├── pixi.toml                 ! toolchain: compilers, protoc, python (dev scripts), tasks
├── pixi.lock                 ! committed, so CI and every developer resolve the same versions
├── src/
│   ├── pb_kinds.f90          ! kind parameters, error codes
│   ├── pb_wire.f90           ! varint/zigzag/fixed encode & decode primitives
│   ├── pb_buffer.f90         ! growable output buffer, input cursor
│   ├── pb_message.f90        ! abstract base type pb_message
│   └── pb_runtime.f90        ! single umbrella module re-exporting the above
├── plugin/
│   ├── protoc_gen/           ! code generator modules (Fortran)
│   └── google/protobuf/      ! generated descriptor.proto / plugin.proto types (self-hosted)
├── app/                      ! protoc-gen-fortran main program
├── test/
│   ├── test_wire.f90         ! unit tests for primitives
│   ├── test_handwritten.f90  ! round-trip tests on hand-written message
│   └── protos/               ! .proto fixtures for generator tests
├── conformance/
│   └── conformance_fortran.f90  ! testee program for conformance_test_runner
└── example/
```

---

## Development environment (pixi)

All tools come from conda-forge through `pixi.toml`. The workspace currently lists `gfortran`, `fpm` and `libprotobuf` (which provides `protoc`). Every environment shares fpm, libprotobuf and Python (for development scripts only); each adds exactly one Fortran compiler plus whatever else it needs:

| Environment | Adds | Used for |
|---|---|---|
| `default` | gfortran 16 | Everyday build, test and code generation |
| `flang` | `flang` (LLVM; linux-64 and win-64 only, since conda-forge has no macOS build) | Second compiler (deferred, not in CI yet) |
| `ifx` | `ifx_linux-64` (linux-64 only) | Intel compiler |
| `conformance` | gfortran + cmake, ninja, `cxx-compiler`, git | Builds and runs `conformance_test_runner` |
| `bench` | gfortran + `cxx-compiler`, `pkg-config`, abseil | Benchmark against the C++ library |
| `docs` | gfortran + `ford` | API reference |

Sketch of `pixi.toml` (gfortran moves out of the base dependencies into its own feature, so the `flang` and `ifx` environments contain only one Fortran compiler):

```toml
[dependencies]                 # shared by every environment
fpm = ">=0.14.0,<0.15"
libprotobuf = ">=7.36.2,<8"    # provides protoc and the C++ library
python = "3.13.*"              # development scripts only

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

- fpm picks the compiler from `FPM_FC`, which each compiler feature sets on activation.
- Check that every compiler resolves on every listed platform (`pixi lock` fails if not). gfortran on `win-64` and flang on `osx-64` may not be available. Restrict per feature with `platforms = [...]` instead of dropping the platform from the workspace.
- After upgrading `libprotobuf`, run `pixi run regen`: `descriptor.proto` may have changed, and the regenerated descriptor modules must be committed (CI fails otherwise).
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

### Phase 3: Code generator (`protoc-gen-fortran`, Fortran, self-hosted)

Originally planned in Python (with a Fortran rewrite as Phase 6). Changed on 2026-12-07 to write it in Fortran directly: Python would have been a user dependency, the generator would have been written twice, and a Fortran plugin exercises the runtime on a real workload.

- **Bootstrap:** `protoc` sends the plugin a binary `CodeGeneratorRequest`, defined in `descriptor.proto` and `plugin.proto`. A throwaway hand-written subset of those types got the first plugin running; it generated the full modules, the plugin was rebuilt on them, and regenerating then reproduced them byte for byte. The bootstrap is gone; `src/google/protobuf/*_pb.f90` are generated and kept current by `pixi run regen` (checked in CI).
- **Binary stdin/stdout:** standard Fortran can't read stdin as bytes, so `pb_stdio` binds to the C library's `read`/`write` (`_read`/`_write`/`_setmode` on Windows) with `bind(C)`. No C source. The conformance testee (Phase 4) will use it too.
- One module per `.proto` file (`<package>_<file>_pb`); imports become `use ..., only:` with renaming when names clash.
- Name mangling: snake_case, nested names joined with `_`, case-insensitive collision suffixes, 63-character limit with a hash suffix, reserved names (type-bound procedures, `unknown_fields`, dummy argument names, kind names, `pb_`/`pbl_` prefixes). Details in [doc/generated-code.md](doc/generated-code.md).
- Types are emitted in dependency order: gfortran 14 crashes (ICE) on mutually recursive allocatable components, gfortran 16 doesn't. Self-recursion works on both.
- proto2 support pulled forward from Phase 5, because `descriptor.proto` is proto2: `has_` presence, `required` (no initialization check yet), numeric/bool/enum defaults including `inf`/`nan`/max `uint64`, closed enums (unknown values go to unknown fields), unpacked-by-default repeated fields.
- Plugin parameter `module_prefix=...`.
- Tests: the Phase 2 `Sample` tests run against the generated module; `test/protos/proto2_test.proto` covers proto2, imports with a same-named message, and Fortran-hostile names. All generated code compiles with `-Wall -Wextra -Werror`.

**Not yet:** groups and editions (the plugin reports an error), string/bytes defaults, `required` checking, `real_kind` option, well-known types other than `descriptor.proto` (they should just work; to be added to the library with a test).

**Done when:** ~~the generated `Sample` is equivalent to the hand-written one from Phase 2 and passes the same tests, and the plugin handles the well-known types~~ Done except shipping the other well-known types.

### Phase 4: Conformance testing

- `pixi run -e conformance build-conformance` (scripts/build_conformance.py) clones protobuf at the tag matching `protoc --version` and builds `conformance_test_runner` with the environment's CMake/Ninja/C++ compiler and conda-forge abseil and jsoncpp (shared build, because conda-forge's jsoncpp is shared-only). Upgrading `libprotobuf` therefore upgrades the suite too.
- `pixi run -e conformance conformance` (scripts/run_conformance.py) generates Fortran for `conformance.proto`, `test_messages_proto3.proto` and `test_messages_proto2.proto` from that checkout, builds the testee, and runs the suite with `conformance/failure_list.txt`. Extra arguments go to the runner (`--test`, `--enforce_recommended`).
- The testee (`conformance/`, a separate fpm package depending on the library by path, because its generated sources only exist after the checkout) speaks the length-prefixed protocol over binary stdin/stdout (`pb_stdio`). It answers JSON and text-format requests with `skipped`.
- Needed along the way: proto2 groups (runtime `pb_read_group`/`pb_write_group`, generator support), well-known types shipped in the library (`src/google/protobuf/`), reserving Fortran intrinsics used by generated code (`Any` becomes `any_2`), and field names with a leading underscore (`_field_name3` becomes `x_field_name3`).
- The only conformance failure found: tags encoded as varints longer than 5 bytes must be rejected.

**Done:** 1414/1414 binary tests pass (required and recommended), failure list empty; CI runs the suite with `--enforce_recommended` (in the coverage run of the ubuntu job, against an instrumented testee).

### Phase 5: proto2 and polish

- ~~proto2: `is_initialized` check for `required` fields, string/bytes defaults.~~ Done.
- ~~Map entries with an unknown closed-enum value go to the parent's unknown fields as a whole entry, as upstream does.~~ Done.
- ~~Performance: avoid reallocating buffers, write each message in a single pass, and benchmark against the C++ implementation linked against the environment's `libprotobuf`.~~ Done: `pixi run -e bench bench`, results and remaining gaps in [doc/performance.md](doc/performance.md). Lengths of nested messages are back-patched instead of precomputed.
- ~~Documentation: user guide, API reference (FORD, from the `docs` environment: `pixi run -e docs docs`), and examples.~~ Done.
- Users of the library need only fpm and a Fortran compiler; pixi is the development toolchain, not a dependency of the published package. Generating code needs `protoc` (from pixi, conda-forge or any other install).
- Publish to the fpm registry.

### ~~Phase 6: Self-hosted plugin~~

Done as part of Phase 3.

---

## Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| No unsigned integers in standard Fortran | `uint64` values above 2⁶³ appear negative | Document the bit-pattern semantics and provide `pb_uint64_to_string`-style helpers. Consider a compiler-specific `UNSIGNED` option later. |
| Compiler bugs with recursive allocatable components or deep `extends` | Generated code fails to compile on some compilers | Test the Phase 2 code on every compiler early, and keep a pointer-based fallback. **Found (Phase 5):** gfortran 16's intrinsic assignment copies a scalar `type(T), allocatable` component of a recursive type shallowly (contents shared, then freed twice), which broke growing repeated fields of recursive messages. Such components are generated as `class(T), allocatable`, which gfortran copies correctly; `test_sample` has a regression test. |
| Case-insensitive names and the 63-character limit | Name collisions in generated code | Deterministic mangling with collision detection, covered by tests. |
| `oneof` without unions | Higher memory use | Accept for v1. Deallocate inactive allocatable members when the case changes. |
| Large or deeply nested inputs | Stack overflow or excessive allocation | Recursion depth limit (default 100, same as upstream) and length checks before allocating. |
| Scope creep (JSON, reflection, gRPC) | Delays a usable v1 | Listed as non-goals and kept out until Phase 5 is done. |
| A compiler is missing from conda-forge on some platform (for example gfortran on `win-64`, flang on `osx-64`, ifx outside Linux) | That platform is not tested with that compiler | Restrict the feature's `platforms` and note the gap in the README. Do not install compilers outside pixi in CI. |
| `descriptor.proto` changes in a new protobuf release | Generated descriptor modules go stale; the plugin may miss new fields | Upgrades happen only through `pixi update` in a dedicated PR followed by `pixi run regen`; `pixi.lock` is committed, CI runs with `--locked` and fails if generated files are stale. |

## Milestones

| Milestone | Contents |
|---|---|
| **v0.1** | Phases 0–2: wire runtime and a working hand-written message |
| **v0.2** | Phase 3: self-hosted Fortran plugin generates working code for proto3 and most of proto2 |
| **v0.5** | Phase 4: proto3 binary conformance passes |
| **v1.0** | Phase 5: proto2, docs, published to the fpm registry |

## Open questions

- ~~Components: plain public components (simplest) or accessor methods?~~ Plain public components (decided in Phase 2).
- Minimum compiler versions? This determines which F2018 features can be used, and the pin in the `gfortran-min` environment (and whether flang and ifx need minimum pins too).
- License: BSD-3-Clause to match upstream protobuf?
- ~~Make Python a hard requirement for code generation in v1, or prioritize Phase 6?~~ Neither: the plugin is in Fortran (Phase 3).
- ~~Minimum gfortran?~~ The gfortran in the pixi environment (16) is the one supported compiler for now; no older-version support.
