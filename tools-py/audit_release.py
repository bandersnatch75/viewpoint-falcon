#!/usr/bin/env python3
"""Audit before publishing ("bring your own data", FRAMEWORK.md section 17): every window of W bytes of the
original's files is searched in the git history (all the branches, or HEAD only) and in the files or folders given
(a program, the release archive's contents, the converter's kit). Trivial windows (fewer than 8 different byte
values: zeros, a repeated byte, small tables) are not reported. Exit code 1 if anything of the original is found.

The original: the files of orig/ (default) and of every --orig folder (e.g. assets/extracted: the files unpacked
from the disks, which the copy holds only packed). W: 32 catches texts and pictures; 12 also catches the small
tables copied by hand (Beast: tables of the original moved out of the program found this way).

Usage: audit_release.py [--head] [--no-git] [--window W] [--orig FOLDER]... [FILE or FOLDER...]
(From wingcommander-falcon's tools-py/audit_release.py, generalised: no container of the game.)
"""
import argparse
import subprocess
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
K = np.array([0x9E3779B97F4A7C15, 0xC2B2AE3D27D4EB4F, 0x165667B19E3779F9, 0x27D4EB2F165667C5], np.uint64)


def hashes(d, w):
    """Hash of every window of w bytes of d (uint64 array, one per offset): 4 long words read at 0, w/4, w/2,
    3w/4 (each one 8 bytes, little-endian), mixed; the windows found are compared byte by byte."""
    a = np.frombuffer(d, np.uint8)
    n = len(a) - w + 1
    if n <= 0 or len(a) < 8:
        return np.zeros(0, np.uint64)
    q = np.zeros(len(a) - 7, np.uint64)
    for k in range(8):
        q |= a[k:len(a) - 7 + k].astype(np.uint64) << np.uint64(8 * k)
    offs = sorted({0, (w - 8) // 3, 2 * (w - 8) // 3, w - 8})
    h = np.zeros(n, np.uint64)
    with np.errstate(over="ignore"):
        for o, k in zip(offs, K):
            h ^= q[o:o + n] * k
    return h


def files_of(paths):
    for p in paths:
        p = Path(p)
        if p.is_dir():
            yield from (f for f in sorted(p.rglob("*")) if f.is_file())
        elif p.is_file():
            yield p


def git_blobs(head):
    """(name, bytes): the blobs of the git history (or of HEAD)."""
    objs = subprocess.run(["git", "-C", str(ROOT), "rev-list", "--objects"] + (["--no-walk", "HEAD"] if head else
                          ["--all"]), capture_output=True, text=True, check=True).stdout.split("\n")
    seen = {}
    for line in objs:
        if line.strip():
            sha, _, path = line.partition(" ")
            seen.setdefault(sha, path)
    p = subprocess.Popen(["git", "-C", str(ROOT), "cat-file", "--batch"], stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE)
    for sha, path in seen.items():
        p.stdin.write((sha + "\n").encode())
        p.stdin.flush()
        hd = p.stdout.readline().split()
        data = p.stdout.read(int(hd[2]))
        p.stdout.read(1)
        if hd[1] == b"blob":
            yield f"git {sha[:10]} {path}", data
    p.stdin.close()
    p.wait()


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--head", action="store_true", help="the objects of HEAD only, not the whole history")
    ap.add_argument("--no-git", action="store_true", help="only the files given")
    ap.add_argument("--window", type=int, default=32)
    ap.add_argument("--orig", action="append", default=[])
    ap.add_argument("targets", nargs="*")
    a = ap.parse_args()
    w = a.window
    origs = [ROOT / "orig"] + [Path(o) for o in a.orig]
    names, data, hs, src = [], [], [], []
    for f in files_of(origs):
        d = f.read_bytes()
        h = hashes(d, w)
        if len(h):
            names.append(str(f))
            data.append(d)
            hs.append(h)
            src.append(np.full(len(h), len(names) - 1, np.int32))
    if not hs:
        sys.exit(f"audit: no file of the original in {', '.join(str(o) for o in origs)}")
    h_all = np.concatenate(hs)
    s_all = np.concatenate(src)
    o_all = np.concatenate([np.arange(len(h), dtype=np.int64) for h in hs])
    order = np.argsort(h_all, kind="stable")
    h_all, s_all, o_all = h_all[order], s_all[order], o_all[order]
    print(f"{len(h_all)} windows of {w} bytes from {len(names)} files of the original", flush=True)
    targets = [] if a.no_git else git_blobs(a.head)
    found = 0
    for tname, t in list(targets) + [(str(f), f.read_bytes()) for f in files_of(a.targets)]:
        th = hashes(t, w)
        if not len(th):
            continue
        lo = np.searchsorted(h_all, th, "left")
        hi = np.searchsorted(h_all, th, "right")
        last = -w
        for off in np.nonzero(hi > lo)[0]:
            if off < last + w:
                continue
            win = t[off:off + w]
            if len(set(win)) < 8:
                continue
            for k in range(lo[off], hi[off]):           # (equal hashes: the bytes decide)
                so, oo = s_all[k], o_all[k]
                if data[so][oo:oo + w] == win:
                    print(f"FOUND {tname} +{off:#x}: {names[so]} +{oo:#x}")
                    found += 1
                    last = off
                    break
    print(f"audit: {found} window(s) of the original found")
    sys.exit(1 if found else 0)


if __name__ == "__main__":
    main()
