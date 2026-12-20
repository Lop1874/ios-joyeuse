#!/bin/bash
# Save the phone's current "ios" partition as a new root image in the iosjoy WSL distro, pulling only the
# 4 MiB chunks that differ from a base image (e.g. after the slow first boot has seeded LaunchServices).
#
#   tools/joyeuse-root-pull.sh BASE OUT     (git bash, phone in PixelOS with su; BASE/OUT are paths inside WSL,
#                                            e.g. /work/ios16-root.img /work/ios16-seeded.img)
# Big copies run inside WSL: a 16 GiB cp over //wsl.localhost crashed the WSL service.
set -euo pipefail
cd "$(dirname "$0")/.."
base=${1:?base image}; out=${2:?output image}
ADB=${ADB:-adb}
CH=4194304
cache="logs/$(basename "$base").md5"
[[ -s $cache ]] || { echo "missing $cache (run joyeuse-root-sync.sh once)" >&2; exit 1; }
mapfile -t base_h < <(tr -d '\r' < "$cache")
n=${#base_h[@]}
if [[ ${REUSE_PHONE_HASHES:-0} != 1 ]]; then echo "hashing $n chunks on the phone"
$ADB shell "su -c 'd=\$(readlink -f /dev/block/by-name/ios); i=0; while [ \$i -lt $n ]; do dd if=\$d bs=$CH skip=\$i count=1 2>/dev/null | md5sum | cut -c1-32; i=\$((i+1)); done'" | tr -d '\r' > logs/phone-root.md5; fi
mapfile -t have < <(tr -d '\r' < logs/phone-root.md5)
[[ ${#have[@]} -eq $n ]] || { echo "phone gave ${#have[@]} of $n hashes" >&2; exit 1; }
pull=logs/pull-$(basename "$out"); rm -rf "$pull"; mkdir -p "$pull"
diff=(); for ((i = 0; i < n; i++)); do [[ ${base_h[i]} == "${have[i]}" ]] || diff+=("$i"); done
echo "${#diff[@]} chunks differ; pulling"
for i in "${diff[@]}"; do
	$ADB exec-out "su -c 'dd if=/dev/block/by-name/ios bs=$CH skip=$i count=1 2>/dev/null'" > "$pull/$i"
	[[ $(md5sum < "$pull/$i" | cut -c1-32) == "${have[i]}" ]] || { echo "chunk $i pulled wrong" >&2; exit 1; }
done
win=$(MSYS_NO_PATHCONV=1 wsl -d iosjoy -- wslpath -u "$(cygpath -m "$PWD/$pull")" 2>/dev/null | tr -d '\r\0' | tail -1)
echo "patching in WSL ($win)"
MSYS_NO_PATHCONV=1 wsl -d iosjoy -u root -- sh -c "cp '$base' '$out.part' && for f in '$win'/*; do dd if=\"\$f\" of='$out.part' bs=$CH seek=\$(basename \"\$f\") count=1 conv=notrunc status=none || exit 1; done && sync && mv '$out.part' '$out'"
cp logs/phone-root.md5 "logs/$(basename "$out").md5"
echo "chunks kept in $pull"
echo "saved $out (${#diff[@]} chunks from phone)"
