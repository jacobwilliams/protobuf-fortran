"""Generate the Fortran for the benchmark protos (used by bench.py and bench_json.py).

Both benchmark programs live in one fpm package (bench/), and fpm reads every
target's sources whichever one is built, so both are generated each time.
"""
import pathlib
import shutil
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parent.parent
pkg = root / "bench"

# (proto file, output directory, whether the directory holds only generated files).
# fpm doesn't look in subdirectories of a test's source directory, so the
# JSON benchmark's module goes next to it.
PROTOS = [
    ("bench.proto", pkg / "src" / "generated", True),
    ("json_bench.proto", pkg / "test", False),
]


def generate_all(plugin):
    for proto, dest, own_dir in PROTOS:
        if own_dir:
            shutil.rmtree(dest, ignore_errors=True)
        dest.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run(["protoc", f"--plugin=protoc-gen-fortran={plugin}", f"--fortran_out={tmp}",
                            f"-I{pkg / 'protos'}", proto], check=True)
            for f in pathlib.Path(tmp).rglob("*.f90"):
                shutil.copyfile(f, dest / f.name)
