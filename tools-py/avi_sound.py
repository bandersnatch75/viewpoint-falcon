#!/usr/bin/env python3
"""Extracts the sound track (PCM) of an AVI video recorded by Hatari and writes it as WAV; prints
the duration and the level (peak, RMS) to check that there is sound.

Usage: avi_sound.py in.avi out.wav
"""
import struct
import sys
import wave

import numpy as np


def valid(cid):
    return len(cid) == 4 and all(48 <= c < 123 or c == 32 for c in cid)


def read(avi):
    d = open(avi, "rb").read()
    fmt, sound = None, bytearray()

    def walk(start, end):
        nonlocal fmt
        i = start
        while i + 8 <= end:
            cid, size = d[i:i + 4], struct.unpack("<I", d[i + 4:i + 8])[0]
            if cid in (b"RIFF", b"LIST"):
                if size == 0 or i + 8 + size > end:  # AVI not finalised (Hatari stopped abruptly)
                    size = end - i - 8
                walk(i + 12, i + 8 + size)
            elif cid == b"strf" and size in (16, 18, 20):
                tag, chans, rate = struct.unpack("<HHI", d[i + 8:i + 16])
                bits = struct.unpack("<H", d[i + 22:i + 24])[0]
                if tag == 1:  # PCM
                    fmt = (chans, rate, bits)
            elif cid[2:] == b"wb" and i + 8 + size <= end:
                sound.extend(d[i + 8:i + 8 + size])
            i += 8 + size
            if size & 1 and not valid(d[i:i + 4]):  # (Hatari does not pad odd chunks)
                i += 1

    walk(0, len(d))
    return fmt, bytes(sound)


def main():
    fmt, sound = read(sys.argv[1])
    if not fmt:
        sys.exit("no PCM sound track")
    chans, rate, bits = fmt
    with wave.open(sys.argv[2], "wb") as w:
        w.setnchannels(chans)
        w.setsampwidth(bits // 8)
        w.setframerate(rate)
        w.writeframes(sound)
    e = np.frombuffer(sound, "<i2").astype(float) / 32768
    print(f"{sys.argv[2]}: {len(e) / chans / rate:.2f} s, {rate} Hz, {chans} channels, "
          f"peak {np.abs(e).max():.3f}, RMS {np.sqrt((e ** 2).mean()):.3f}")


if __name__ == "__main__":
    main()
