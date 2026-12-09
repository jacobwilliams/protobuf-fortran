"""Regenerate every checked-in generated Fortran file with protoc-gen-fortran.

- src/google/protobuf/{descriptor,compiler/plugin}_pb.f90: the plugin's own
  input types (self-hosting: the plugin is built from this output).
- src/google/protobuf/*_pb.f90: the other well-known types.
- test/generated/*_pb.f90: fixtures from test/protos/*.proto.
- example/generated/*_pb.f90: from example/protos/*.proto.

Run through `pixi run regen`, which installs the plugin into build/install first.
CI runs this and fails if the result differs from what is committed.

Options:
  --plugin PATH  use this protoc-gen-fortran (default build/install/bin/...)
  --check        don't write anything; exit 1 if the output differs from the
                 committed files (used by the coverage run)
"""
import argparse
import filecmp
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parent.parent
exe = "protoc-gen-fortran" + (".exe" if os.name == "nt" else "")
args = argparse.ArgumentParser()
args.add_argument("--plugin", type=pathlib.Path, default=root / "build" / "install" / "bin" / exe)
args.add_argument("--check", action="store_true")
args = args.parse_args()
plugin = args.plugin.resolve()
include = pathlib.Path(os.environ["CONDA_PREFIX"]) / ("Library/include" if os.name == "nt" else "include")

JOBS = [
    # (include dir, proto files, output dir)
    (include, ["google/protobuf/descriptor.proto", "google/protobuf/compiler/plugin.proto"], root / "src"),
    # well-known types, shipped with the library
    (include, [f"google/protobuf/{name}.proto" for name in (
        "any", "api", "duration", "empty", "field_mask", "source_context",
        "struct", "timestamp", "type", "wrappers")], root / "src"),
    (root / "test" / "protos", ["sample.proto", "proto2_test.proto", "repeated_test.proto", "wkt_test.proto"], root / "test" / "generated"),
    (root / "example" / "protos", ["weather.proto"], root / "example" / "generated"),
]

stale = []
for inc, protos, dest in JOBS:
    # Generate into a scratch directory first, so a failed run leaves the tree untouched.
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(
            ["protoc", f"--plugin=protoc-gen-fortran={plugin}", f"--fortran_out={tmp}", f"-I{inc}", *protos],
            check=True,
        )
        for f in pathlib.Path(tmp).rglob("*.f90"):
            rel = f.relative_to(tmp)
            target = dest / rel
            # test and example output is flattened; library files keep their package path
            if dest.name == "generated":
                target = dest / rel.name
            if args.check:
                if not (target.exists() and filecmp.cmp(f, target, shallow=False)):
                    stale.append(target)
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(f, target)
            print(f"{target.relative_to(root)}")
for t in stale:
    print(f"differs: {t.relative_to(root)}")
sys.exit(1 if stale else 0)
