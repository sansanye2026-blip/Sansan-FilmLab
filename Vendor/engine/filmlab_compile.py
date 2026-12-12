#!/usr/bin/env python3
"""Incremental Apple Silicon static build, with reliable header invalidation."""
import hashlib
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

engine = Path(__file__).resolve().parent
build = Path(sys.argv[1]).resolve()
build.mkdir(parents=True, exist_ok=True)
sources = sorted([*engine.glob("src/core/*.cpp"), *engine.glob("src/gpu/metal*.cpp"),
                  *engine.glob("src/pipeline/*.cpp")])
flags = ["-std=c++20", "-O2", "-mmacosx-version-min=15.0", "-arch", "arm64"]
include = ["include", "src", "src/core", "third_party/metal-cpp"]
compiler = subprocess.check_output(["clang++", "--version"])
common = hashlib.sha256(compiler + repr((flags, include)).encode())
for folder in ("src", "include", "third_party/metal-cpp"):
    for path in sorted((engine / folder).rglob("*")):
        if path.suffix in (".h", ".hpp", ".inc", ".inl"):
            common.update(str(path.relative_to(engine)).encode())
            common.update(path.read_bytes())

def compile_source(path):
    name = path.parent.name + "_" + path.stem
    obj = build / (name + ".o")
    stamp = build / (name + ".sha256")
    fingerprint = common.copy()
    fingerprint.update(path.read_bytes())
    digest = fingerprint.hexdigest()
    if not obj.is_file() or not stamp.is_file() or stamp.read_text() != digest:
        tmp = obj.with_suffix(".tmp")
        subprocess.run(["clang++", *flags, *("-I" + str(engine / p) for p in include),
                        "-c", str(path), "-o", str(tmp)], check=True)
        tmp.replace(obj)
        stamp.write_text(digest)
    return str(obj)

with ThreadPoolExecutor(max_workers=min(6, os.cpu_count() or 2)) as workers:
    objects = list(workers.map(compile_source, sources))
# Never pick up stale objects from a different engine revision.
subprocess.run(["libtool", "-static", "-no_warning_for_no_symbols", "-o",
                str(build / "libfilm.a"), *objects], check=True)
