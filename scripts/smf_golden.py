#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""SMF 黄金模型：按与 RTL 相同的整数口径生成 T003 事件表。

用法：
    python smf_golden.py --mid <file.mid> --out <dir> [--no-bytes]

输出：
    <out>/t003_sample_bytes.hex   文件原始字节，一行一个
    <out>/t003_expected.hex       事件表，一行一个 32 bit（表尾含 type=2）
并在标准输出打印轨道、事件计数、时间范围等统计。

口径（必须与 RTL 一致，否则会出现 ±1 ms 的假差异）：
    Prod  = deltaTick * tempo + frac
    UsInc = Prod // division ，frac = Prod % division
    Num   = UsInc + msFrac ，dMs = Num // 1000 ，msFrac = Num % 1000
    tempo 事件先按旧 tempo 走完时间，再更新 tempo。
    事件顺序：绝对 tick 升序，同 tick 按轨号升序，同轨按文件顺序。
"""

import argparse
import os
import sys

NOTE_OFF = 0
NOTE_ON = 1
END = 2


class TrackReader:
    def __init__(self, data, index):
        self.data = data
        self.p = 0
        self.index = index
        self.status = 0
        self.tick = 0
        self.seq = 0

    def read_vlv(self):
        val = 0
        for _ in range(4):
            if self.p >= len(self.data):
                raise ValueError("track %d: VLV 越界" % self.index)
            b = self.data[self.p]
            self.p += 1
            val = (val << 7) | (b & 0x7F)
            if not (b & 0x80):
                return val
        raise ValueError("track %d: VLV 超过 4 字节" % self.index)

    def read_byte(self):
        if self.p >= len(self.data):
            raise ValueError("track %d: 事件越界" % self.index)
        b = self.data[self.p]
        self.p += 1
        return b

    def next_event(self):
        """返回 (deltaTick, kind, note, vel, tempo, raw_kind) 或 None（轨道结束）。"""
        if self.p >= len(self.data):
            return None
        delta = self.read_vlv()
        self.tick += delta
        b = self.read_byte()

        if b == 0xFF:
            self.status = 0
            mtype = self.read_byte()
            mlen = self.read_vlv()
            body = [self.read_byte() for _ in range(mlen)]
            if mtype == 0x2F:
                return (delta, "eot", 0, 0, 0, "eot")
            if mtype == 0x51 and mlen == 3:
                tempo = (body[0] << 16) | (body[1] << 8) | body[2]
                return (delta, "tempo", 0, 0, tempo, "tempo")
            return (delta, "other", 0, 0, 0, "meta_%02x" % mtype)

        if b in (0xF0, 0xF7):
            self.status = 0
            mlen = self.read_vlv()
            self.p += mlen
            return (delta, "other", 0, 0, 0, "sysex")

        if b >= 0x80:
            if b >= 0xF0:
                raise ValueError("track %d: 不支持的系统消息 %02x" % (self.index, b))
            self.status = b
            hi = b >> 4
            first = self.read_byte()
            if hi in (0xC, 0xD):
                note, vel = first, 0
            else:
                note = first
                vel = self.read_byte()
        else:
            if self.status == 0:
                raise ValueError("track %d: 无 running status 却出现数据字节" % self.index)
            hi = self.status >> 4
            note = b
            if hi in (0xC, 0xD):
                vel = 0
            else:
                vel = self.read_byte()

        if hi == 0x9:
            if vel == 0:
                return (delta, "note_off", note, vel, 0, "note_on0")
            return (delta, "note_on", note, vel, 0, "note_on")
        if hi == 0x8:
            return (delta, "note_off", note, vel, 0, "note_off")
        if hi == 0xB:
            return (delta, "other", note, vel, 0, "cc")
        if hi == 0xE:
            return (delta, "other", note, vel, 0, "bend")
        if hi == 0xA:
            return (delta, "other", note, vel, 0, "aftertouch")
        if hi == 0xC:
            return (delta, "other", note, vel, 0, "program")
        return (delta, "other", note, vel, 0, "other")


def parse_smf(path):
    data = open(path, "rb").read()
    if data[0:4] != b"MThd":
        raise ValueError("MThd 不对")
    hlen = int.from_bytes(data[4:8], "big")
    if hlen != 6:
        raise ValueError("MThd 长度不是 6")
    fmt = int.from_bytes(data[8:10], "big")
    ntrks = int.from_bytes(data[10:12], "big")
    division = int.from_bytes(data[12:14], "big")
    if fmt not in (0, 1):
        raise ValueError("format %d 不支持" % fmt)
    if division == 0 or (division & 0x8000):
        raise ValueError("division 不支持")
    if ntrks == 0 or ntrks > 32:
        raise ValueError("ntrks 越界")

    pos = 14
    tracks = []
    for i in range(ntrks):
        if data[pos:pos + 4] != b"MTrk":
            raise ValueError("第 %d 个 chunk 不是 MTrk" % i)
        ln = int.from_bytes(data[pos + 4:pos + 8], "big")
        body = data[pos + 8:pos + 8 + ln]
        if len(body) != ln:
            raise ValueError("第 %d 个 MTrk 长度越界" % i)
        tracks.append(TrackReader(body, i))
        pos += 8 + ln
    return data, fmt, ntrks, division, tracks, pos


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mid", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--no-bytes", action="store_true")
    args = ap.parse_args()

    data, fmt, ntrks, division, tracks, used = parse_smf(args.mid)
    print("file      : %s" % args.mid)
    print("size      : %d bytes (parsed %d)" % (len(data), used))
    print("format    : %d, tracks: %d, division: %d" % (fmt, ntrks, division))

    merged = []
    counts = {}
    for tr in tracks:
        while True:
            ev = tr.next_event()
            if ev is None:
                break
            delta, kind, note, vel, tempo, raw = ev
            counts[raw] = counts.get(raw, 0) + 1
            merged.append((tr.tick, tr.index, tr.seq, delta, kind, note, vel, tempo))
            tr.seq += 1
            if kind == "eot":
                break

    merged.sort(key=lambda e: (e[0], e[1], e[2]))

    tempo = 500000
    frac = 0
    ms_frac = 0
    ms = 0
    last_tick = 0
    last_ms = 0
    table = []
    max_gap = 0
    max_ticks = 0
    min_note, max_note = 127, 0
    min_vel, max_vel = 127, 0

    for tick, tidx, seq, delta, kind, note, vel, tempo_new in merged:
        d = tick - last_tick
        last_tick = tick
        prod = d * tempo + frac
        us = prod // division
        frac = prod % division
        num = us + ms_frac
        dms = num // 1000
        ms_frac = num % 1000
        ms += dms

        if kind == "tempo":
            tempo = tempo_new
        elif kind in ("note_on", "note_off"):
            gap = ms - last_ms
            if gap > 65535:
                raise ValueError("delta ms %d 超过 65535" % gap)
            delta_ms = gap
            last_ms = ms
            table.append((delta_ms, note, vel, NOTE_ON if kind == "note_on" else NOTE_OFF))
            max_gap = max(max_gap, delta_ms)
            min_note = min(min_note, note)
            max_note = max(max_note, note)
            min_vel = min(min_vel, vel)
            max_vel = max(max_vel, vel)
        if tick > max_ticks:
            max_ticks = tick

    table.append((0, 0, 0, END))

    print("tempo     : first %d us, final %d us" % (500000, tempo))
    print("events    : %d decoded, %d table entries (incl. end)" % (len(merged), len(table)))
    print("notes     : on %d, off %d" % (counts.get("note_on", 0) + counts.get("note_on0", 0),
                                        counts.get("note_off", 0) + counts.get("note_on0", 0)))
    print("other     : cc %d, bend %d, aftertouch %d, program %d, meta %d, sysex %d, eot %d, tempo %d" % (
        counts.get("cc", 0), counts.get("bend", 0), counts.get("aftertouch", 0),
        counts.get("program", 0),
        sum(v for k, v in counts.items() if k.startswith("meta_")),
        counts.get("sysex", 0), counts.get("eot", 0), counts.get("tempo", 0)))
    print("table     : max delta %d ms, notes %d..%d, vel %d..%d" % (
        max_gap, min_note, max_note, min_vel, max_vel))
    print("duration  : last tick %d, %.2f s" % (max_ticks, ms / 1000.0))

    os.makedirs(args.out, exist_ok=True)
    if not args.no_bytes:
        with open(os.path.join(args.out, "t003_sample_bytes.hex"), "w", encoding="ascii") as f:
            for b in data:
                f.write("%02x\n" % b)
    with open(os.path.join(args.out, "t003_expected.hex"), "w", encoding="ascii") as f:
        for (dms, note, vel, typ) in table:
            f.write("%08x\n" % ((dms << 16) | (note << 9) | (vel << 2) | typ))
    print("written   : %s" % os.path.join(args.out, "t003_expected.hex"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
