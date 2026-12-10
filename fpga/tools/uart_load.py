#!/usr/bin/env python3
"""Sends OpenSBI, the kernel and the DTB to fpga/programs/uart_loader.s over the UART, then starts them.

    pip install pyserial
    python uart_load.py COM5 --sbi fw_jump.bin --kernel Image --dtb board.dtb
    python uart_load.py COM5 ... --divisor 1        781250 baud, if the adapter can do it
    python uart_load.py /dev/ttyUSB0 --kernel Image --dtb ../../linux/dts/board.dts   (dts is run through dtc)

Run it with Windows Python and a COMx port (WSL2 can't see COM ports without usbipd;
under WSL1 COM5 is /dev/ttyS5). Reset the board (KEY0) first: the loader prints 'L'.

Records: cmd(1) addr(4) len(4) data crc32(4), little endian, crc over everything before it.
The loader answers 'K' (good, written) or 'N' (bad crc / timeout), and a record is
sent again after an 'N' or no answer.

Speed: the loader starts at 111600 baud (divisor 7, ~10 KB/s). By default this script then
switches both ends to divisor 2 = 390625 baud (~37 KB/s). Divisor 1 = 781250 baud (~70 KB/s)
passed in simulation but has less margin on the board. FTDI and CH340 adapters do these
rates, a CP2102 may not: use --divisor 7 to stay at 115200.
"""
import argparse
import binascii
import os
import shutil
import struct
import subprocess
import sys
import time

import serial

SBI_LOAD    = 0x80000000
KERNEL_LOAD = 0x80400000
DTB_LOAD    = 0x83F00000
RAM_BASE    = 0x80000000    # the 64 MB SDRAM, seen at 0x80000000
RAM_END     = 0x83FF0000    # loader's record buffer starts here
LOAD_MAX    = 4096          # largest record the loader takes
QUIET       = 1.0           # s, longer than the loader's ~0.3 s byte timeout
CPU_HZ      = 12_500_000


class Loader:
    def __init__(self, port, baud, chunk, retries):
        self.ser = serial.Serial(port, baud, timeout=0.05)
        self.chunk = chunk
        self.retries = retries
        self.resent = 0

    def answer(self, timeout):
        """First 'K' or 'N' from the board, None after timeout. Other bytes are ignored."""
        end = time.time() + timeout
        while time.time() < end:
            for c in self.ser.read(64):
                if c in b"KN":
                    return chr(c)
        return None

    def resync(self):
        """Wait until the loader has given up on a broken record, then drop what it sent."""
        time.sleep(QUIET)
        self.ser.reset_input_buffer()

    def ping(self, tries=20):
        self.ser.reset_input_buffer()
        for _ in range(tries):
            self.ser.write(b"P")
            if self.answer(0.5) == "K":
                return
            self.resync()
        sys.exit("no answer from the loader: is uart_loader.s in the boot rom and the board reset?")

    def record(self, cmd, addr, data=b""):
        body = cmd + struct.pack("<II", addr, len(data)) + data
        pkt = body + struct.pack("<I", binascii.crc32(body) & 0xFFFFFFFF)
        for attempt in range(self.retries + 1):
            self.ser.write(pkt)
            # 4096 bytes take ~0.37 s on the wire, then the loader copies them
            a = self.answer(1.0 + len(pkt) * 10 / self.ser.baudrate)
            if a == "K":
                return
            self.resent += 1
            print(f"\n  0x{addr:08X}: {'bad checksum' if a == 'N' else 'no answer'}, resending"
                  f" ({attempt + 1}/{self.retries})", file=sys.stderr)
            self.resync()
        sys.exit(f"record at 0x{addr:08X} failed {self.retries + 1} times, giving up")

    def set_divisor(self, d):
        """Switch the board, then this end, to 12.5 MHz / (16 x d)."""
        self.record(b"B", d)
        time.sleep(0.05)                    # the board switches after its 'K' has left
        self.ser.baudrate = CPU_HZ // (16 * d)
        self.ser.reset_input_buffer()
        for _ in range(5):
            self.ser.write(b"P")
            if self.answer(0.5) == "K":
                return
            self.resync()
        sys.exit(f"no answer at {self.ser.baudrate} baud (adapter can't do it?). "
                 "Reset the board and run again with --divisor 7")

    def load(self, name, addr, data):
        t0 = time.time()
        total = len(data)
        for off in range(0, total, self.chunk):
            self.record(b"L", addr + off, data[off:off + self.chunk])
            done = min(off + self.chunk, total)
            dt = time.time() - t0
            rate = done / dt if dt else 0
            left = (total - done) / rate if rate else 0
            bar = "#" * (30 * done // total)
            print(f"\r{name:7s} [{bar:30s}] {done * 100 // total:3d}%  {done:>9,} / {total:,} B"
                  f"  {rate / 1024:5.1f} KB/s  {left:4.0f} s left ", end="", flush=True)
        print(f"\r{name:7s} [{'#' * 30}] 100%  {total:>9,} B at 0x{addr:08X}"
              f" in {time.time() - t0:.1f} s{' ' * 20}")


def read_image(path):
    if path.endswith(".dts"):
        if not shutil.which("dtc"):
            sys.exit("dtc not found, pass a compiled .dtb instead")
        return subprocess.run(["dtc", "-I", "dts", "-O", "dtb", path],
                              check=True, capture_output=True).stdout
    return open(path, "rb").read()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("port", help="serial port, e.g. COM5 or /dev/ttyUSB0")
    p.add_argument("--baud", type=int, default=115200, help="default 115200 (the board runs 111600, within 3%%)")
    p.add_argument("--sbi", help=f"OpenSBI fw_jump.bin, loaded at 0x{SBI_LOAD:08X}")
    p.add_argument("--kernel", help=f"kernel Image, loaded at 0x{KERNEL_LOAD:08X}")
    p.add_argument("--dtb", help=f"device tree (.dtb, or .dts with dtc), loaded at 0x{DTB_LOAD:08X}")
    p.add_argument("--load", action="append", default=[], metavar="FILE@ADDR",
                   help="any other file, e.g. initrd.bin@0x01000000 (can be repeated)")
    p.add_argument("--entry", type=lambda s: int(s, 0), default=SBI_LOAD, help="jump address, default 0x80000000 (OpenSBI)")
    p.add_argument("--divisor", type=int, default=2,
                   help="uart divisor for the transfer: 2 = 390625 baud (default), 1 = 781250, 7 = stay at 115200")
    p.add_argument("--chunk", type=int, default=LOAD_MAX, help=f"bytes per record, at most {LOAD_MAX}")
    p.add_argument("--retries", type=int, default=10, help="resends per record before giving up")
    p.add_argument("--no-go", action="store_true", help="load only, don't jump")
    p.add_argument("--console", action="store_true", help="after the jump, print what the board sends (Ctrl+C to stop)")
    a = p.parse_args()

    if not 1 <= a.divisor <= 255:
        sys.exit("--divisor must be 1..255")
    if not 0 < a.chunk <= LOAD_MAX:
        sys.exit(f"--chunk must be 1..{LOAD_MAX}")
    images = []
    for name, path, addr in (("opensbi", a.sbi, SBI_LOAD), ("kernel", a.kernel, KERNEL_LOAD), ("dtb", a.dtb, DTB_LOAD)):
        if path:
            images.append((name, read_image(path), addr))
    for spec in a.load:
        path, _, addr = spec.rpartition("@")
        images.append((os.path.basename(path)[:7], read_image(path), int(addr, 0)))
    if not images and a.no_go:
        sys.exit("nothing to do")

    # images must fit below the loader's buffer and must not overlap
    spans = sorted((addr, addr + len(d), n) for n, d, addr in images)
    for (s0, e0, n0), (s1, e1, n1) in zip(spans, spans[1:]):
        if e0 > s1:
            sys.exit(f"{n0} (0x{s0:08X}-0x{e0:08X}) overlaps {n1} at 0x{s1:08X}")
    for s, e, n in spans:
        if s < RAM_BASE:
            sys.exit(f"{n} at 0x{s:08X} is below 0x{RAM_BASE:08X} (use the 0x80000000 copy of the SDRAM)")
        if e > RAM_END:
            sys.exit(f"{n} ends at 0x{e:08X}, past 0x{RAM_END:08X}")

    ld = Loader(a.port, a.baud, a.chunk, a.retries)
    ld.ping()
    print(f"loader found on {a.port}")
    if a.divisor != 7:
        ld.set_divisor(a.divisor)
        print(f"switched to {ld.ser.baudrate} baud")
    t0 = time.time()
    for name, data, addr in images:
        ld.load(name, addr, data)
    total = sum(len(d) for _, d, _ in images)
    print(f"loaded {total:,} B in {time.time() - t0:.1f} s, {ld.resent} record(s) resent")

    if a.no_go:
        return
    ld.record(b"G", a.entry)
    print(f"jumped to 0x{a.entry:08X} (a0 = hartid, a1 = 0x{DTB_LOAD:08X})")
    if a.console:
        ld.ser.baudrate = a.baud            # OpenSBI / Linux set the uart back to 115200 (divisor 7)
        ld.ser.timeout = 0.1
        try:
            while True:
                b = ld.ser.read(256)
                if b:
                    sys.stdout.write(b.decode("utf-8", "replace"))
                    sys.stdout.flush()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
