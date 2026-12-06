#!/usr/bin/env python3
"""Writes the frozen plain xbrz-freescale-multipass shaders & presets from tools/plain/.

As of v5.0, xBRZ-Crisp is decoupled from the 4-pass plain xbrz-freescale-multipass
shader so Crisp can evolve its inter-pass RGBA8 data contracts and C1 geometry freely
while preserving bit-exact 4-pass plain xBRZ parity.

usage: tools/make-multipass.py [outdir]   (default: build/multipass)
"""
import os
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PLAIN_DIR = os.path.join(ROOT, "tools", "plain")
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "build", "multipass")

if not os.path.isdir(PLAIN_DIR):
    sys.exit(f"Missing frozen plain multipass directory: {PLAIN_DIR}")

for root, _, files in os.walk(PLAIN_DIR):
    rel_dir = os.path.relpath(root, PLAIN_DIR)
    for fn in sorted(files):
        src = os.path.join(root, fn)
        dst = os.path.join(OUT, rel_dir, fn) if rel_dir != "." else os.path.join(OUT, fn)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst)
        print(dst)
