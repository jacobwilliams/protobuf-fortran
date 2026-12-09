"""Encode test/data/<prefix>_<case>.txtpb into <prefix>_<case>.bin with protoc.

The file-name prefix selects the .proto file and message type (see MESSAGES).

Also writes test/data/descriptor_set.bin: the FileDescriptorSet of the test
protos and everything they import, with source info, for round-trip tests of
the generated descriptor types.
"""
import pathlib
import subprocess

MESSAGES = {
    "scalars": ("wire_test.proto", "pbtest.Scalars"),
    "sample": ("sample.proto", "pbtest.Sample"),
    "proto2": ("proto2_test.proto", "pbtest2.Defaults"),
    "group": ("proto2_test.proto", "pbtest2.WithGroup"),
    "packed": ("repeated_test.proto", "pbrep.Packed"),
    "unpacked": ("repeated_test.proto", "pbrep.Unpacked"),
    "wkt": ("wkt_test.proto", "pbwkt.AllWkt"),
}

root = pathlib.Path(__file__).resolve().parent.parent
protos = root / "test" / "protos"
data = root / "test" / "data"
for txt in sorted(data.glob("*.txtpb")):
    proto, message = MESSAGES[txt.stem.split("_", 1)[0]]
    out = txt.with_suffix(".bin")
    with txt.open("rb") as fin, out.open("wb") as fout:
        subprocess.run(
            ["protoc", f"-I{protos}", f"--encode={message}", proto],
            stdin=fin, stdout=fout, check=True,
        )
    print(f"{out.relative_to(root)}: {out.stat().st_size} bytes")

ds = data / "descriptor_set.bin"
subprocess.run(
    ["protoc", f"-I{protos}", "--include_imports", "--include_source_info", f"--descriptor_set_out={ds}",
     "sample.proto", "proto2_test.proto", "repeated_test.proto", "wkt_test.proto",
     "google/protobuf/descriptor.proto", "google/protobuf/compiler/plugin.proto"],
    check=True,
)
print(f"{ds.relative_to(root)}: {ds.stat().st_size} bytes")
