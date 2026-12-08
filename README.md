# protobuf-fortran

A pure modern Fortran implementation of [Protocol Buffers](https://protobuf.dev): a runtime library for the binary wire format, and `protoc-gen-fortran`, a `protoc` plugin (written in Fortran) that generates Fortran modules from `.proto` files.

**Status:** early development. The runtime and the code generator support proto3 and proto2 (binary format), and pass all 1414 binary-format tests of protobuf's conformance suite. JSON and text format are not implemented. See [PLAN.md](PLAN.md).

## Generating code

```sh
pixi run plugin    # builds build/install/bin/protoc-gen-fortran
protoc --plugin=protoc-gen-fortran=build/install/bin/protoc-gen-fortran --fortran_out=gen foo.proto
```

What the generated modules contain: [doc/generated-code.md](doc/generated-code.md).

The plugin is self-hosted: it reads `protoc`'s request with Fortran types generated from `descriptor.proto` and `plugin.proto` by the plugin itself (`src/google/protobuf/`). Only `protoc` and a Fortran compiler are needed; no Python.

## Development

The whole toolchain (compilers, fpm, `protoc`, Python) comes from [pixi](https://pixi.sh); nothing else needs to be installed.

```sh
pixi run test                  # gfortran 16 (default environment)
pixi run -e ifx test           # Intel ifx (linux-64 only)
pixi run test-checked          # gfortran runtime checks, warnings as errors
pixi run test-data             # regenerate test/data/*.bin with protoc
pixi run regen                 # rebuild the plugin and regenerate all generated Fortran
pixi run -e conformance conformance   # protobuf's conformance suite (builds the runner on first use)
pixi run -e bench bench        # encode/decode benchmark against the C++ library (doc/performance.md)
```

Each compiler environment sets `FPM_FC`. fpm keeps builds for different compilers and flags apart by itself (`build/<compiler>_<hash>`).

## Layout

| Path | Contents |
|---|---|
| `src/pb_kinds.f90` | kinds, wire types, limits, status codes |
| `src/pb_buffer.f90` | `pb_output` (growable buffer) and `pb_input` (bounds-checked cursor) |
| `src/pb_wire.f90` | varint, zigzag, fixed, float, tag and length-delimited encode/decode; field skipping |
| `src/pb_repeated.f90` | growable arrays for repeated fields, map key helpers |
| `src/pb_packed.f90` | readers for packed repeated scalars |
| `src/pb_message.f90` | abstract `pb_message` base type, embedded messages, unknown fields |
| `src/pb_stdio.F90` | binary standard input/output |
| `src/pb_runtime.f90` | umbrella module: `use pb_runtime` |
| `src/google/protobuf/` | generated types for `descriptor.proto`, `plugin.proto` and the well-known types |
| `conformance/` | conformance testee (separate fpm package) and failure list |
| `bench/` | benchmark programs, Fortran and C++ ([doc/performance.md](doc/performance.md)) |
| `src/protoc_gen/`, `app/` | the code generator and the `protoc-gen-fortran` program |
| `test/protos/`, `test/generated/` | `.proto` fixtures and their generated Fortran (checked in; CI checks they are current) |
| `test/` | unit tests and golden-byte tests against `protoc --encode` |

## License

BSD-3-Clause (to match upstream protobuf).
