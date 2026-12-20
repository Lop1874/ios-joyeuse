#!/bin/bash
# Build a joyeuse (Redmi Note 9 Pro) boot image: ADT + payload + shim.
#
#   tools/joyeuse-boot-image.sh KERNEL NAME [EXTRA_BOOT_ARGS...]
#
# -> shim/out/shim-boot-NAME.img. Needs research/ipsw-x/d22ap.adt (see README)
# and dtb/joyeuse/dtb (the DTB from the phone's boot.img).
# sweettouch=0 is mandatory: the sweet touch driver drives TLMM GPIO 90 high,
# which is the fingerprint IRQ on joyeuse (docs/JOYEUSE.md). The joyeuse
# FT8756 driver runs with joytouch=1 and needs its firmware in the ADT:
# research/joyeuse/ft8756_huaxing_v0e.bin (tools/joyeuse-touch-fw.py), or
# JOY_TOUCH_FW=FILE. JOY_CPUS=6 leaves the two A76 cores off (default 8).
# The root lives in the "ios" partition (ufsroot=ios).
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# -ge 2 ]] || { sed -n '2,12p' "$0"; exit 2; }
kernel=$1 name=$2; shift 2
[[ -f dtb/joyeuse/dtb ]] || { echo "missing dtb/joyeuse/dtb" >&2; exit 1; }

args="debug=0xc serial=3 cpus=${JOY_CPUS:-8} keepsyms=1 -enable_kprintf_spam -noprogress"
# JOY_VERBOSE=1: kernel and launchd text stays on screen until iOS draws its first frame.
quiet=" sweetfb_noconsole=1"
[[ ${JOY_VERBOSE:-0} == 1 ]] && { args+=" -v"; quiet=""; }
args+=" rd=ufsroot0 ufsroot=ios ufsrw=1 rootrw=1"
args+=" unentitled_ios_sim_launch=1 ignition_level=1 wdt_test=no_user_checkin wdt=-1"
args+=" launchd_unsecure_cache=1 sweetfb_hz=${JOY_FB_HZ:-60}${quiet} sweettouch=0"
# Sweet panel code that does not fit joyeuse's FT8756 LCD (docs/JOYEUSE.md):
# L18A is the touch IO rail here, the backlight is WLED (not DCS 0x51), and
# TDDI touch stops while the panel sleeps.
if grep -aq "SWEET WLED" "$kernel"; then
	# 0252: brightness through the PM6150L WLED; display off = black frame + WLED module off, panel
	# kept awake (sweetpanelsleep=2) so touch keeps working.
	args+=" sweetpanelvci=0 sweetbacklight=1 sweetwled=1 sweetpanelsleep=2"
else
	args+=" sweetpanelvci=0 sweetbacklight=0 sweetpanelsleep=0"
fi
# DC's GPU DCVS defaults to 800 MHz (sweet's TURBO). joyeuse's A618 (SM7125) lists 267..750 MHz
# (kgsl gpu_available_frequencies); at 800 MHz GX measured 0 kHz and the iOS handoff failed (joy10).
# 650 MHz is the highest level in DC's table that joyeuse supports.
args+=" sweetgpukhz=650000"
for a in "$@"; do args+=" $a"; done
case " $args " in *" sweettouch=0 "*) ;; *) echo "refusing: sweettouch=0 missing" >&2; exit 1;; esac
case " $args " in *" sweettouch="[!0]*) echo "refusing: sweettouch must stay 0" >&2; exit 1;; esac
fw=${JOY_TOUCH_FW:-research/joyeuse/ft8756_huaxing_v0e.bin}
adtfw=()
case " $args " in
*" joytouch=1 "*)
	[[ -f $fw ]] || { echo "joytouch=1 needs $fw (tools/joyeuse-touch-fw.py)" >&2; exit 1; }
	adtfw=(--touch-fw "$fw");;
esac

mkdir -p shim/out
python3 tools/mkadt.py "shim/out/joyeuse-$name.adt" --highmem "${adtfw[@]}"
# DC kernels (patch 0248, __ARM_AMP__ + sched_amp) need cpu0-5 typed 'E' and cpu6-7 'P'. With the
# ADT's zero cluster-types there is no P pset and workqueue threads for user QoS never run: lsd
# blocks in dispatch_sync while seeding and SpringBoard never draws. joyeuse is also 6x A55 + 2x A76.
if grep -aq sched_amp "$kernel"; then
	python3 tools/adt-set-amp.py "shim/out/joyeuse-$name.adt" "shim/out/joyeuse-$name.amp.adt"
	mv "shim/out/joyeuse-$name.amp.adt" "shim/out/joyeuse-$name.adt"
fi
# Adreno 618 firmware (sweetgpu=9) from the phone's /vendor/firmware, kept out
# of git in research/joyeuse-firmware/gpu (SHA256SUMS made at the copy).
case " $args " in
*" sweetgpu="[1-9]*)
	g=research/joyeuse-firmware/gpu
	sum() { awk -v f="$1" '{n=$2; sub(/^\*/, "", n)} n==f {print $1}' "$g/SHA256SUMS"; }
	rm -f "shim/out/joyeuse-$name.gpu.adt"
	python3 tools/sweet-adreno-firmware.py "shim/out/joyeuse-$name.adt" "$g/a618_gmu.bin" \
		"shim/out/joyeuse-$name.gpu.adt" --sha256 "$(sum a618_gmu.bin)" \
		--sqe-firmware "$g/a630_sqe.fw" --sqe-sha256 "$(sum a630_sqe.fw)" \
		--zap-metadata "$g/a615_zap.mdt" --zap-metadata-sha256 "$(sum a615_zap.mdt)" \
		--zap-code "$g/a615_zap.b02" --zap-code-sha256 "$(sum a615_zap.b02)" \
		--zap-reserved-base 0x93b15000
	mv "shim/out/joyeuse-$name.gpu.adt" "shim/out/joyeuse-$name.adt";;
esac
python3 tools/mkpayload.py "$kernel" "shim/out/joyeuse-$name.adt" "shim/out/payload-$name.bin" --cmdline "$args"
SWEET_DTB=../dtb/joyeuse/dtb shim/build.sh "../shim/out/payload-$name.bin"
cp shim/out/shim-boot.img "shim/out/shim-boot-$name.img"
python3 tools/unpack_bootv2.py "shim/out/shim-boot-$name.img" "shim/out/check-$name" >/dev/null
cmp "shim/out/check-$name/ramdisk" "shim/out/payload-$name.bin"
cmp "shim/out/check-$name/dtb" dtb/joyeuse/dtb
echo "shim/out/shim-boot-$name.img"
echo "boot-args: $args"
