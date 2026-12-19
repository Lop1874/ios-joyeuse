#!/usr/bin/env python3
"""Convert the FT8756 touch firmware C array from the Linux kernel into a .bin.

  joyeuse-touch-fw.py fw_huaxing_v0e.i OUT.bin

The joyeuse touch controller (FocalTech FT8756 TDDI, SPI) has no flash: the
host downloads this image into its PRAM/DRAM after every reset (Linux
drivers/input/touchscreen/ft8756_spi/focaltech_flash.c). The array comes from
the phone's GPL kernel source (LineageOS android_kernel_xiaomi_sm6250,
drivers/input/touchscreen/ft8756_spi/include/firmware/fw_huaxing_v0e.i) and is
kept out of git (research/). tools/mkadt.py --touch-fw puts the .bin into the
ADT node /joyeuse-touch, where bsd/dev/joyeuse_touch.c reads it.
"""
import re
import struct
import sys

src, out = sys.argv[1], sys.argv[2]
text = open(src, encoding='utf-8', errors='replace').read()
text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
text = re.sub(r'//[^\n]*', '', text)
data = bytes(int(tok, 0) for tok in re.findall(r'0[xX][0-9a-fA-F]+|\b\d+\b', text))
if len(data) < 0x120:
    sys.exit(f'{src}: only {len(data)} bytes')

# Same sanity checks the vendor driver makes before a download.
be16 = lambda off: struct.unpack_from('>H', data, off)[0]
code, code_n = be16(0x100), be16(0x102)
if code + code_n != 0xFFFF:
    sys.exit(f'bad PRAM length words {code:#x}/{code_n:#x}')
pram = code * 2
const, const_n = be16(0x108), be16(0x10A)
dram = const * 2 if const + const_n == 0xFFFF and const else 0
if pram > len(data) or pram + dram > len(data) or pram > 88 * 1024:
    sys.exit(f'lengths pram {pram} dram {dram} exceed file {len(data)}')
open(out, 'wb').write(data)
print(f'{out}: {len(data)} bytes, PRAM {pram}, DRAM {dram}', file=sys.stderr)
