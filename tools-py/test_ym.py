#!/usr/bin/env python3
"""The YM2610 on the DSP (YMT.PRG under Hatari) against its model (ym_light.py Dsp), to the bit.

The register writes of a capture of the original (MAME: lines "frame port reg value time_s", the
time in seconds) go through ym_light.Host into frames of the render mode ($F1: the samples come
back to the 68030), written to emu/hd/YMT.IN; YMT.PRG plays them on the DSP into YMT.OUT; the
samples are compared with those of ym_light.Dsp.

Usage: test_ym.py LOG SECONDS [--vbls N] [--from S]   (--from: compare from S seconds only)
       test_ym.py LOG SECONDS --host                  (the 68030's side, YMH.PRG, against Host)
       test_ym.py LOG SECONDS --replay                (SNDP.IN: the real-time path, src/sndp.s)
       test_ym.py LOG SECONDS --model-only out.wav    (the model's sound, no Hatari)
The V ROMs are read from emu/mame/roms/viewpoin (BYOR: never in the repository).
"""
import argparse
import os
import struct
import subprocess
import wave

import numpy as np

import ym_light as L

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
ROMS = os.path.join(ROOT, "emu", "mame", "roms", "viewpoin")


def vrom():
    return b"".join(open(os.path.join(ROMS, n), "rb").read() for n in ("051-v2.v1", "051-v4.v2"))


def read_log(path):
    ev = []
    for line in open(path):
        if line.startswith("#") or not line.strip():
            continue
        f = line.split()
        ev.append((float(f[4]) * L.FS / L.BLOCK, int(f[1]), int(f[2], 16), int(f[3], 16)))
    return ev


def frames(ev, seconds, render=True, events=None, nbs=None):
    """The capture -> list of frames (lists of words), one per 1/50 s (events: list filled with
    each frame's (blocks, [(block, port, reg, value)]); nbs: the blocks of each frame, e.g. those
    of a real-time run, SNDLOG.OUT)."""
    h = L.Host(vrom())
    out = []
    i = 0
    for fr in range(len(nbs) if nbs is not None else int(seconds * 50)):
        nb = nbs[fr] if nbs is not None else (fr + 1) * 24585 // 800 - fr * 24585 // 800
        evf = []
        while i < len(ev) and ev[i][0] < h.frame_base + nb:
            h.stamp = max(0, int(ev[i][0]) - h.frame_base)
            evf.append((h.stamp,) + ev[i][1:])
            h.write(*ev[i][1:])
            i += 1
        if events is not None:
            events.append((nb, evf))
        out.append(h.frame(nb, render))
    return out


def run_prg(prg, out_name, vbls, deps):
    out = os.path.join(ROOT, "emu", "hd", out_name)
    if os.path.exists(out):
        os.remove(out)
    subprocess.run(["make", "-C", ROOT, "-s"] + deps, check=True)
    cmd = ('source scripts/hatari-common.sh; SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy '
           f'"$HATARI" "${{HATARI_OPTS[@]}}" --sound off --fast-forward on --run-vbls {vbls} '
           f'--auto "C:\\{prg}" >/dev/null 2>&1')
    subprocess.run(["bash", "-c", cmd, os.path.join(ROOT, "scripts", "hatari-common.sh")], cwd=ROOT)
    if not os.path.exists(out):
        raise SystemExit(f"no {out_name} (more VBLs?)")
    return open(out, "rb").read()


def host_test(log, seconds, vbls, nbs=None):
    """The 68030's side (YMH.PRG, src/ymhost.i) against Host: the same words, frame by frame."""
    ev = []
    fr = frames(read_log(log), seconds, render=False, events=ev, nbs=nbs)
    with open(os.path.join(ROOT, "emu", "hd", "YMH.IN"), "wb") as f:
        for nb, evf in ev:
            f.write(struct.pack(">HHH", nb, 0, max(0, len(evf) - 1) if False else len(evf)))
            for st, p, r, v in evf:
                f.write(struct.pack(">HBBBB", st, p, r, v, 0))
        f.write(struct.pack(">H", 0xffff))
    d = run_prg("YMH.PRG", "YMH.OUT", vbls, ["build/tests/YMH.PRG", "emu/hd/DATA/SNDV.DAT"])
    ticks = struct.unpack(">I", d[:4])[0]
    got = struct.unpack(f">{(len(d) - 4) // 4}I", d[4:])
    want = [w & 0xffffff for f in fr for w in f]
    print(f"68030: {len(got)} words in {ticks / 200:.2f} s of the emulated Falcon (model: {len(want)})")
    if list(got) == want:
        print(f"identical: {len(fr)} frames")
        return
    pos = 0
    for k, f in enumerate(fr):
        g = list(got[pos:pos + len(f)])
        if g != [w & 0xffffff for w in f]:
            print(f"frame {k} differs ({len(f)} words): first words")
            for j in range(min(len(f), len(g))):
                if g[j] != f[j] & 0xffffff:
                    print(f"  word {j}: 68030 ${g[j]:06x} model ${f[j] & 0xffffff:06x}")
                    print("  68030", " ".join(f"{x:06x}" for x in g[max(0, j - 4):j + 6]))
                    print("  model", " ".join(f"{x & 0xffffff:06x}" for x in f[max(0, j - 4):j + 6]))
                    break
            else:
                print(f"  lengths: 68030 {len(g)} model {len(f)}")
            break
        pos += len(f)
    raise SystemExit(1)


def write_wav(path, s):
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(round(L.FS))
        w.writeframes(s.astype("<i2").tobytes())


def hatari(vbls):
    out = os.path.join(ROOT, "emu", "hd", "YMT.OUT")
    if os.path.exists(out):
        os.remove(out)
    subprocess.run(["make", "-C", ROOT, "-s", "build/tests/YMT.PRG"], check=True)
    cmd = ('source scripts/hatari-common.sh; SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy '
           f'"$HATARI" "${{HATARI_OPTS[@]}}" --sound off --fast-forward on --run-vbls {vbls} '
           '--auto "C:\\YMT.PRG" >/dev/null 2>&1')
    subprocess.run(["bash", "-c", cmd, os.path.join(ROOT, "scripts", "hatari-common.sh")], cwd=ROOT)
    if not os.path.exists(out):
        raise SystemExit("no YMT.OUT (more VBLs?)")
    d = open(out, "rb").read()
    ticks = struct.unpack(">I", d[:4])[0]
    return ticks, np.frombuffer(d[4:], ">i2").reshape(-1, 2)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("log")
    ap.add_argument("seconds", type=float)
    ap.add_argument("--vbls", type=int, default=6000)
    ap.add_argument("--from", dest="start", type=float, default=0)
    ap.add_argument("--model-only")
    ap.add_argument("--dump", type=int, help="after frame N: the internal X, Y memories compared")
    ap.add_argument("--host", action="store_true", help="the 68030's side (YMH.PRG) against Host")
    ap.add_argument("--replay", action="store_true", help="SNDP.IN for SNDP.PRG (src/sndp.s)")
    ap.add_argument("--nbs", help="the blocks of each frame from a SNDLOG.OUT (lead.w, blocks.w)")
    a = ap.parse_args()
    nbs = None
    if a.nbs:
        d = open(a.nbs, "rb").read()
        nbs = list(struct.unpack(f">{len(d) // 2}h", d))[1::2]
    if a.replay:
        with open(os.path.join(ROOT, "emu", "hd", "SNDP.IN"), "wb") as f:
            for t, p, r, v in read_log(a.log):
                if t * L.BLOCK <= a.seconds * L.FS:
                    f.write(struct.pack(">IBBBB", round(t * L.BLOCK * 256), p, r, v, 0))
        print("emu/hd/SNDP.IN written")
        return
    if a.host:
        host_test(a.log, a.seconds, a.vbls, nbs)
        return
    fr = frames(read_log(a.log), a.seconds, render=not a.model_only, nbs=nbs)
    if a.dump is not None:
        fr = fr[:a.dump + 1] + [[0xf20000, 0]]
    d = L.Dsp()
    s = []
    for w in fr:
        s += d.run(w)
    ref = np.array(s, np.int16)
    if a.model_only:
        write_wav(a.model_only, ref)
        print(f"{len(ref)} samples -> {a.model_only}")
        return
    with open(os.path.join(ROOT, "emu", "hd", "YMT.IN"), "wb") as f:
        for w in fr:
            for v in w:
                f.write((v & 0xffffff).to_bytes(3, "big"))
    ticks, got = hatari(a.vbls)
    if a.dump is not None:
        raw = got.astype(">i2").tobytes()[-512 * 4:]
        mem = struct.unpack(">512I", raw)
        got = got[:-1024]
        for sp, m, base in (("x", d.x, 0), ("y", d.y, 256)):
            for i in range(256):
                if mem[base + i] != m[i] & 0xffffff:
                    print(f"{sp}:${i:02x} DSP ${mem[base + i]:06x} model ${m[i] & 0xffffff:06x}")
    print(f"DSP: {len(got)} samples in {ticks / 200:.1f} s of the emulated Falcon "
          f"(model: {len(ref)})")
    n = min(len(got), len(ref))
    k = int(a.start * L.FS)
    diff = np.nonzero(np.any(got[k:n] != ref[k:n], axis=1))[0]
    if len(diff) == 0 and len(got) == len(ref):
        print(f"identical: {n - k} samples")
        return
    print(f"{len(diff)} samples differ out of {n - k}")
    if len(diff):
        i = diff[0] + k
        print(f"first at sample {i} ({i / L.FS:.3f} s, block {i // 16}): DSP {got[i]} model {ref[i]}")
        print("DSP  ", got[i:i + 8].tolist())
        print("model", ref[i:i + 8].tolist())
    raise SystemExit(1)


if __name__ == "__main__":
    main()
