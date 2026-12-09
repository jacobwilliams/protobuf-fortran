"""Run protobuf's conformance suite against the Fortran testee.

1. Generate Fortran for conformance.proto and the test message protos (from the
   protobuf checkout made by build_conformance.py) into conformance/src/generated/.
2. Build the testee (conformance/, an fpm package depending on this library).
3. Run conformance_test_runner with conformance/failure_list.txt.

Extra arguments are passed to the runner (for example `--test <name>`), except
`--coverage`: generate with the instrumented plugin in build/coverage and build
the testee with `--coverage` (debug), for `pixi run -e coverage coverage`.
Use through `pixi run -e conformance conformance`.
"""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parent.parent
work = root / "build" / "conformance"
proto_src = work / "protobuf"
exe_suffix = ".exe" if os.name == "nt" else ""
args = sys.argv[1:]
coverage = "--coverage" in args
if coverage:
    args.remove("--coverage")
plugin = root / "build" / ("coverage" if coverage else "install") / "bin" / ("protoc-gen-fortran" + exe_suffix)
runner = work / "bin" / ("conformance_test_runner" + exe_suffix)
pkg = root / "conformance"
gen = pkg / "src" / "generated"

protos = [
    ("conformance", "conformance.proto"),
    ("src", "google/protobuf/test_messages_proto3.proto"),
    ("src", "google/protobuf/test_messages_proto2.proto"),
]

shutil.rmtree(gen, ignore_errors=True)
gen.mkdir(parents=True)
with tempfile.TemporaryDirectory() as tmp:
    for inc, proto in protos:
        subprocess.run(
            ["protoc", f"--plugin=protoc-gen-fortran={plugin}", f"--fortran_out={tmp}",
             f"-I{proto_src / inc}", f"-I{proto_src / 'src'}", proto],
            check=True,
        )
    for f in pathlib.Path(tmp).rglob("*.f90"):
        shutil.copyfile(f, gen / f.name)

build = ["--profile", "debug", "--flag", "--coverage"] if coverage else ["--profile", "release"]
subprocess.run(["fpm", "install", *build, "--prefix", str(work / "testee")], cwd=pkg, check=True)
testee = work / "testee" / "bin" / ("conformance-fortran" + exe_suffix)

result = subprocess.run(
    [str(runner), "--failure_list", str(pkg / "failure_list.txt"),
     "--output_dir", str(work), *args, str(testee)],
)
sys.exit(result.returncode)
