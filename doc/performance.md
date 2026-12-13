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
| records | serialize | 2054 | 2551 | 0.81 |
| records | parse into a new object | 471 | 774 | 0.61 |
| records | parse into the same object | 1391 | 1596 | 0.87 |
| points | serialize | 2453 | 2814 | 0.87 |
| points | parse into a new object | 1982 | 1127 | 1.76 |
| points | parse into the same object | 3474 | 5812 | 0.60 |
| tree | serialize | 595 | 481 | 1.24 |
| tree | parse into a new object | 85 | 149 | 0.57 |
| tree | parse into the same object | 400 | 604 | 0.66 |
| map | serialize | 1188 | 771 | 1.54 |
| map | parse into a new object | 96 | 392 | 0.24 |
| map | parse into the same object | 144 | 388 | 0.37 |

"Parse into the same object" parses the same input over and over into one object, as a loop reading a stream of similar messages does. Both libraries reuse the object's storage then; see below.

## What made it fast

These are the speedups over the first version of the generated code:

| | records | points | tree | map |
|---|---:|---:|---:|---:|
| serialize | 6× | 3.3× | 8× | 7.5× |
| parse | 5.5× | 4.6× | 8× | quadratic → linear |

- **Each message's fields are read in one runtime call.** `pb_scan` reads all the tags of the message being parsed, decodes its scalar values and the lengths of its length-delimited fields, and pushes one token per field (slot, position, value) onto a stack in `pb_input`. Generated `parse_from` then loops over its tokens without calling the runtime: scalars are assigned from the decoded values, and nested messages are entered at the position and length in their token. Only strings, bytes, packed arrays and unknown fields call the runtime again. The generated code passes a constant table mapping each tag key (field × 8 + wire type) to a slot, so the runtime knows which fields the message has. The scan's inner loop works on plain arrays and locals, which gfortran keeps in registers, and hands anything unusual (long tags, groups, unknown fields, malformed input) to a general routine. This removed about two thirds of the calls per field: points parse 33% faster, records 39% and trees 76%.
- **Flat nested messages skip the scan.** A message whose fields are all singular scalars with field numbers 1 to 15 (such as `Point`, or a `map<int32, int64>` entry) gets a generated `<msg>_parse_flat`. When it is nested in another message of the same file, the parent calls it directly on the token's bytes, instead of `pb_enter_token`, `parse_from`, `pb_scan` and `pb_leave_message`. It decodes the one-byte tags and values in a single loop with no runtime calls. Anything else, such as an unknown field, a wrong wire type or a truncated value, makes it return `ok = .false.`, and the parent parses the body again the general way. This is safe because re-reading scalars gives the same result. Points parse 2.2 times faster into the same object and 1.7 times faster into a new one.
- **Repeated message, string and bytes fields, and maps, are allocated once.** The scan also counts each field, so each array is allocated at its final size before the fields are parsed. Elements are then parsed in place. Previously, growing an array copied every element in full (deep-copied), and so did trimming it to size at the end. In the tree, that happened again at every level.
- **Duplicate map keys are removed after the loop.** When a key is repeated, the last value wins. Small maps are checked pair by pair. Larger maps use a stable sort, which is O(n log n); the old linear search per entry was O(n²).
- **Packed arrays are decoded in one call.** A runtime reader (`pb_read_packed_*`) works out the element count from the length prefix, allocates the array once, and decodes in a tight loop.
- **Fewer calls into the runtime.** The runtime and the generated code are separate modules, and gfortran doesn't inline across modules (see below), so the generated code makes fewer, larger calls:
  - Each field is written by one call, `pb_write_<type>_field(out, key, value)`, with the tag precomputed as a constant `key` (field × 8 + wire type).
  - A packed field is written by one call, `pb_write_packed_<type>`, which sizes the run, grows the buffer once and writes without further checks. Fixed-size values are copied one `transfer` per element; a single `transfer` of the whole array was slower.
  - The packed readers decode with helpers in their own module (one-byte varints and fixed-size values inline), not one call per value into `pb_wire`.
  - Nested messages of a type in the same module call its procedures directly (`node_parse_from(...)`), not through the `class(pb_message)` type-bound procedure; `pb_begin_message`/`pb_end_message` and `pb_enter_token`/`pb_leave_message` do the framing.
- **Parsing into an object reuses its storage.** `parse` doesn't free the object first. Generated `parse_from`, when `in%reuse` is set, resets scalars, oneofs and unknown fields, refills repeated fields from the first element (reusing the allocated elements and their strings), and clears the singular string, bytes and message fields that the input lacks at the end. Strings and bytes keep their storage when the new value has the same length. A singular message field is replaced on its first occurrence and merged on later ones, as protobuf requires. Records parse 3 times faster this way and trees 4.8 times.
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
- **Many tiny messages** (`points`, 0.60× when reused): each element is still one token pushed by the parent's `pb_scan` and one call to the flat parse, and C++ inlines all of it. Nested messages that aren't flat (with strings, submessages or repeated fields) still take four calls each. Every message also carries a 64-byte descriptor for `unknown_fields`, so a `Point` takes 88 bytes instead of 24.
- **Calls into the runtime are not inlined.** gfortran inlines across modules only with link-time optimization (`-flto`), and only when the objects are linked directly: fpm links programs against the library's static archive, where LTO has no effect (on macOS, measured). Built outside fpm with `-flto`, the benchmark makes about half as many calls into the runtime.
- **Parsing copies the input.** `parse` copies the bytes into its `pb_input` (about 10% of the time for `points`).
- **Serializing still computes the size first.** `serialize()` calls `byte_size()` to allocate an exactly sized buffer. Dropping that pass and letting the buffer grow made trees and maps 5–10% faster but large flat messages 13–25% slower (the buffer is copied as it doubles and again at the end), so the size pass stays.
- **Large maps with string keys copy every key once** to sort them.
