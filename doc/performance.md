# Performance

`pixi run -e bench bench` builds `bench/` (Fortran, release profile) and a C++ counterpart linked against the environment's `libprotobuf`. Both programs read the same bytes, which the Fortran program writes, and report throughput in MB/s of encoded data. Pass `--fortran-only` to skip the C++ build. The C++ part is set up for Linux and macOS.

## Workloads

All four are defined in [bench/protos/bench.proto](../bench/protos/bench.proto).

| Workload | Size | Shape |
|---|---|---|
| `records` | 6.1 MB | 20,000 records. Each has an id, a name, 16 packed doubles, 8 packed int32s, a nested point, 3 tags, 24 bytes of data, a 2-entry map and a few scalars. |
| `points` | 5.8 MB | 200,000 small messages of 3 doubles each. |
| `tree` | 0.8 MB | A tree of about 98,000 nodes, 7 levels deep with 5 children per node. |
| `map` | 0.8 MB | One map with 50,000 string keys. |

## Results

Measured on an Apple M5 with gfortran 16.2 (`-O3`) and clang 21 with libprotobuf 7.36.2 (`-O2`), on 2026-12-12; each figure is the median of three runs. Ratios vary by about ±10% from run to run.

| Workload | Operation | Fortran MB/s | C++ MB/s | Fortran/C++ |
|---|---|---:|---:|---:|
| records | serialize | 2083 | 2618 | 0.80 |
| records | parse into a new object | 469 | 800 | 0.59 |
| records | parse into the same object | 1449 | 1658 | 0.87 |
| points | serialize | 2451 | 2849 | 0.86 |
| points | parse into a new object | 2008 | 1176 | 1.71 |
| points | parse into the same object | 3492 | 5883 | 0.59 |
| tree | serialize | 597 | 480 | 1.24 |
| tree | parse into a new object | 84 | 152 | 0.55 |
| tree | parse into the same object | 411 | 626 | 0.66 |
| map | serialize | 1232 | 768 | 1.60 |
| map | parse into a new object | 258 | 412 | 0.63 |
| map | parse into the same object | 646 | 412 | 1.57 |

"Parse into the same object" parses the same input over and over into one object, as a loop reading a stream of similar messages does. Both libraries then reuse the storage the object already holds.

## Where the Fortran code is slower

- **Memory allocation dominates parsing into a new object.** Every string, array and submessage is a separate allocatable. Parsing into the same object avoids most of it, but not all:
  - a string or bytes value of a different length is reallocated;
  - a repeated message field with fewer elements than before is trimmed by copying the elements kept.
- **Many tiny messages** (`points`, 0.59× when reused): each element costs a token pushed by the parent's `pb_scan` and one call to the decoder generated for messages with only scalar fields numbered 1 to 15. C++ inlines all of it. Other nested messages take four runtime calls each. Every message also carries a 64-byte descriptor for `unknown_fields`, so a `Point` takes 88 bytes instead of 24.
- **Calls into the runtime are not inlined.** gfortran inlines across modules only with link-time optimization (`-flto`), and only when the objects are linked directly: fpm links programs against the library's static archive, where LTO has no effect (on macOS, measured). Built outside fpm with `-flto`, the benchmark makes about half as many calls into the runtime.
- **Parsing copies the input.** `parse` copies the bytes into its `pb_input` (about 10% of the time for `points`).
- **Serializing computes the size first.** `serialize()` calls `byte_size()` to allocate an exactly sized buffer. Dropping that pass and letting the buffer grow made trees and maps 5–10% faster but large flat messages 13–25% slower (the buffer is copied as it doubles and again at the end), so the size pass stays.
- **Every string is a separate allocation.** C++ stores short strings inside the `std::string` object, so parsing the `map` workload into a new object allocates nothing per key; the Fortran code allocates each key on parse and frees it with the object. Parsing into the same object keeps keys of the same length, which is why `map` is faster than C++ there.

## Against JSON

`pixi run -e bench bench-json` compares protobuf with JSON written and read by [json-fortran](https://github.com/jacobwilliams/json-fortran), on the same Fortran data. It is the `bench-json` test of the `bench/` package ([bench/test/bench_json.f90](../bench/test/bench_json.f90)), where json-fortran 9.3.1 is a dev-dependency built with `-DINT64`, so that its integers hold `int64` values.

For JSON, each operation goes through a json-fortran tree, as a program does when it maps its own types to JSON. To encode, the tree is built from the Fortran data and printed compactly. To decode, the text is parsed and each field is copied into the Fortran data, looked up by name. Decoding fills a new object for both formats. "Write" and "read" are the same with a file. Before timing, every workload is checked: the data decoded from JSON must encode to the original protobuf bytes.

The workloads are defined in [bench/protos/json_bench.proto](../bench/protos/json_bench.proto):

| Workload | Shape |
|---|---|
| `table` | 20,000 rows, each an `int32`, `int64`, `uint32`, `float`, `double`, `bool`, string and enum. |
| `arrays` | 100,000 each of `double`, `float`, `int32`, `int64` and `bool`, as arrays. |
| `text` | 20,000 lines of text, including quotes, backslashes, tabs, newlines and non-ASCII characters, and a map of 2,000 string pairs. |
| `tree` | A tree of about 19,500 nodes, 6 levels deep with 5 children per node, each with an `int32` and a string. |

Measured on the same machine on 2026-12-12 (one run). Times are in milliseconds per operation:

| Workload | Operation | protobuf | JSON | JSON/protobuf |
|---|---|---:|---:|---:|
| table | encode | 0.71 | 135 | 190 |
| table | decode | 1.31 | 127 | 97 |
| table | write file | 0.78 | 165 | 211 |
| table | read file | 1.34 | 133 | 99 |
| table | size (MB) | 1.00 | 3.21 | 3.2 |
| arrays | encode | 1.21 | 374 | 310 |
| arrays | decode | 1.39 | 262 | 189 |
| arrays | write file | 1.33 | 426 | 320 |
| arrays | read file | 1.60 | 272 | 171 |
| arrays | size (MB) | 2.74 | 6.95 | 2.5 |
| text | encode | 0.26 | 13.2 | 51 |
| text | decode | 1.32 | 13.8 | 10 |
| text | write file | 0.41 | 15.3 | 37 |
| text | read file | 1.44 | 15.6 | 11 |
| text | size (MB) | 1.67 | 1.72 | 1.0 |
| tree | encode | 0.29 | 28.7 | 99 |
| tree | decode | 1.86 | 34.3 | 18 |
| tree | write file | 0.36 | 38.2 | 106 |
| tree | read file | 1.97 | 35.5 | 18 |
| tree | size (MB) | 0.26 | 0.65 | 2.5 |

- **Numbers cost the most.** In JSON every number is formatted as text and parsed back, and every value is a node of the tree. Protobuf copies fixed-size values and packs arrays. The numeric `arrays` workload shows the widest gap, 170 to 320 times, and its JSON is 2.5 times larger.
- **Text costs the least.** Both formats copy strings mostly as they are, and the sizes are nearly equal. Protobuf is still 10 to 50 times faster, because JSON builds a tree node per value and escapes the strings.
- **Files add little to either format.** Each write or read is one file, which the operating system caches.

