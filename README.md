<p align="center"><img src="media/logo.svg" alt="protobuf-fortran logo" width="128"></p>

# protobuf-fortran

[![Language](https://img.shields.io/badge/-Fortran-734f96?logo=fortran&logoColor=white)](https://github.com/topics/fortran)
[![Docs](https://img.shields.io/badge/docs-API%20reference-blue.svg)](https://jacobwilliams.github.io/protobuf-fortran/)
[![CI](https://github.com/jacobwilliams/protobuf-fortran/actions/workflows/ci.yml/badge.svg)](https://github.com/jacobwilliams/protobuf-fortran/actions/workflows/ci.yml)
[![codecov](https://codecov.io/gh/jacobwilliams/protobuf-fortran/branch/master/graph/badge.svg)](https://codecov.io/gh/jacobwilliams/protobuf-fortran)

A pure modern Fortran implementation of [Protocol Buffers](https://protobuf.dev): a runtime library for the binary wire format, and `protoc-gen-fortran`, a `protoc` plugin (written in Fortran) that generates Fortran modules from `.proto` files.

**Status:** early development. The runtime and the code generator support proto3 and proto2 (binary format), and pass all 1414 binary-format tests of protobuf's conformance suite. JSON and text format are not implemented. See [PLAN.md](PLAN.md).

## Using it

Add the library to your `fpm.toml`, install the plugin, and generate code from your `.proto` files:

```toml
[dependencies]
protobuf-fortran = { git = "https://github.com/jacobwilliams/protobuf-fortran" }
```

```sh
fpm install --profile release                              # in a clone of this repository: puts protoc-gen-fortran in ~/.local/bin
protoc --fortran_out=src/generated -I protos weather.proto # in your project
```

```fortran
use weather_weather_pb, only: station
type(station) :: s
s%id = 'KBOS'
bytes = s%serialize()
call s%parse(bytes, stat, errmsg)
```

- [doc/user-guide.md](doc/user-guide.md): setup, reading and writing messages, files and streams, errors.
- [doc/generated-code.md](doc/generated-code.md): reference for what the generated modules contain.
- [example/](example/): runnable programs (`fpm run --example station_file`, `fpm run --example delimited`).
- [API reference](https://jacobwilliams.github.io/protobuf-fortran/), built with [FORD](https://github.com/Fortran-FOSS-Programmers/ford) (`pixi run -e docs docs` builds it locally into `build/doc/`).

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
pixi run -e bench bench-json   # protobuf against JSON (json-fortran) in Fortran (doc/performance.md)
pixi run -e docs docs          # API reference (FORD) into build/doc
pixi run -e coverage coverage  # line coverage of src/ over the tests, the plugin and conformance (build/coverage.xml)
pixi run fpm run --example --all   # run the example programs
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
| `example/` | example programs, `example/protos/weather.proto` and its generated module |
| `doc/` | user guide, generated-code reference, benchmark results; `ford.md` configures the API reference |
| `conformance/` | conformance testee (separate fpm package) and failure list |
| `bench/` | benchmark programs, Fortran and C++ ([doc/performance.md](doc/performance.md)) |
| `src/protoc_gen/`, `app/` | the code generator and the `protoc-gen-fortran` program |
| `test/protos/`, `test/generated/` | `.proto` fixtures and their generated Fortran (checked in; CI checks they are current) |
| `test/` | unit tests and golden-byte tests against `protoc --encode` |

## License

BSD-3-Clause (to match upstream protobuf).
