#!/bin/bash
# Put the phone's "ios" partition back to a root image by rewriting only the 4 MiB chunks that differ
# (a full 16 GiB write over adb takes ~35 min; after a boot usually a few hundred MiB changed).
#
#   tools/joyeuse-root-sync.sh IMAGE          (run from git bash on Windows, phone in PixelOS, su)
#
# IMAGE is read through its path as given (e.g. //wsl.localhost/iosjoy/work/ios16-root.img); its chunk
# hashes are cached next to this script's output as IMAGE-named .md5 under logs/.
set -euo pipefail
cd "$(dirname "$0")/.."
img=${1:?image}
ADB=${ADB:-adb}
CH=4194304
size=$(stat -c %s "$img")
n=$(( (size + CH - 1) / CH ))
cache="logs/$(basename "$img").md5"
if [[ ! -s $cache ]]; then
	echo "hashing $n local chunks -> $cache"
	python -I -c '
import hashlib, sys
f = open(sys.argv[1], "rb"); out = open(sys.argv[2], "w")
while True:
    b = f.read(4194304)
    if not b: break
    out.write(hashlib.md5(b).hexdigest() + "\n")
' "$img" "$cache"
fi
if [[ ${REUSE_PHONE_HASHES:-0} != 1 ]]; then echo "hashing $n chunks on the phone"
$ADB shell "su -c 'd=\$(readlink -f /dev/block/by-name/ios); i=0; while [ \$i -lt $n ]; do dd if=\$d bs=$CH skip=\$i count=1 2>/dev/null | md5sum | cut -c1-32; i=\$((i+1)); done'" | tr -d '\r' > logs/phone-root.md5; fi
mapfile -t want < <(tr -d '\r' < "$cache")
mapfile -t have < <(tr -d '\r' < logs/phone-root.md5)
[[ ${#have[@]} -eq $n ]] || { echo "phone gave ${#have[@]} of $n hashes" >&2; exit 1; }
diff=()
for ((i = 0; i < n; i++)); do [[ ${want[i]} == "${have[i]}" ]] || diff+=("$i"); done
echo "${#diff[@]} chunks differ"
for i in "${diff[@]}"; do
	dd if="$img" bs=$CH skip="$i" count=1 status=none |
		$ADB exec-in "su -c 'dd of=/dev/block/by-name/ios bs=$CH seek=$i conv=notrunc 2>/dev/null'"
	# exec-in returns when stdin closes, possibly before the phone's dd has written everything
	for _ in 1 2 3 4 5 6 7 8 9 10; do $ADB shell "pidof dd >/dev/null" || break; sleep 0.5; done
	$ADB shell "su -c sync"
	got=$($ADB shell "su -c 'dd if=/dev/block/by-name/ios bs=$CH skip=$i count=1 2>/dev/null | md5sum | cut -c1-32'" | tr -d '\r')
	[[ $got == "${want[i]}" ]] || { echo "chunk $i still differs ($got)" >&2; exit 1; }
done
$ADB shell "su -c sync"
echo "ios partition matches $img"
