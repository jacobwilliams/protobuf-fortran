"""Encode every test/data/<name>.txtpb as pbtest.Scalars into <name>.bin with protoc."""
import pathlib
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parent.parent
data = root / "test" / "data"
for txt in sorted(data.glob("*.txtpb")):
    out = txt.with_suffix(".bin")
    with txt.open("rb") as fin, out.open("wb") as fout:
        subprocess.run(
            ["protoc", f"-I{root / 'test' / 'protos'}", "--encode=pbtest.Scalars", "wire_test.proto"],
            stdin=fin, stdout=fout, check=True,
        )
    print(f"{out.relative_to(root)}: {out.stat().st_size} bytes")
sys.exit(0)
