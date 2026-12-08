"""Benchmark the Fortran runtime against the C++ protobuf library.

1. Generate Fortran for bench/protos/bench.proto into bench/src/generated/ and
   build bench-fortran (release profile).
2. Generate C++ for the same proto and build bench-cpp against the
   environment's libprotobuf (pkg-config protobuf).
3. Run both on the same bytes (the Fortran program writes them) and print
   throughput in MB/s of encoded data.

Use through `pixi run -e bench bench`. Pass --fortran-only to skip C++.
"""
import os
import pathlib
import shlex
import shutil
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parent.parent
exe_suffix = ".exe" if os.name == "nt" else ""
plugin = root / "build" / "install" / "bin" / ("protoc-gen-fortran" + exe_suffix)
pkg = root / "bench"
gen = pkg / "src" / "generated"
work = root / "build" / "bench"
work.mkdir(parents=True, exist_ok=True)
fortran_only = "--fortran-only" in sys.argv[1:]

# ---- Fortran -----------------------------------------------------------------
shutil.rmtree(gen, ignore_errors=True)
gen.mkdir(parents=True)
with tempfile.TemporaryDirectory() as tmp:
    subprocess.run(["protoc", f"--plugin=protoc-gen-fortran={plugin}", f"--fortran_out={tmp}",
                    f"-I{pkg / 'protos'}", "bench.proto"], check=True)
    for f in pathlib.Path(tmp).rglob("*.f90"):
        shutil.copyfile(f, gen / f.name)
subprocess.run(["fpm", "install", "--profile", "release", "--prefix", str(work)], cwd=pkg, check=True)


def run(exe):
    out = subprocess.run([str(exe), str(work)], check=True, capture_output=True, text=True).stdout
    rows = {}
    for line in out.splitlines():
        name, op, mbs, nbytes = line.split()
        rows[(name, op)] = (float(mbs), int(nbytes))
    return rows


fortran = run(work / "bin" / ("bench-fortran" + exe_suffix))

# ---- C++ ---------------------------------------------------------------------
cpp = {}
if not fortran_only:
    cdir = work / "cpp"
    cdir.mkdir(exist_ok=True)
    subprocess.run(["protoc", f"--cpp_out={cdir}", f"-I{pkg / 'protos'}", "bench.proto"], check=True)
    flags = subprocess.run(["pkg-config", "--cflags", "--libs", "protobuf"],
                           check=True, capture_output=True, text=True).stdout
    cxx = os.environ.get("CXX", "c++")
    exe = cdir / ("bench-cpp" + exe_suffix)
    prefix = os.environ["CONDA_PREFIX"]
    subprocess.run([cxx, "-O2", "-std=c++17", f"-I{cdir}", str(pkg / "cpp" / "bench_cpp.cc"),
                    str(cdir / "bench.pb.cc"), "-o", str(exe), f"-Wl,-rpath,{prefix}/lib",
                    *shlex.split(flags)], check=True)
    cpp = run(exe)

# ---- report ------------------------------------------------------------------
print()
print(f"{'workload':10} {'operation':10} {'size':>9} {'Fortran MB/s':>13}" + ("" if fortran_only else f" {'C++ MB/s':>10} {'Fortran/C++':>11}"))
for (name, op), (mbs, nbytes) in fortran.items():
    line = f"{name:10} {op:10} {nbytes / 1e6:8.2f}M {mbs:13.1f}"
    if (name, op) in cpp:
        c = cpp[(name, op)][0]
        line += f" {c:10.1f} {mbs / c:11.2f}"
    print(line)
