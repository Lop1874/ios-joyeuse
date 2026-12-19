#!/bin/sh
# Read the SWEET console log (kernel patch 0047) from a phone booted into
# OrangeFox recovery (fastboot boot recovery/recovery.img; adb root shell).
#   tools/sweet-log-pull.sh [-s SERIAL] OUT.txt
# Only reads: the last 1025 blocks (4 KiB) of the root partition.
# The ring sits at the end of the partition the kernel mounted as root
# (boot-arg ufsroot=, default userdata). Environment:
#   SWEET_PART=ios   partition name (joyeuse keeps iOS in its own "ios" partition)
#   SWEET_SU=1       run the reads through su (a rooted Android such as PixelOS
#                    with Magisk instead of a recovery with an adb root shell)
set -eu

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
	echo "Usage: $(basename "$0") [-s SERIAL] OUT.txt"
	echo "Pull the 4 MiB kernel log ring from the root partition via ADB."
	echo "SWEET_PART=name picks the partition (default userdata); SWEET_SU=1 reads via su."
	exit 0
fi

ADB="adb"
if [ "${1:-}" = "-s" ]; then
	shift
	SERIAL=${1:?Error: -s requires a device serial}
	shift
	ADB="adb -s $SERIAL"
fi

out=${1:?usage: sweet-log-pull.sh [-s SERIAL] OUT.txt}
command -v adb >/dev/null 2>&1 || { echo "Error: adb not found in PATH" >&2; exit 1; }

part=${SWEET_PART:-userdata}
case $part in *[!A-Za-z0-9_]*|'') echo "bad SWEET_PART: $part" >&2; exit 1;; esac
run() { if [ "${SWEET_SU:-0}" = 1 ]; then echo "su -c '$1'"; else echo "$1"; fi; }
dev=$($ADB shell "$(run "for d in /dev/block/by-name/$part /dev/block/bootdevice/by-name/$part; do [ -e \$d ] && readlink -f \$d && break; done")" 2>/dev/null | tr -d '\r')
[ -n "$dev" ] || { echo "$part block device not found on connected device" >&2; exit 1; }
bytes=$($ADB shell "$(run "blockdev --getsize64 $dev")" | tr -d '\r')
skip=$((bytes / 4096 - 1025))
$ADB exec-out "$(run "dd if=$dev bs=4096 skip=$skip count=1025 2>/dev/null")" > "$out.bin"
echo "$dev: $bytes bytes, read blocks $skip.. ($(stat -c %s "$out.bin") bytes)" >&2
python3 "$(dirname "$0")/sweet-log.py" "$out.bin" "$out"
