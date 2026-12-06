#!/usr/bin/env python3
# packs sbi, kernel and dtb into flash.mem for $readmemh
# usage: mkflash.py sbi.bin kernel.bin board.dtb flash.mem [flash_base]
import struct, sys

MAGIC = 0x544F4F42      # "BOOT"
FLASH_SIZE = 0x10000    # 64 KB from FLASH_BASE

def pad4(b):
    return b + b"\0" * (-len(b) % 4)

sbi, kern, dtb = (pad4(open(f, "rb").read()) for f in sys.argv[1:4])
out = sys.argv[4]
base = int(sys.argv[5], 0) if len(sys.argv) > 5 else 0x10000

blob = struct.pack("<4I", MAGIC, len(sbi), len(kern), len(dtb)) + sbi + kern + dtb
if len(blob) > FLASH_SIZE:
    sys.exit(f"flash image too big: {len(blob)} bytes")

with open(out, "w") as f:
    f.write(f"@{base // 4:08x}\n")      # word address in the ram array
    for (w,) in struct.iter_unpack("<I", blob):
        f.write(f"{w:08x}\n")
print(f"{out}: sbi {len(sbi)} B, kernel {len(kern)} B, dtb {len(dtb)} B, total {len(blob)} B")
