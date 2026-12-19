# Port to joyeuse (Redmi Note 9 Pro global, SM7125 "atoll")

Status: **bring-up preparation, not booted yet.** Everything below was read
from a real joyeuse (PixelOS 16, Magisk root) on 2026-12-19; nothing in this
file is a guess unless marked as one.

## Hardware compared with sweet

SM7125 (`atoll`) is a different Qualcomm platform than SM7150 (`sdmmagpie`),
but every block the sweet kernel and shim touch sits at the same address.

| Block | sweet | joyeuse (live FDT) | Same? |
| --- | --- | --- | --- |
| GICv3 | 0x17a00000 / 0x17a60000 | `interrupt-controller@17a00000` | yes |
| CPUs | MPIDR 0x000..0x700, 6x A55 + 2x A76 | `cpu@0`..`cpu@700` | yes |
| UFS host | 0x01d84000 | `ufshc@1d84000` | yes |
| ABL framebuffer | 0x9c000000, 0x1700000, 1080x2400 | `cont_splash_region@9c000000`, 0x1700000 | yes |
| DDR (upper bank) | 0x1_00000000 + 0xfcc00000 | 0x1_00000000 + 0x1_00000000 (6 GB device) | ADT value fits |
| SPMI arbiter | core 0xc440000, obsrvr 0xe600000, cnfg 0xc40a000 | same | yes |
| Power / vol-down | PM6150 PON | PM6150 `qcom,power-on@800` | yes |
| Volume up | PM6150L GPIO2 | `gpio_keys` -> PM6150L GPIO2 | yes |
| RPMh apps RSC / cmd-db | 0x18220000 / 0xc3f000c | same | yes |
| GCC | 0x100000 | `qcom,atoll-gcc` @0x100000 | yes |
| IMEM | 0x146aa000 | same | yes |
| USB DWC3 | 0xa600000 | `ssusb@a600000` | yes |
| GPU | Adreno 618 | Adreno 618 v1 | yes (unused) |
| TLMM | tiled, NORTH at 0x3900000 | `qcom,atoll-pinctrl` @0x3400000 (0x989000), layout unverified | **differs** |
| Panel | AMOLED | FT8756 (Huaxing) video-mode LCD | differs (copy path is the same) |
| Touch | GT9896 / FocalTech over **I2C** (SE @0xa84000) | FocalTech FT8756 TDDI over **SPI** (`spi@a94000`), reset GPIO 8, irq GPIO 9 | **differs** |

## Hazard: do not run the sweet touch driver

`sweet_touch.c` drives TLMM GPIO 90 high as a "board power enable". On joyeuse
GPIO 90 is the **fingerprint sensor interrupt** (`fpc,gpio_irq = <tlmm 90>`).
It also assumes the sweet TLMM tile layout and the I2C serial engine.
Every joyeuse boot must pass **`sweettouch=0`**, also with the joyeuse touch
driver below (`tools/joyeuse-boot-image.sh` refuses anything else). (L11C, which the driver votes to 3.2 V, is the WLAN 3.3 V rail on
joyeuse, so that part is harmless.)

## Touch: FT8756 over SPI (`joytouch=1`)

`bsd/dev/joyeuse_touch.c` (patch 0082) drives the FocalTech FT8756 TDDI:

- Bus: GENI SE wrapper1 SE5 at 0xa94000 in SPI mode 0, polled FIFO, clock
  from XO (19.2 MHz / 4, below the DT's 8 MHz). GCC vote 0x52008 bits 18-21
  and 27, RCG 0x18608 (Linux `gcc-atoll.c`). Pins GPIO 53-56, TLMM WEST tile
  (0x3500000), function 2 = qup15, 6 mA, no pull.
- Reset GPIO 8 and interrupt GPIO 9 on the NORTH tile (0x3900000). The
  driver polls the report every 10 ms instead of using the interrupt.
- The IC has **no flash**. After each reset the host writes the firmware into
  its PRAM (0x0) and DRAM (0xd00000), checks both with the IC's ECC command
  and starts it (Linux `ft8756_spi/focaltech_flash.c`, boot ID 0x87 0x56).
  The firmware is not in git: convert
  `drivers/input/touchscreen/ft8756_spi/include/firmware/fw_huaxing_v0e.i`
  from the phone's kernel source (LineageOS `android_kernel_xiaomi_sm6250`)
  with `tools/joyeuse-touch-fw.py fw_huaxing_v0e.i research/joyeuse/ft8756_huaxing_v0e.bin`
  (180224 bytes, PRAM 63640, DRAM 4666). `joyeuse-boot-image.sh ... joytouch=1`
  passes it to `mkadt.py --touch-fw`, which puts it into ADT `/joyeuse-touch`.
- Starts after `sweettouchdelay` seconds (default 30). All log lines start
  with `JOY TOUCH:`.

## Partition layout used

The phone carried PixelOS + Windows on ARM. Windows was removed with the
user's approval; its partition became `ios`:

```
17 super     8.0 GiB
18 userdata 36.4 GiB   PixelOS (kept: root shell for log pulls, fallback)
19 esp       286 MiB   left as is
20 ios      68.1 GiB   iOS HFS+ root (boot-arg ufsroot=ios)
```

The original GPT is kept outside git (`backup/sda-gpt.bin`, sgdisk format).
Because the kernel's persistent log ring sits at the end of the root partition,
it is in `ios` too. Pull it from PixelOS:

```sh
SWEET_PART=ios SWEET_SU=1 tools/sweet-log-pull.sh logs/boot-NAME.txt
```

## Boot image

The PixelOS `boot.img` header matches the sweet layout (v2, page 4096, kernel
0x8000, ramdisk 0x1000000, tags 0x100, dtb 0x1f00000). Build the shim with the
joyeuse DTB:

```sh
SWEET_DTB=../dtb/joyeuse/dtb shim/build.sh shim/out/payload-X.bin
```

First-boot arguments (sweet's plus the joyeuse ones):

```
debug=0xc serial=3 keepsyms=1 -enable_kprintf_spam -noprogress rd=ufsroot0
ufsroot=ios ufsrw=1 rootrw=1 sweettouch=0 cpus=6 ...
```

## Observed on the phone

- **2026-12-19, shim diagnostics (`shim-boot-joy-diag.img`, no payload):** ABL
  accepted the image (`fastboot boot`), red console drawn at 0x9c000000.
  UFS host `ver=0x210 cap=0x1587031f`, TEST UNIT READY / READ CAPACITY / READ
  all rc 0, LUN0 last LBA 0x1cb97ff (4 KiB blocks), protective MBR + GPT with
  32 entries at LBA 2. Partitions listed include `userdata` (lba 0x28cb00,
  0x9179 MiB, fs "other" = f2fs), `esp` and **`ios` (lba 0xbb6200, 0x11035 MiB)**:
  the kernel's GPT-name lookup (`ufsroot=ios`) has what it needs.

- **2026-12-19 MILESTONE: iOS 16.7.16 LOCK SCREEN ON JOYEUSE (boot `joy1`).**
  Kernel = upstream sweet patch series unchanged (CI run 50523163203 on
  macos-15, `kernel.development.sweet` sha256 14f5387b...), ADT from
  `mkadt.py --highmem`, `tools/joyeuse-boot-image.sh ... joy1` (boot-args in
  that script). Root: `mkiosroot.sh` + `sweet-root-tweaks.py`, 16 GiB image
  (sha256 29788839...) written to `ios` with `adb exec-in su dd` from PixelOS
  (fastboot flash hung at chunk 15/24 with a USB write timeout; ABL then
  ignored commands until a long Power press). Photo: lock screen with
  "Wednesday, December 31", clock 4:35 (no RTC yet), charging icon, camera
  button, home indicator. Touch off (`sweettouch=0`).

- **2026-12-19 MILESTONE: touch works (boot `joy4`, `joytouch=1`).** FT8756
  firmware download over GENI SPI and report polling work; swipes and taps
  reach iOS. First attempt (`joy3`) stopped at the GCC halt check of the
  HW-gated S-AHB branch 0x18010 (`0x8000000a`), fixed by skipping the check
  when bit 1 is set. DFS level 0 of the S5 RCG is XO/1 (`0x1`). UI is slow
  (software rendering on the CPU, `cpus=6`).

## Plan

1. First boot: upstream kernel unchanged, ADT from `tools/mkadt.py --highmem`,
   iOS root image flashed to `ios`, `sweettouch=0`. Goal: home screen
   without touch (buttons work).
2. FocalTech FT8756 SPI driver: done (patch 0082, `joytouch=1`).
3. All 8 cores, battery readout, USB networking as on sweet.
