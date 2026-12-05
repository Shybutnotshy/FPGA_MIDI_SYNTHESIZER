#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""板载 USB-UART 的字节管道（T002 的 PC 端脚本）。

用法：
    python scripts/uart_pipe.py list
    python scripts/uart_pipe.py echo -p COM4 -b 115200 -n 1024
    python scripts/uart_pipe.py echo -p COM4 -b 115200 -f Report/MIDI/sample.mid
    python scripts/uart_pipe.py send -p COM4 -b 115200 -f Report/MIDI/sample.mid
    python scripts/uart_pipe.py recv -p COM4 -b 115200 -o out.mid -n 41585
    python scripts/uart_pipe.py mon  -p COM4 -b 31250 --seconds 10

口径（与 TASKS.md 的 T002 一致）：
- 8N1，只依赖 pyserial；波特率由 -b 指定，31250 与 115200 都按任意波特率打开。
- echo：先发后收，逐字节比对，统计误码数、丢字节位置与吞吐；-f 时用文件内容代替伪随机。
- send / recv：裸字节搬运，--chunk / --interval 只是手工限速，不做握手（流控归 T003）。
- mon：把收到的字节按 MIDI 状态字拆帧打印，跑够 --seconds 秒或按 Ctrl+C 退出。
- -p 也可以给 pyserial 的设备 URL（如 loop://），用来在没有板子时验证脚本本身。

注意：31250 不是 Windows 的标准档位，必须装 FTDI 的 VCP 驱动（不是 D2XX）；
打不开端口先查驱动，别先怀疑 RTL。COM3 是 JTAG 通道，不是串口，别选错。
"""

import argparse
import os
import random
import sys
import time

import serial
from serial.tools import list_ports


def open_port(port, baud, timeout):
    """打开端口；带 :// 的按 pyserial 设备 URL 处理。"""
    if "://" in port:
        ser = serial.serial_for_url(port, baudrate=baud, timeout=timeout)
    else:
        ser = serial.Serial(port=port, baudrate=baud, timeout=timeout)
    ser.bytesize = 8
    ser.parity = serial.PARITY_NONE
    ser.stopbits = 1
    return ser


def gen_bytes(n, seed):
    """伪随机字节流，前四个固定为 00 / FF / 55 / AA，覆盖边界图样。"""
    rnd = random.Random(seed)
    head = [0x00, 0xFF, 0x55, 0xAA]
    body = [rnd.randrange(0, 256) for _ in range(max(0, n - len(head)))]
    return bytes((head + body)[:n])


def read_exact(ser, n, deadline):
    """读到 n 个字节或超时；返回已读到的字节。"""
    buf = bytearray()
    while len(buf) < n:
        if time.time() > deadline:
            break
        chunk = ser.read(n - len(buf))
        if chunk:
            buf.extend(chunk)
    return bytes(buf)


def write_chunked(ser, data, chunk, interval, on_chunk=None):
    """按 chunk 分块写出，块间按 interval 秒限速。"""
    for i in range(0, len(data), chunk):
        ser.write(data[i:i + chunk])
        ser.flush()
        if on_chunk is not None:
            on_chunk(i, min(i + chunk, len(data)))
        if interval > 0 and i + chunk < len(data):
            time.sleep(interval)


def cmd_list(args):
    ports = list(list_ports.comports())
    if not ports:
        print("没有枚举到串口：先确认板子插好、FTDI VCP 驱动装好")
        return 1
    print("%-8s %-12s %s" % ("PORT", "VID:PID", "DESCRIPTION"))
    for p in ports:
        vidpid = "%04X:%04X" % (p.vid, p.pid) if p.vid and p.pid else "-"
        print("%-8s %-12s %s" % (p.device, vidpid, p.description))
    print("")
    print("提示：FT2232HQ 会枚举出两个口，通道 B 是 USB-UART（本脚本用这个），")
    print("      通道 A 是 JTAG，打开后读到的是 JTAG 流，不能用。")
    return 0


def cmd_echo(args):
    if args.file:
        with open(args.file, "rb") as fh:
            data = fh.read()
        # -n 缺省为 0：用文件时默认整份发；显式给 -n 才截断。
        if args.n:
            data = data[:args.n]
        print("发送文件 %s，%d 字节，波特率 %d" % (args.file, len(data), args.baud))
    else:
        count = args.n or 1024
        data = gen_bytes(count, args.seed)
        print("发送伪随机 %d 字节，种子 %d，波特率 %d" % (len(data), args.seed, args.baud))

    ser = open_port(args.port, args.baud, timeout=0.05)
    time.sleep(args.settle)
    ser.reset_input_buffer()
    ser.reset_output_buffer()

    bit_time = 10.0 / args.baud
    deadline_slack = max(1.0, args.budget * bit_time)
    errors = 0
    first_err = -1
    got_total = 0
    t0 = time.time()

    for start in range(0, len(data), args.chunk):
        block = data[start:start + args.chunk]
        ser.write(block)
        ser.flush()
        if args.interval > 0 and start + args.chunk < len(data):
            time.sleep(args.interval)
        deadline = time.time() + len(block) * bit_time * 4 + deadline_slack
        rx = read_exact(ser, len(block), deadline)
        got_total += len(rx)
        for k in range(min(len(block), len(rx))):
            if block[k] != rx[k]:
                errors += 1
                if first_err < 0:
                    first_err = start + k
        if len(rx) < len(block):
            errors += len(block) - len(rx)
            if first_err < 0:
                first_err = start + len(rx)
    ser.close()

    elapsed = time.time() - t0
    rate = got_total / elapsed if elapsed > 0 else 0.0
    print("发回 %d 字节，收到 %d 字节，误码 %d 个" % (len(data), got_total, errors))
    if errors:
        print("第一个出错位置：第 %d 字节" % first_err)
    print("耗时 %.3f s，吞吐 %.0f B/s（%.2f kbit/s）" % (elapsed, rate, rate * 10 / 1000.0))
    if errors == 0:
        print("ECHO OK")
        return 0
    print("ECHO FAILED")
    return 2


def cmd_send(args):
    with open(args.file, "rb") as fh:
        data = fh.read()
    if args.n:
        data = data[:args.n]
    ser = open_port(args.port, args.baud, timeout=0.05)
    time.sleep(args.settle)
    t0 = time.time()
    write_chunked(ser, data, args.chunk, args.interval)
    ser.flush()
    elapsed = time.time() - t0
    ser.close()
    rate = len(data) / elapsed if elapsed > 0 else 0.0
    print("发送 %d 字节，耗时 %.3f s，吞吐 %.0f B/s" % (len(data), elapsed, rate))
    return 0


def cmd_recv(args):
    ser = open_port(args.port, args.baud, timeout=0.02)
    time.sleep(args.settle)
    ser.reset_input_buffer()
    buf = bytearray()
    t0 = time.time()
    last_rx = t0
    while True:
        now = time.time()
        if now - t0 > args.timeout:
            print("到达 --timeout %.1f s，停止接收" % args.timeout)
            break
        if args.n and len(buf) >= args.n:
            break
        if not args.n and now - last_rx > args.idle:
            print("空闲 %.1f s，停止接收" % args.idle)
            break
        chunk = ser.read(4096)
        if chunk:
            buf.extend(chunk)
            last_rx = time.time()
    ser.close()
    if args.out:
        with open(args.out, "wb") as fh:
            fh.write(bytes(buf))
        print("收到 %d 字节，已写入 %s" % (len(buf), args.out))
    else:
        print("收到 %d 字节" % len(buf))
    return 0


def midi_len(status):
    """状态字对应的数据字节数；系统实时字返回 0。"""
    if status >= 0xF8:
        return 0
    hi = status & 0xF0
    if hi in (0x80, 0x90, 0xA0, 0xB0, 0xE0):
        return 2
    if hi in (0xC0, 0xD0):
        return 1
    return 0


NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def note_name(n):
    return "%s%d" % (NOTE_NAMES[n % 12], n // 12 - 1)


def describe(status, data):
    hi = status & 0xF0
    ch = (status & 0x0F) + 1
    if hi == 0x90 and data and data[-1] == 0:
        return "NoteOff ch=%d note=%s(%d)" % (ch, note_name(data[0]), data[0])
    if hi == 0x90:
        return "NoteOn  ch=%d note=%s(%d) vel=%d" % (ch, note_name(data[0]), data[0], data[1])
    if hi == 0x80:
        return "NoteOff ch=%d note=%s(%d) vel=%d" % (ch, note_name(data[0]), data[0], data[1])
    if hi == 0xA0:
        return "AfterT  ch=%d note=%d val=%d" % (ch, data[0], data[1])
    if hi == 0xB0:
        return "CC      ch=%d ctrl=%d val=%d" % (ch, data[0], data[1])
    if hi == 0xC0:
        return "ProgCh  ch=%d prog=%d" % (ch, data[0])
    if hi == 0xD0:
        return "ChanAT  ch=%d val=%d" % (ch, data[0])
    if hi == 0xE0:
        val = ((data[1] << 7) | data[0]) - 8192
        return "Bend    ch=%d val=%d" % (ch, val)
    if status == 0xF0:
        return "SysEx"
    if status == 0xF7:
        return "SysExEnd"
    if status == 0xFF:
        return "Meta    type=%d" % (data[0] if data else 0)
    return "Status  %02X" % status


def cmd_mon(args):
    ser = open_port(args.port, args.baud, timeout=0.05)
    print("监视 %s @ %d，%s" % (args.port, args.baud, "按 Ctrl+C 结束" if not args.seconds else "%.1f s 后结束" % args.seconds))
    status = None
    data = []
    running = False
    in_sysex = False
    t0 = time.time()
    total = 0
    frames = 0
    try:
        while True:
            if args.seconds and time.time() - t0 > args.seconds:
                break
            chunk = ser.read(256)
            if not chunk:
                continue
            for b in chunk:
                total += 1
                if args.hex:
                    print("%02X " % b, end="")
                    continue
                if b >= 0xF8:
                    print("[%8.3f] 实时 %02X" % (time.time() - t0, b))
                    continue
                if in_sysex:
                    if b == 0xF7:
                        in_sysex = False
                        print("[%8.3f] SysEx 结束" % (time.time() - t0))
                    continue
                if b == 0xF0:
                    in_sysex = True
                    print("[%8.3f] SysEx 开始（跳过内容）" % (time.time() - t0))
                    continue
                if b & 0x80:
                    status = b
                    data = []
                    running = True
                    need = midi_len(status)
                    if need == 0:
                        print("[%8.3f] %s" % (time.time() - t0, describe(status, [])))
                        status = None
                        running = False
                else:
                    if not running or status is None:
                        print("[%8.3f] 孤立数据字节 %02X（没有状态字）" % (time.time() - t0, b))
                        continue
                    data.append(b)
                    if len(data) >= midi_len(status):
                        print("[%8.3f] %s" % (time.time() - t0, describe(status, data)))
                        frames += 1
                        data = []
                        if args.once and status is not None:
                            pass
    except KeyboardInterrupt:
        print("")
    ser.close()
    if args.hex:
        print("")
    print("共收 %d 字节，解析 %d 帧" % (total, frames))
    return 0


def main():
    ap = argparse.ArgumentParser(description="012_bighw_midi 板载 USB-UART 字节管道")
    sub = ap.add_subparsers(dest="cmd")

    p = sub.add_parser("list", help="列出串口")
    p.set_defaults(func=cmd_list)

    p = sub.add_parser("echo", help="回环比对：发什么收什么")
    p.add_argument("-p", "--port", required=True)
    p.add_argument("-b", "--baud", type=int, default=115200)
    p.add_argument("-n", "--n", type=int, default=0,
                   help="伪随机字节数（默认 1024）；给了 -f 时表示只发文件前 n 字节，默认整份")
    p.add_argument("-f", "--file", default="", help="用文件内容代替伪随机")
    p.add_argument("--seed", type=int, default=20261203)
    p.add_argument("--chunk", type=int, default=32, help="每块字节数，默认 32")
    p.add_argument("--interval", type=float, default=0.0, help="块间延时（秒）")
    p.add_argument("--settle", type=float, default=0.2, help="打开端口后等待（秒）")
    p.add_argument("--budget", type=float, default=200.0, help="每块额外等待的位时间数")
    p.set_defaults(func=cmd_echo)

    p = sub.add_parser("send", help="把文件原样发给板子")
    p.add_argument("-p", "--port", required=True)
    p.add_argument("-b", "--baud", type=int, default=115200)
    p.add_argument("-f", "--file", required=True)
    p.add_argument("-n", "--n", type=int, default=0, help="只发前 n 字节")
    p.add_argument("--chunk", type=int, default=64)
    p.add_argument("--interval", type=float, default=0.0)
    p.add_argument("--settle", type=float, default=0.2)
    p.set_defaults(func=cmd_send)

    p = sub.add_parser("recv", help="从板子收字节并落盘")
    p.add_argument("-p", "--port", required=True)
    p.add_argument("-b", "--baud", type=int, default=115200)
    p.add_argument("-o", "--out", default="")
    p.add_argument("-n", "--n", type=int, default=0, help="收满 n 字节就停；0 表示按空闲判停")
    p.add_argument("--idle", type=float, default=2.0, help="空闲多少秒判停")
    p.add_argument("--timeout", type=float, default=60.0, help="总超时")
    p.add_argument("--settle", type=float, default=0.2)
    p.set_defaults(func=cmd_recv)

    p = sub.add_parser("mon", help="把收到的字节按 MIDI 帧打印")
    p.add_argument("-p", "--port", required=True)
    p.add_argument("-b", "--baud", type=int, default=31250)
    p.add_argument("--seconds", type=float, default=0.0, help="运行多少秒后退出，0 表示一直跑")
    p.add_argument("--hex", action="store_true", help="只打十六进制原始字节")
    p.set_defaults(func=cmd_mon)

    args = ap.parse_args()
    if not getattr(args, "cmd", None):
        ap.print_help()
        return 1
    return args.func(args)


if __name__ == "__main__":
    if os.name == "nt":
        try:
            sys.stdout.reconfigure(encoding="utf-8")
        except Exception:
            pass
    raise SystemExit(main())
