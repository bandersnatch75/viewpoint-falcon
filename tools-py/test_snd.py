#!/usr/bin/env python3
"""Check of the Viewpoint sound driver port (tools-py/vp_snd.py, src/snddrv.i) against MAME.

A MAME capture (Lua taps on the Z80, see docs/sound.md) lists, in order: every NMI byte read on
port $00 ("N"), every IRQ (port 6 then port 4 reads, "I6"/"I4"), every main-loop dispatch (write
of the queue read index $FE46, "D"), the reset marker ($FE96 write, "S"), every YM2610 write
("W port reg value"), every port 5 read ("R5"), and Z80 RAM dumps taken at dispatch starts ("M").

The capture is turned into the event list of the driver interface:
  ('R',)          reset (the $0000/$00D0 path)
  ('N', b)        NMI with byte b (the $0066 path)
  ('M',)          main: dispatch the queued bytes (the $013B loop body until the queue is empty)
  ('I', p4, p6)   timer IRQ with the values the Z80 read on ports 4 and 6 (the $0038/$1F1D path)
  ('C', ram)      RAM check: MAME's Z80 RAM $F800-$FFFF at that point
Queued NMI bytes are placed just before the dispatch that consumes them (an NMI only appends to
the queue, so this keeps the queue as MAME had it at each dispatch).

Usage:
  test_snd.py --lua cap.lua               write the MAME capture script, then (CAP_MODE = play,
      songs or fx; CAP_OUT = capture file; fresh cfg/nvram folders for a reproducible run):
      CAP_MODE=play CAP_OUT=cap_play.txt mame viewpoin -rompath emu/mame/roms -video none \
        -sound none -nothrottle -cfg_directory C -nvram_directory N -autoboot_script cap.lua
  test_snd.py CAPTURE...                  model (vp_snd) vs MAME: write streams and RAM checks
  test_snd.py --events OUT.EVT CAPTURE    also write the event file for SNDT.PRG
      (--nrep N: N timing passes; --pertime: each event timed alone)
  test_snd.py --falcon RESULT.OUT CAPTURE compare the output of SNDT.PRG with the model
"""
import argparse
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

QUEUED_EXCLUDED = (0x00, 0x01, 0x03, 0x10)   # NMI bytes handled in the NMI itself (not queued)
PC_DISPATCH = 0x014E      # PC reported by MAME (next instruction) at the $FE46 write of the main loop
PC_PARAM = 0x01EA         # same, $01D8 (parameter fetch of the system commands)
PC_RESET = 0x00D9         # $FE96 write at the start of the $00D0 reset path
RAM_IGNORE = [(0xFE20, 0xFE22), (0xFF00, 0x10000)]   # saved SP, stack


class Capture:
    def __init__(self, path):
        self.path = path
        self.shadow = [bytearray(256), bytearray(256)]   # YM registers written before the start
        self.events = []        # list of [event tuple, list of MAME writes (port, reg, val), list of R5 values]
        self.nested = 0         # IRQs seen inside a dispatch (between D and E)
        self.warnings = []
        self.parse()

    def parse(self):
        lines = open(self.path).read().split('\n')
        first_d = None
        for i, ln in enumerate(lines):
            if ln.startswith('D ') and int(ln.split()[2], 16) == PC_DISPATCH:
                first_d = i
                break
        start = None
        for i in range(first_d, -1, -1):
            t = lines[i].split()
            if t and t[0] == 'S' and int(t[2], 16) == PC_RESET:
                start = i
                break
        for ln in lines[:start]:
            if ln.startswith('W '):
                _, p, r, v = ln.split()
                self.shadow[int(p)][int(r, 16)] = int(v, 16)
        ev = self.events
        ev.append([('R',), [], [], 0])
        pend = []
        frame = 0
        in_disp = False
        irq_open = None
        cur = ev[-1]            # event receiving the writes
        moved = None            # dispatch event after an IRQ moved before it
        for ln in lines[start + 1:]:
            if not ln:
                continue
            t = ln.split()
            k = t[0]
            if k == 'W':
                w = (int(t[1]), int(t[2], 16), int(t[3], 16))
                cur[1].append(w)
                if moved is not None and w[0] == 0 and w[1] == 0x27:
                    cur = moved     # last write of the IRQ: the rest belongs to the dispatch
                    moved = None
            elif k == 'F':
                frame = int(t[1])
            elif k == 'N':
                b = int(t[1], 16)
                if b not in QUEUED_EXCLUDED:
                    pend.append(b)
                elif b in (0x00, 0x03):
                    if b == 0x03:
                        pend = []
                        in_disp = False
                        irq_open = None
                    ev.append([('N', b), [], [], frame])
                    cur = ev[-1]
                else:
                    self.warnings.append('frame %d: NMI byte %02X not modelled' % (frame, b))
            elif k == 'I6':
                irq_open = [('I', None, int(t[1], 16)), [], [], frame]
                if in_disp:
                    self.nested += 1
                if in_disp and ev[-1][0] == ('M',) and not ev[-1][1] and not ev[-1][2]:
                    # IRQ taken inside a dispatch before it did anything (before its 'di'):
                    # replay it before the dispatch
                    ev.insert(len(ev) - 1, irq_open)
                    moved = ev[-1]
                else:
                    ev.append(irq_open)
                    moved = None
                cur = irq_open
            elif k == 'I4':
                if irq_open is not None:
                    irq_open[0] = ('I', int(t[1], 16), irq_open[0][2])
                    irq_open = None
            elif k == 'D':
                pc = int(t[2], 16)
                if pc in (PC_DISPATCH, PC_PARAM):
                    if not pend:
                        self.warnings.append('frame %d: dispatch with an empty queue' % frame)
                        continue
                    ev.append([('N', pend.pop(0)), [], [], frame])
                    ev.append([('M',), [], [], frame])
                    cur = ev[-1]
                    moved = None
                    in_disp = True
            elif k == 'E':
                in_disp = False
            elif k == 'M':
                if ev[-1][0] == ('M',):
                    ev.insert(len(ev) - 1, [('C', bytes.fromhex(t[1])), [], [], frame])
            elif k == 'R5':
                cur[2].append(int(t[1], 16))
        self.frames = (ev[1][3] if len(ev) > 1 else 0, frame)
        ev[0][3] = self.frames[0]
        for e in ev:
            if e[0][0] == 'I' and e[0][1] is None:
                self.warnings.append('IRQ without a port 4 read')

    def mame_writes(self):
        return [w for e in self.events for w in e[1]]


CAPTURE_LUA = r'''-- Z80 event capture for the driver port: NMI bytes, IRQ port 4/6 reads, main-loop dispatches
-- (writes of $FE46 / reads of $FE95), reset marker ($FE96 write), YM writes, port 5 reads,
-- RAM dumps at dispatch starts. Env: CAP_OUT, CAP_FRAMES, CAP_MODE (play|songs|fx), CAP_DUMP (frames between dumps)
local cpu = manager.machine.devices[":maincpu"]
local mem = cpu.spaces["program"]
local z80 = manager.machine.devices[":audiocpu"]
local zio = z80.spaces["io"]
local zp = z80.spaces["program"]
local out = io.open(os.getenv("CAP_OUT") or "cap.txt", "w")
local maxf = tonumber(os.getenv("CAP_FRAMES") or "8500")
local mode = os.getenv("CAP_MODE") or "play"
local dumpstep = tonumber(os.getenv("CAP_DUMP") or "200")
local frame = 0
local guard = false
local nextdump = 0
local addr = {0, 0}
local function pc() return z80.state["PC"].value end
wt = zio:install_write_tap(0x0000, 0xffff, "ymw", function(offset, data, mask)
  local p = offset & 0xff
  if p == 4 then addr[1] = data
  elseif p == 6 then addr[2] = data
  elseif p == 5 then out:write(string.format("W 0 %02X %02X\n", addr[1], data))
  elseif p == 7 then out:write(string.format("W 1 %02X %02X\n", addr[2], data)) end
end)
rt = zio:install_read_tap(0x0000, 0xffff, "ymr", function(offset, data, mask)
  local p = offset & 0xff
  if p == 0 then out:write(string.format("N %02X %04X\n", data, pc()))
  elseif p == 4 then out:write(string.format("I4 %02X %04X\n", data, pc()))
  elseif p == 5 then out:write(string.format("R5 %02X %04X\n", data, pc()))
  elseif p == 6 then out:write(string.format("I6 %02X %04X\n", data, pc())) end
end)
dt = zp:install_write_tap(0xfe46, 0xfe46, "d", function(offset, data, mask)
  if guard then return end
  out:write(string.format("D %02X %04X\n", data, pc()))
  if frame >= nextdump and pc() < 0x0150 then
    guard = true
    local t = {}
    for a = 0xf800, 0xffff do t[#t + 1] = string.format("%02X", zp:read_u8(a)) end
    guard = false
    out:write("M " .. table.concat(t) .. "\n")
    nextdump = frame + dumpstep
  end
end)
et = zp:install_read_tap(0xfe95, 0xfe95, "e", function(offset, data, mask)
  if guard then return end
  out:write(string.format("E %04X\n", pc()))
end)
st = zp:install_write_tap(0xfe96, 0xfe96, "s", function(offset, data, mask)
  if guard then return end
  out:write(string.format("S %02X %04X\n", data, pc()))
end)
local ports = manager.machine.ioport.ports
local coin = ports[":AUDIO_COIN"].fields["Coin 1"]
local start = ports[":edge:joy:START"].fields["1 Player Start"]
local joy = ports[":edge:joy:JOY1"].fields
local fa, fb, up, down = joy["P1 A"], joy["P1 B"], joy["P1 Up"], joy["P1 Down"]
-- songs / fx modes: block the game's sound writes after frame 590 and send our own bytes
local mine = false
local seq = {}
if mode ~= "play" then
  mt = mem:install_write_tap(0x320000, 0x320001, "blk", function(offset, data, mask)
    if frame >= 590 and not mine then return 0 end
  end)
end
local function send(v) mine = true; mem:write_u8(0x320000, v); mine = false; out:write(string.format("C %02X\n", v)) end
if mode == "songs" then
  local songs = {0x21,0x22,0x23,0x24,0x25,0x26,0x27,0x28,0x29,0x2a,0x2b,0x2c,0x2d,0x2e,0x2f,0x30,0x31,0x32,0x33,0x34,0x35,0x36,0x37,0x38,0x5f}
  local f = 600
  for i, s in ipairs(songs) do seq[f] = 0x07; seq[f + 4] = s; f = f + tonumber(os.getenv("CAP_PER") or "900") end
  maxf = f
elseif mode == "fx" then
  -- effects over a playing song, then system commands
  local f = 600
  local function at(v) seq[f] = v; f = f + 6 end
  at(0x07); at(0x23); f = f + 60
  local fx = {0xc1,0xc2,0xc3,0xc4,0xc5,0xc6,0xc9,0xca,0xcb,0xcc,0xcd,0xce,0xcf,0xd0,0xd1,0xd2,0xd3,0xd4,0xd5,
              0xd9,0xda,0xdb,0xdc,0xdd,0xde,0xdf,0xe0,0xe5,0xe7,0xe8,0xe9,0xea,0xec,0xed,0xee,0xef,0xf0,0xf1,0xf2,0xf3,0xf4,0xf5}
  for _, v in ipairs(fx) do at(v); f = f + 30 end
  -- bursts: several effects close together (channel stealing by priority)
  for r = 1, 3 do for _, v in ipairs({0xc2,0xe0,0xd5,0xc2,0xd9,0xe0,0xc2,0xdb,0xdc,0xc2}) do seq[f] = v; f = f + 2 end f = f + 40 end
  at(0x7f); f = f + 120
  at(0x7f); f = f + 10; at(0xc2); f = f + 120
  -- fade out, music off / on, stop all, enable
  at(0x0a); at(0x11); f = f + 300
  at(0x07); at(0x24); f = f + 200
  at(0x05); f = f + 60; at(0xc2); f = f + 60; at(0x08); f = f + 30; at(0x25); f = f + 200
  at(0x04); f = f + 30; at(0xc2); at(0x7f); f = f + 60; at(0x07); at(0x26); f = f + 200
  at(0x0a); at(0x04); f = f + 300
  at(0x07); at(0x27); f = f + 120
  at(0x06); f = f + 60; at(0xc2); f = f + 30; at(0x09); f = f + 30; at(0xc2); f = f + 60
  at(0x0b); at(0x0c); at(0x0d); at(0x0e); at(0x40); f = f + 60; at(0x0f); f = f + 30
  at(0x11); at(0x12); at(0x13); at(0x17); at(0x17); f = f + 30
  at(0x18); at(0x20); at(0x18); at(0x05); f = f + 30
  at(0x19); at(0x20); at(0x14); at(0x20); f = f + 30
  at(0x02); f = f + 400
  at(0x07); at(0x28); f = f + 100; at(0x0a); at(0x30); f = f + 200
  at(0x38); at(0x05); at(0x08); f = f + 100
  at(0x04); at(0x07); at(0x31); f = f + 300
  at(0x04); at(0x07); at(0x36); f = f + 300
  at(0x22); f = f + 300; at(0x21); f = f + 300
  maxf = f + 100
end
sub = emu.add_machine_frame_notifier(function()
  frame = frame + 1
  out:write("F " .. frame .. "\n")
  if mode == "play" then
    if frame == 300 then coin:set_value(1) end
    if frame == 310 then coin:set_value(0) end
    if frame == 420 then start:set_value(1) end
    if frame == 430 then start:set_value(0) end
    if frame > 1300 then
      local t = frame % 600
      if t >= 400 and t < 500 then fa:set_value(1)
      elseif t == 500 then fa:set_value(0)
      else fa:set_value((frame % 8 < 3) and 1 or 0) end
      fb:set_value((t >= 250 and t < 256) and 1 or 0)
      local m = frame % 160
      up:set_value((m < 40) and 1 or 0)
      down:set_value((m >= 80 and m < 120) and 1 or 0)
    end
  elseif seq[frame] then send(seq[frame]) end
  if frame >= maxf then out:close(); manager.machine:exit() end
end)
'''


def ram_diff(model_ram, mame_ram):
    """List of differing Z80 addresses (outside RAM_IGNORE)."""
    out = []
    for i in range(0x800):
        a = 0xF800 + i
        if any(lo <= a < hi for lo, hi in RAM_IGNORE):
            continue
        if model_ram[i] != mame_ram[i]:
            out.append(a)
    return out


def ram_sum(ram):
    """Sum of the 2 KB as 512 big-endian longwords (as SNDT.PRG computes it)."""
    return sum(struct.unpack('>512I', ram)) & 0xFFFFFFFF


def run_model(cap, rom, check_ram=True, sums=None):
    """Replay the events in vp_snd.Driver; returns (writes, per-event write lists, errors).
    sums: a list that receives the RAM sum after each event sent to SNDT.PRG."""
    import vp_snd
    writes = []
    cur = []

    def wr(port, reg, val):
        cur.append((port, reg, val))

    drv = vp_snd.Driver(rom, wr, cap.shadow[0])
    per_event = []
    errors = []
    for n, (e, mw, r5, _) in enumerate(cap.events):
        cur = []
        k = e[0]
        if k == 'R':
            drv.reset()
        elif k == 'N':
            drv.nmi(e[1])
        elif k == 'M':
            drv.main()
        elif k == 'I':
            drv.irq(e[1], e[2])
        elif k == 'C' and check_ram:
            d = ram_diff(drv.ram, e[1])
            if d:
                errors.append('event %d: RAM differs at %s' % (n, ' '.join('%04X' % a for a in d[:16])))
        if sums is not None and k != 'C':
            sums.append(ram_sum(drv.ram))
        per_event.append(cur)
        writes.extend(cur)
    return writes, per_event, errors


def first_mismatch(cap, per_event):
    for n, (e, mw, _, _) in enumerate(cap.events):
        if per_event[n] != mw:
            return n
    return None


def show_event(cap, per_event, n, ctx=3):
    for i in range(max(0, n - ctx), min(len(cap.events), n + 2)):
        e, mw, _, _ = cap.events[i]
        tag = '>>' if i == n else '  '
        name = e[0] if e[0] != 'C' else 'C'
        print('%s event %d %s' % (tag, i, (e if e[0] != 'C' else ('C',))))
        if i == n or per_event[i] != mw:
            print('     mame :', ' '.join('%d:%02X=%02X' % w for w in mw))
            print('     model:', ' '.join('%d:%02X=%02X' % w for w in per_event[i]))


def write_events(cap, path, nrep=0, rom=None, pertime=False, dump=-1):
    """Event file for SNDT.PRG: 'VPSE', repetitions of the timing pass (word), flags (word:
    bit 0 = ROM image follows the shadow), shadow of part A (256 bytes), [ROM image], then the
    records: 1 = reset, 2 b = nmi, 3 = main, 4 p4 p6 = irq, 0 = end. (RAM checks not sent.)"""
    out = bytearray(b'VPSE')
    out += struct.pack('>HHi', nrep, (1 if rom is not None else 0) | (2 if pertime else 0), dump)
    out += cap.shadow[0]
    if rom is not None:
        out += rom[:0xA000]
    for e, _, _, _ in cap.events:
        k = e[0]
        if k == 'R':
            out.append(1)
        elif k == 'N':
            out += bytes((2, e[1]))
        elif k == 'M':
            out.append(3)
        elif k == 'I':
            out += bytes((4, e[1], e[2]))
    out.append(0)
    open(path, 'wb').write(out)
    return len(out)


def read_falcon(path):
    """Output of SNDT.PRG: 3 bytes per write (port, reg, value); $FF + sum of the RAM (long)
    after each event; $FE + timing (ticks.l, repetitions.w, worst.w, worst index.l, sum.l).
    Returns (writes, per-event write lists, per-event sums, timing dict)."""
    data = open(path, 'rb').read()
    writes, per, sums, cur = [], [], [], []
    i = 0
    while i < len(data):
        p = data[i]
        if p == 0xFC:
            read_falcon.dump = data[i + 1:i + 2049]
            i += 2049
        elif p == 0xFF:
            sums.append(struct.unpack('>I', data[i + 1:i + 5])[0])
            per.append(cur)
            cur = []
            i += 5
        elif p == 0xFE:
            t = struct.unpack('>IHHII', data[i + 1:i + 17])
            timing = dict(ticks=t[0], nrep=t[1])
            i += 17
            if i < len(data) and data[i] == 0xFD:
                full = struct.unpack('>I', data[i + 1:i + 5])[0]
                n = (len(data) - i - 5) // 6
                ev = [struct.unpack('>HI', data[i + 5 + 6 * k:i + 11 + 6 * k]) for k in range(n)]
                # cycles at 16 MHz: 80000 per 200 Hz tick
                timing['cycles'] = [(k - left / full) * 80000 for k, left in ev]
                timing['full'] = full
            return writes, per, sums, timing
        else:
            w = (p, data[i + 1], data[i + 2])
            writes.append(w)
            cur.append(w)
            i += 3
    return writes, per, sums, None


def compare_falcon(cap, path, writes, per_event, sums):
    fw, fper, fsums, timing = read_falcon(path)
    evs = [e for e in cap.events if e[0][0] != 'C']
    mper = [per_event[i] for i, e in enumerate(cap.events) if e[0][0] != 'C']
    ok = fw == writes and fsums == sums
    if ok:
        print('  Falcon: writes identical (%d), RAM sums equal after each of the %d events' % (len(fw), len(fsums)))
    else:
        n = next((i for i in range(min(len(fper), len(mper)))
                  if fper[i] != mper[i] or fsums[i] != sums[i]), min(len(fper), len(mper)))
        print('  Falcon: DIFFERS (writes Falcon %d / model %d, events %d / %d), first event %d %s' % (
            len(fw), len(writes), len(fsums), len(sums), n, evs[n][0] if n < len(evs) else ''))
        if n < len(evs):
            print('    previous:', [e[0] for e in evs[max(0, n - 4):n]])
            print('    model :', ' '.join('%d:%02X=%02X' % w for w in mper[n][:24]), ' sum %08X' % sums[n])
            if n < len(fper):
                print('    falcon:', ' '.join('%d:%02X=%02X' % w for w in fper[n][:24]), ' sum %08X' % fsums[n])
    if timing and timing['nrep']:
        secs = (cap.frames[1] - cap.frames[0]) / 59.1856
        cyc = timing['ticks'] / 200 / timing['nrep'] * 16e6
        print('  Falcon timing: %d passes in %d ticks of 200 Hz: %.0f cycles per pass = %.1f %% of a '
              '16 MHz 68030 over the %.1f s of the run, %.0f cycles per 50 Hz frame' % (
                  timing['nrep'], timing['ticks'], cyc, cyc / secs / 16e6 * 100, secs, cyc / secs / 50))
    if timing and 'cycles' in timing:
        c = timing['cycles']
        order = sorted(range(len(c)), key=lambda k: -c[k])
        tot = sum(c)
        secs = (cap.frames[1] - cap.frames[0]) / 59.1856
        print('  Falcon per event (%d loops per tick): total %.0f cycles (%.0f per 50 Hz frame); by type:' % (
            timing['full'], tot, tot / secs / 50))
        for k in 'RNMI':
            v = [c[i] for i in range(len(c)) if evs[i][0][0] == k]
            if v:
                v.sort()
                print('    %s: %6d events, average %6.0f, p99 %6.0f, max %6.0f cycles' % (
                    k, len(v), sum(v) / len(v), v[int(len(v) * 0.99)], v[-1]))
        print('    longest:', ', '.join('event %d %s %.0f' % (i, evs[i][0], c[i]) for i in order[:6]))
        # worst 50 Hz frame: events grouped by their capture frame
        fr = {}
        for i, e in enumerate(evs):
            f50 = int(e[3] / 59.1856 * 50)
            fr[f50] = fr.get(f50, 0) + c[i]
        w = sorted(fr.values())
        print('    per 50 Hz frame: average %.0f, p99 %.0f, max %.0f cycles (of 320000)' % (
            tot / secs / 50, w[int(len(w) * 0.99)], w[-1]))
    return ok


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('captures', nargs='*')
    ap.add_argument('--lua', help='write the MAME capture script (Lua) and stop')
    ap.add_argument('--rom', default=os.path.join(os.path.dirname(__file__), '..', 'emu', 'mame', 'roms',
                                                  'viewpoin', '051-m1.m1'))
    ap.add_argument('--events', help='write the event file for SNDT.PRG (first capture)')
    ap.add_argument('--falcon', help='compare the output of SNDT.PRG (first capture)')
    ap.add_argument('--nrep', type=int, default=0, help='timing repetitions in the event file')
    ap.add_argument('--pertime', action='store_true', help='event file: time each event alone')
    a = ap.parse_args()
    if a.lua:
        open(a.lua, 'w').write(CAPTURE_LUA)
        return 0
    rom = open(a.rom, 'rb').read()[:0xA000]
    ok = True
    for path in a.captures:
        cap = Capture(path)
        counts = {}
        for e, _, _, _ in cap.events:
            counts[e[0][0]] = counts.get(e[0][0], 0) + 1
        mw = cap.mame_writes()
        print('%s: %d events (%s), %d writes, %d IRQs inside a dispatch' % (
            os.path.basename(path), len(cap.events), ' '.join('%s=%d' % kv for kv in sorted(counts.items())),
            len(mw), cap.nested))
        for w in cap.warnings[:5]:
            print('  warning:', w)
        sums = []
        writes, per_event, errors = run_model(cap, rom, sums=sums)
        n = first_mismatch(cap, per_event)
        if writes == mw:
            print('  model: writes identical (%d)' % len(writes))
        else:
            ok = False
            print('  model: writes DIFFER (model %d, MAME %d), first event %s' % (len(writes), len(mw), n))
            if n is not None:
                show_event(cap, per_event, n)
        nchk = sum(1 for e in cap.events if e[0][0] == 'C')
        if errors:
            ok = False
            print('  RAM: %d of %d checks differ' % (len(errors), nchk))
            for x in errors[:5]:
                print('   ', x)
        else:
            print('  RAM: %d checks equal' % nchk)
        if a.events and path == a.captures[0]:
            print('  event file %s: %d bytes' % (a.events, write_events(cap, a.events, a.nrep,
                                                                     pertime=a.pertime)))
        if a.falcon and path == a.captures[0]:
            ok &= compare_falcon(cap, a.falcon, writes, per_event, sums)
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
