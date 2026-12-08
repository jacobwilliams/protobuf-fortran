"""Build protobuf's conformance_test_runner for the protoc version in this environment.

Clones protocolbuffers/protobuf at the tag matching `protoc --version` into
build/conformance/protobuf and builds the runner with the environment's CMake,
Ninja, C++ compiler, abseil and jsoncpp. The binary ends up in
build/conformance/bin/. Rebuilds only when missing.
"""
import os
import pathlib
import shutil
import subprocess

root = pathlib.Path(__file__).resolve().parent.parent
work = root / "build" / "conformance"
src = work / "protobuf"
bld = work / "cmake-build"
exe = "conformance_test_runner" + (".exe" if os.name == "nt" else "")
out = work / "bin" / exe

version = subprocess.run(["protoc", "--version"], capture_output=True, text=True, check=True).stdout.split()[-1]
tag = f"v{version}"
stamp = work / "bin" / "VERSION"

if out.exists() and stamp.exists() and stamp.read_text().strip() == tag:
    print(f"{out.relative_to(root)} is up to date ({tag})")
    raise SystemExit(0)

work.mkdir(parents=True, exist_ok=True)
if src.exists():
    current = subprocess.run(["git", "-C", str(src), "describe", "--tags"], capture_output=True, text=True).stdout.strip()
    if current != tag:
        shutil.rmtree(src)
        shutil.rmtree(bld, ignore_errors=True)
if not src.exists():
    subprocess.run(["git", "clone", "--depth", "1", "--branch", tag,
                    "https://github.com/protocolbuffers/protobuf.git", str(src)], check=True)

prefix = os.environ["CONDA_PREFIX"]
subprocess.run([
    "cmake", "-S", str(src), "-B", str(bld), "-G", "Ninja",
    "-DCMAKE_BUILD_TYPE=Release",
    f"-DCMAKE_PREFIX_PATH={prefix}",
    "-Dprotobuf_BUILD_CONFORMANCE=ON",
    "-Dprotobuf_BUILD_TESTS=OFF",
    "-Dprotobuf_BUILD_PROTOC_BINARIES=ON",
    "-Dprotobuf_LOCAL_DEPENDENCIES_ONLY=ON",
    "-DBUILD_SHARED_LIBS=ON",   # conda-forge's jsoncpp is shared-only
], check=True)
subprocess.run(["cmake", "--build", str(bld), "--target", "conformance_test_runner"], check=True)

out.parent.mkdir(parents=True, exist_ok=True)
shutil.copy2(bld / exe, out)
stamp.write_text(tag + "\n")
print(f"built {out.relative_to(root)} ({tag})")
