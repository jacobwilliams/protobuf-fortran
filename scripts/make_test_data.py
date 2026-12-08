"""Encode test/data/<prefix>_<case>.txtpb into <prefix>_<case>.bin with protoc.

The file-name prefix selects the .proto file and message type (see MESSAGES).
"""
import pathlib
import subprocess

MESSAGES = {
    "scalars": ("wire_test.proto", "pbtest.Scalars"),
    "sample": ("sample.proto", "pbtest.Sample"),
    "proto2": ("proto2_test.proto", "pbtest2.Defaults"),
    "group": ("proto2_test.proto", "pbtest2.WithGroup"),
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
