// C++ counterpart of bench_fortran.f90: parses the files the Fortran
// benchmark wrote and times the same operations with the C++ protobuf library.
// Usage: bench-cpp <dir>.  Output lines: <workload> <operation> <MB/s> <bytes>
#include <chrono>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <sstream>
#include <string>

#include "bench.pb.h"

namespace {

double now() {
  using clock = std::chrono::steady_clock;
  return std::chrono::duration<double>(clock::now().time_since_epoch()).count();
}

std::string read_file(const std::string& path) {
  std::ifstream f(path, std::ios::binary);
  if (!f) {
    std::fprintf(stderr, "cannot open %s\n", path.c_str());
    std::exit(1);
  }
  return std::string(std::istreambuf_iterator<char>(f), {});
}

void report(const char* name, const char* op, size_t nbytes, long reps, double secs) {
  std::printf("%s %s %.1f %zu\n", name, op, double(nbytes) * reps / secs / 1e6, nbytes);
}

template <typename Msg>
void run(const std::string& dir, const char* name) {
  const std::string bytes = read_file(dir + "/" + name + ".bin");
  Msg msg;
  if (!msg.ParseFromString(bytes)) {
    std::fprintf(stderr, "%s: parse failed\n", name);
    std::exit(1);
  }

  long reps = 0;
  double t0 = now(), secs;
  std::string out;
  do {
    out.clear();
    if (!msg.SerializeToString(&out)) std::exit(1);
    ++reps;
    secs = now() - t0;
  } while (secs < 1.0 || reps < 3);
  report(name, "serialize", bytes.size(), reps, secs);
  // Map order may differ between implementations, so compare sizes only.
  if (out.size() != bytes.size()) std::fprintf(stderr, "%s: C++ encoding size differs from Fortran's\n", name);

  reps = 0;
  size_t total = 0;
  t0 = now();
  do {
    total += msg.ByteSizeLong() % 7;
    ++reps;
    secs = now() - t0;
  } while (secs < 1.0 || reps < 3);
  if (total == size_t(-1)) std::printf("%zu\n", total);
  report(name, "byte_size", bytes.size(), reps, secs);

  reps = 0;
  t0 = now();
  do {
    if (!msg.ParseFromString(bytes)) std::exit(1);
    ++reps;
    secs = now() - t0;
  } while (secs < 1.0 || reps < 3);
  report(name, "parse", bytes.size(), reps, secs);

  reps = 0;
  t0 = now();
  do {
    Msg fresh;
    if (!fresh.ParseFromString(bytes)) std::exit(1);
    ++reps;
    secs = now() - t0;
  } while (secs < 1.0 || reps < 3);
  report(name, "parse_new", bytes.size(), reps, secs);
}

}  // namespace

int main(int argc, char** argv) {
  if (argc != 2) {
    std::fprintf(stderr, "usage: bench-cpp <dir>\n");
    return 2;
  }
  run<bench::Records>(argv[1], "records");
  run<bench::Points>(argv[1], "points");
  run<bench::Node>(argv[1], "tree");
  run<bench::Dict>(argv[1], "map");
  return 0;
}
