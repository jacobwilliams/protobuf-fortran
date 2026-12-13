"""Benchmark JSON (json-fortran) against protobuf on the same Fortran data.

1. Generate Fortran for bench/protos/*.proto (see bench_gen.py).
2. Build and run the bench-json test of the bench/ package (release profile).
   json-fortran, a dev-dependency there, is built with -DINT64 so that its
   integers hold int64 values.

Use through `pixi run -e bench bench-json`. The JSON and protobuf files the
benchmark writes go to build/bench/json/.
"""
import os
import pathlib
import subprocess

import bench_gen

root = pathlib.Path(__file__).resolve().parent.parent
exe_suffix = ".exe" if os.name == "nt" else ""
plugin = root / "build" / "install" / "bin" / ("protoc-gen-fortran" + exe_suffix)
work = root / "build" / "bench" / "json"
work.mkdir(parents=True, exist_ok=True)

bench_gen.generate_all(plugin)
subprocess.run(["fpm", "test", "--profile", "release", "--flag", "-DINT64", "bench-json", "--", str(work)],
               cwd=bench_gen.pkg, check=True)
