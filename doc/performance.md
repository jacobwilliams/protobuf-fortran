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

Measured on an Apple M5 with gfortran 16.2 (`-O3`) and clang 21 with libprotobuf 7.36.2 (`-O2`), on 2026-12-09; each figure is the median of three runs. Ratios vary by about ±10% from run to run, mostly because the C++ figures do.

| Workload | Operation | Fortran MB/s | C++ MB/s | Fortran/C++ |
|---|---|---:|---:|---:|
| records | serialize | 2101 | 2529 | 0.83 |
| records | parse into a new object | 460 | 761 | 0.60 |
| records | parse into the same object | 1228 | 1422 | 0.86 |
| points | serialize | 2344 | 2775 | 0.84 |
| points | parse into a new object | 1089 | 1212 | 0.90 |
| points | parse into the same object | 1393 | 5777 | 0.24 |
| tree | serialize | 598 | 470 | 1.27 |
| tree | parse into a new object | 85 | 156 | 0.54 |
| tree | parse into the same object | 295 | 597 | 0.49 |
| map | serialize | 1195 | 801 | 1.49 |
| map | parse into a new object | 100 | 416 | 0.24 |
| map | parse into the same object | 156 | 412 | 0.38 |

"Parse into the same object" parses the same input over and over into one object, as a loop reading a stream of similar messages does. Both libraries reuse the object's storage then; see below.

## What made it fast

These are the speedups over the first version of the generated code:

| | records | points | tree | map |
|---|---:|---:|---:|---:|
| serialize | 6× | 3.3× | 8× | 7.5× |
| parse | 5.5× | 2.8× | 8× | quadratic → linear |

- **Repeated message, string and bytes fields, and maps, are allocated once.** Before parsing a message, a quick scan of its tags counts these fields, and each array is allocated at its final size. The scan skips values inline (one-byte tags and lengths, varints, fixed-size values) and calls the runtime only for longer lengths and groups. Elements are then parsed in place. Previously, growing an array copied every element in full (deep-copied), and so did trimming it to size at the end. In the tree, that happened again at every level.
- **Duplicate map keys are removed after the loop.** When a key is repeated, the last value wins. Small maps are checked pair by pair. Larger maps use a stable sort, which is O(n log n); the old linear search per entry was O(n²).
- **Packed arrays are decoded in one call.** A runtime reader (`pb_read_packed_*`) works out the element count from the length prefix, allocates the array once, and decodes in a tight loop.
- **Fewer calls into the runtime.** The runtime and the generated code are separate modules, and gfortran doesn't inline across modules (see below), so the generated code makes fewer, larger calls:
  - Each field is written by one call, `pb_write_<type>_field(out, key, value)`, with the tag precomputed as a constant `key` (field × 8 + wire type).
  - A packed field is written by one call, `pb_write_packed_<type>`, which sizes the run, grows the buffer once and writes without further checks. Fixed-size values are copied one `transfer` per element; a single `transfer` of the whole array was slower.
  - The packed readers decode with helpers in their own module (one-byte varints and fixed-size values inline), not one call per value into `pb_wire`.
  - The hot read paths are emitted into each generated module as private helpers (`pbl_tag`, `pbl_int32`, `pbl_double`, `pbl_enter`, `pbl_leave`, ...), which gfortran inlines into `parse_from`. Each handles the common case (a one-byte tag, varint or length; a fixed-size value with enough bytes left on a little-endian host) and calls the runtime otherwise. Only the helpers a module uses are emitted.
  - Nested messages of a type in the same module call its procedures directly (`node_parse_from(...)`), not through the `class(pb_message)` type-bound procedure; `pb_begin_message`/`pb_end_message` and `pb_enter_message`/`pb_leave_message` do the framing.
- **Parsing into an object reuses its storage.** `parse` doesn't free the object first. Generated `parse_from`, when `in%reuse` is set, resets scalars, oneofs and unknown fields, refills repeated fields from the first element (reusing the allocated elements and their strings), and clears the singular string, bytes and message fields that the input lacks at the end. Strings and bytes keep their storage when the new value has the same length. A singular message field is replaced on its first occurrence and merged on later ones, as protobuf requires. Records parse 2.7 times faster this way and trees 3.5 times.
- **Nested messages are written in one pass.** The body is written first, after a one-byte placeholder for its length, and is moved right only if the length needs more bytes. Previously, writing each nested message computed its size first, so a tree cost (nodes × depth).
- **Fewer copies:**
  - Strings are read and written directly, without temporary byte arrays.
  - `serialize()` returns its exactly sized buffer instead of copying it.
- **Faster paths for common cases:**
  - One-byte tags and varints are decoded inline.
  - Fixed-size values are copied with a single `transfer` on little-endian hosts (detected at compile time), with a byte-by-byte fallback otherwise.
  - Bounds checks are done inline, not by calling procedures in another module.

## What is left

- **Memory allocation dominates parsing into a new object.** Every string, array and submessage is a separate allocatable. Parsing into the same object avoids most of it, but not all:
  - a string or bytes value of a different length is reallocated;
  - a repeated message field with fewer elements than before is trimmed by copying the elements kept.
- **The counting scan** still takes 15–25% of parse time in `points`, `tree` and `records`: every message is read twice, once to count and once to parse. C++ grows its arrays instead.
- **Strings and lengths in `records`** go through `pb_read_string` and `pb_read_length` in the runtime, plus a `memmove` per string.
- **Many tiny messages** (`points`, 0.24× when reused): per element, the cost is the count scan, the reset and the framing; C++ does far less per element. Every message also carries a 64-byte descriptor for `unknown_fields`, so a `Point` takes 88 bytes instead of 24.
- **Calls into the runtime are not inlined.** The generated helpers above cover the most common paths only. With `-flto` on both compile and link, the binary on macOS has exactly the same calls into the runtime as without it: the toolchain's linker doesn't apply gfortran's link-time optimization. It may work on Linux; not measured.
- **Serializing still computes the size first.** `serialize()` calls `byte_size()` to allocate an exactly sized buffer. Dropping that pass and letting the buffer grow made trees and maps 5–10% faster but large flat messages 13–25% slower (the buffer is copied as it doubles and again at the end), so the size pass stays.
- **Large maps with string keys copy every key once** to sort them.
