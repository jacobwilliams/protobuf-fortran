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

Measured on an Apple M5 with gfortran 16.2 (`-O3`) and clang 21 with libprotobuf 7.36.2 (`-O2`), on 2026-12-07. Ratios vary by about ±10% from run to run.

| Workload | Operation | Fortran MB/s | C++ MB/s | Fortran/C++ |
|---|---|---:|---:|---:|
| records | serialize | 1500 | 2407 | 0.62 |
| records | parse into a new object | 351 | 800 | 0.44 |
| points | serialize | 1785 | 2693 | 0.66 |
| points | parse into a new object | 856 | 1084 | 0.79 |
| tree | serialize | 443 | 430 | 1.03 |
| tree | parse into a new object | 69 | 142 | 0.48 |
| map | serialize | 818 | 688 | 1.19 |
| map | parse into a new object | 98 | 359 | 0.27 |

The benchmark also measures `parse` into the same object over and over. C++ is 4 to 8 times faster at that, because its message objects keep their allocated memory across parses. In Fortran, `parse` first calls `clear()`, which frees everything, so `parse` costs the same as parsing into a new object.

## What made it fast

These are the speedups over the first version of the generated code:

| | records | points | tree | map |
|---|---:|---:|---:|---:|
| serialize | 4.4× | 2.4× | 6× | 5× |
| parse | 4.4× | 2.5× | 7× | quadratic → linear |

- **Repeated message, string and bytes fields, and maps, are allocated once.** Before parsing a message, a quick scan of its tags counts these fields, and each array is allocated at its final size. Elements are then parsed in place. Previously, growing an array copied every element in full (deep-copied), and so did trimming it to size at the end. In the tree, that happened again at every level.
- **Duplicate map keys are removed after the loop.** When a key is repeated, the last value wins. Small maps are checked pair by pair. Larger maps use a stable sort, which is O(n log n); the old linear search per entry was O(n²).
- **Packed arrays are decoded in one call.** A runtime reader (`pb_read_packed_*`) works out the element count from the length prefix, allocates the array once, and decodes in a tight loop.
- **Nested messages are written in one pass.** The body is written first, after a one-byte placeholder for its length, and is moved right only if the length needs more bytes. Previously, writing each nested message computed its size first, so a tree cost (nodes × depth).
- **Fewer copies:**
  - Strings are read and written directly, without temporary byte arrays.
  - `serialize()` returns its exactly sized buffer instead of copying it.
- **Faster paths for common cases:**
  - One-byte tags and varints are decoded inline.
  - Fixed-size values are copied with a single `transfer` on little-endian hosts (detected at compile time), with a byte-by-byte fallback otherwise.
  - Bounds checks are done inline, not by calling procedures in another module.

## What is left

- **Memory allocation dominates parsing.** Every string, array and submessage is a separate allocatable, so a parse allocates them all and the next `clear()` frees them all.
  - Fixing this would need memory reuse across parses, such as an arena or `clear()` keeping storage. That doesn't fit naturally with Fortran allocatables.
  - Every message also carries a 64-byte descriptor for `unknown_fields`, so a `Point` takes 88 bytes instead of 24.
- **Every field costs a procedure call into the runtime**, because the runtime and the generated code are separate modules. Link-time optimization (`-flto`) did not help with gfortran 16.
- **Large maps with string keys copy every key once** to sort them.
