# protobuf-fortran

A pure modern Fortran implementation of [Protocol Buffers](https://protobuf.dev): a runtime library for the binary wire format, and (planned) a `protoc` plugin that generates Fortran modules from `.proto` files.

**Status:** early development. The wire-format runtime (Phase 1 of [PLAN.md](PLAN.md)) is in place; message types and the code generator are next.

## Development

The whole toolchain (compilers, fpm, `protoc`, Python) comes from [pixi](https://pixi.sh); nothing else needs to be installed.

```sh
pixi run test                  # gfortran 16 (default environment)
pixi run -e gfortran-min test  # oldest supported gfortran
pixi run -e ifx test           # Intel ifx (linux-64 only)
pixi run test-data             # regenerate test/data/*.bin with protoc
```

Each compiler environment sets `FPM_FC` and its own `FPM_BUILD_DIR`, so builds for different compilers do not share object files.

## Layout

| Path | Contents |
|---|---|
| `src/pb_kinds.f90` | kinds, wire types, limits, status codes |
| `src/pb_buffer.f90` | `pb_output` (growable buffer) and `pb_input` (bounds-checked cursor) |
| `src/pb_wire.f90` | varint, zigzag, fixed, float, tag and length-delimited encode/decode; field skipping |
| `src/pb_repeated.f90` | growable arrays for repeated fields |
| `src/pb_message.f90` | abstract `pb_message` base type, embedded messages, unknown fields |
| `src/pb_runtime.f90` | umbrella module: `use pb_runtime` |
| `test/` | unit tests and golden-byte tests against `protoc --encode` |

## License

BSD-3-Clause (to match upstream protobuf).
