#!/usr/bin/env python3
"""The .DAT files: compressed by build/lzb (tools-c/lzb.c), read by unpack_in_place (the tests); a compressor in Python
of the same format (light settings: hash chains of 4 bytes, depth 16, first longest copy taken), when build/lzb is not
there.  (From the atari-port-kit, modules/byod.)

Usage: lzb.py in out   (like build/lzb)
"""
import os
import struct
import subprocess
import sys

import numpy as np

WINDOW = 65535
MINI = 4
HBITS = 16
DEPTH = 16
COPY_MAXI = 32768


def _hashes(src):
    """Hash of the 4 bytes at each position i (i + 4 <= n), as hache() of lzb.c."""
    n = len(src)
    if n < MINI:
        return []
    a = np.frombuffer(src, np.uint8).astype(np.uint64)
    v = a[:n - 3] | (a[1:n - 2] << 8) | (a[2:n - 1] << 16) | (a[3:] << 24)
    return (((v * 2654435761) & 0xFFFFFFFF) >> (32 - HBITS)).astype(np.int64).tolist()


def _length(out, v):
    while v >= 255:
        out.append(255)
        v -= 255
    out.append(v)


def compress(src):
    """bytes -> the .lzb stream (header included)."""
    src = bytes(src)
    n = len(src)
    hs = _hashes(src)
    head = [-1] * (1 << HBITS)
    prev = [-1] * (n + 1)
    out = bytearray()
    i = reads = diff = 0
    while i < n:
        best = dist = 0
        if i + MINI <= n:                          # search(): longest copy, the first one on ties
            j = head[hs[i]]
            k = 0
            while j >= 0 and k < DEPTH and i - j <= WINDOW:
                if i + best < n and src[j + best] == src[i + best]:
                    lim = n - i
                    if src[j:j + 4] == src[i:i + 4]:
                        step = 4
                        lng = 4
                        while lng < lim:            # common length: by blocks that double, then halve
                            s = min(step, lim - lng)
                            if src[j + lng:j + lng + s] == src[i + lng:i + lng + s]:
                                lng += s
                                step *= 2
                            elif s == 1:
                                break
                            else:
                                step = max(1, s // 2)
                    else:
                        lng = 0
                        while lng < 4 and src[j + lng] == src[i + lng]:
                            lng += 1
                    if lng > best:
                        best, dist = lng, i - j
                k += 1
                j = prev[j]
            if best > COPY_MAXI:
                best = COPY_MAXI
            if best < MINI:
                best = 0
        if i + MINI <= n:                          # insert(i)
            h = hs[i]
            prev[i] = head[h]
            head[h] = i
        if not best:
            i += 1
            continue
        L, M = i - reads, best - MINI
        out.append((min(L, 15) << 4) | min(M, 15))
        if L >= 15:
            _length(out, L - 15)
        out += src[reads:i]
        out.append(dist >> 8)
        out.append(dist & 255)
        if M >= 15:
            _length(out, M - 15)
        for p in range(i + 1, min(i + best, n - MINI + 1)):
            h = hs[p]
            prev[p] = head[h]
            head[h] = p
        i += best
        reads = i
        if i - len(out) > diff:
            diff = i - len(out)
    if reads < n:
        L = n - reads
        out.append(min(L, 15) << 4)
        if L >= 15:
            _length(out, L - 15)
        out += src[reads:n]
    diff += 16
    if diff < 0:
        diff = 0
    z = b"LZB1" + struct.pack(">II", n, diff) + bytes(out)
    if unpack_in_place(z) != src:
        raise RuntimeError("lzb: check failed")
    return z


def unpack_in_place(z):
    """The stream unpacked as packets.i does it: in place, the stream at the gap (-> bytes; error if the output
    would catch up with the read)."""
    assert z[:4] == b"LZB1"
    n, diff = struct.unpack(">II", z[4:12])
    stream = z[12:]
    b = bytearray(max(n, diff + len(stream)))
    b[diff:diff + len(stream)] = stream
    o, p = 0, diff
    while o < n:
        token = b[p]
        p += 1
        L, M = token >> 4, token & 15
        if L == 15:
            while True:
                c = b[p]
                p += 1
                L += c
                if c != 255:
                    break
        if L and o >= p:                           # (literals: output and read advance together)
            raise RuntimeError("lzb: in place impossible")
        b[o:o + L] = b[p:p + L]
        o += L
        p += L
        if o >= n:
            break
        d = (b[p] << 8) | b[p + 1]
        p += 2
        if M == 15:
            while True:
                c = b[p]
                p += 1
                M += c
                if c != 255:
                    break
        M += MINI
        if o + M > p:
            raise RuntimeError("lzb: in place impossible")
        if d >= M:
            b[o:o + M] = b[o - d:o - d + M]
        else:                                      # (overlapping copy: the pattern of d bytes repeated)
            pat = bytes(b[o - d:o])
            b[o:o + M] = (pat * (M // d + 1))[:M]
        o += M
    return bytes(b[:n])


def pack_file(raw, raw_path, dat_path, margin):
    """raw compressed into dat_path (build/lzb when there is one; raw_path: the data for it); checks that the
    decompression in place fits in len(raw) + margin bytes.  Returns the size of the file."""
    tool = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build", "lzb")
    if os.path.exists(tool):
        with open(raw_path, "wb") as f:
            f.write(raw)
        subprocess.run([tool, raw_path, dat_path], check=True, stdout=subprocess.DEVNULL)
        z = open(dat_path, "rb").read()
    else:
        z = compress(raw)
        with open(dat_path, "wb") as f:
            f.write(z)
    magic, n, gap = struct.unpack(">4sLL", z[:12])
    if magic != b"LZB1" or n != len(raw) or gap + len(z) - 12 > n + margin:
        raise RuntimeError(f"{dat_path}: {gap + len(z) - 12} bytes for {n}")
    return len(z)


if __name__ == "__main__":
    data = open(sys.argv[1], "rb").read()
    z = compress(data)
    open(sys.argv[2], "wb").write(z)
    print(f"{sys.argv[2]}: {len(data)} -> {len(z)} bytes")
