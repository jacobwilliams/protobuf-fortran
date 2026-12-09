---
project: protobuf-fortran
summary: Protocol Buffers for modern Fortran
author: Jacob Williams
license: bsd
src_dir: ./src
exclude_dir: ./src/protoc_gen
output_dir: ./build/doc
display: public
         protected
source: true
graph: true
search: true
preprocess: true
md_extensions: markdown.extensions.toc
---

A pure Fortran implementation of [Protocol Buffers](https://protobuf.dev): the
runtime library for the binary wire format, and the generated types for the
well-known `.proto` files.

This is the API reference. Start with the user guide (`doc/user-guide.md` in
the repository); `doc/generated-code.md` describes what `protoc-gen-fortran`
generates.

Most programs need only:

- the generated module for their `.proto` file, whose message types extend
  [[pb_message]] and have `serialize`, `parse`, `byte_size`, `clear` and
  `is_initialized`;
- `use pb_runtime`, for the kinds, the `PB_*` status codes and
  [[pb_error_message]], and for streaming with [[pb_output]] and [[pb_input]].
