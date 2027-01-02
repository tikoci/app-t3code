#!/bin/sh
# Build the appliance disk: boot Debian's generic cloud image once under QEMU,
# let provision.sh turn it into a host for the app-t3code container, power off.
#   ./build.sh <debian-generic.qcow2> <out.raw>
# BUILD_ARCH=amd64|arm64 picks the guest; the accelerator follows the host.
# T3APP_IMAGE names the container image, ideally by digest.
set -eu
src=$1 out=$2
here=$(cd "$(dirname "$0")" && pwd)
arch=${BUILD_ARCH:-amd64}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
host=$(uname -m); [ "$host" = aarch64 ] && host=arm64; [ "$host" = x86_64 ] && host=amd64

accel=tcg cpu=max
if [ "$host" = "$arch" ]; then
	if [ "$(uname -s)" = Darwin ] && [ "$(sysctl -n kern.hv_support)" = 1 ]; then accel=hvf cpu=host
	elif [ -w /dev/kvm ]; then accel=kvm cpu=host; fi
fi
accel=${BUILD_ACCEL:-$accel}
# Emulated pointer authentication is slow; the cheap variant is fine for a build.
if [ "$accel" = tcg ]; then cpu=max; [ "$arch" = amd64 ] || cpu=max,pauth-impdef=on; fi

# The seed disk carries cloud-init's files and everything provision.sh needs.
seed=$work/seed; mkdir "$seed"
cp "$here/user-data" "$here/provision.sh" "$here/../scripts/install-agent-note.ts" "$seed/"
echo "${T3APP_IMAGE:-ghcr.io/tikoci/app-t3code:0.1}" > "$seed/image"
echo 'instance-id: app-t3code-vm-build' > "$seed/meta-data"
cp -R "$here/rootfs" "$work/rootfs"
help=$work/rootfs/usr/local/share/appliance/routeros-pairing.js
mkdir -p "${help%/*}"
sed 's/const HOST = "routeros";/const HOST = "vm";/' "$here/../client/routeros-pairing.js" > "$help"
grep -q 'HOST = "vm"' "$help" || { echo "client/routeros-pairing.js has no HOST line" >&2; exit 1; }
# What agents are told: the VM's own note, plus how to install tools from the image's.
note=$work/rootfs/usr/local/share/appliance/agent/etc/t3app/agent-note.txt
mkdir -p "${note%/*}"
tools=$(sed -n '/^## If a tool is missing/,/^## Limits/p' "$here/../etc/t3app/agent-note.txt" | sed '$d')
[ -n "$tools" ] || { echo "etc/t3app/agent-note.txt has no section on missing tools" >&2; exit 1; }
{ cat "$here/agent-note.txt"; printf '%s\n' "$tools"; } > "$note" # not echo: sh rewrites backslashes
COPYFILE_DISABLE=1 tar --no-xattrs -C "$work/rootfs" -cf "$seed/rootfs.tar" .
if command -v hdiutil >/dev/null; then
	hdiutil makehybrid -quiet -iso -joliet -default-volume-name cidata -o "$work/seed.iso" "$seed"
else
	xorriso -as mkisofs -quiet -V cidata -J -r -o "$work/seed.iso" "$seed"
fi

qemu-img convert -O raw "$src" "$out"
qemu-img resize -q -f raw "$out" "${SYSTEM_SIZE:-8G}"

case $arch in
amd64) set -- qemu-system-x86_64 -machine q35 ;;
arm64) set -- qemu-system-aarch64 -machine virt -bios "${EFI_CODE:-/usr/share/qemu-efi-aarch64/QEMU_EFI.fd}" ;;
esac
echo "building $arch with $accel; console log: $out.log"
"$@" -accel "$accel" -cpu "$cpu" -smp 4 -m 4096 -display none -no-reboot \
	-device virtio-rng-pci \
	-drive file="$out",format=raw,if=none,id=sys,cache=unsafe,discard=unmap -device virtio-blk-pci,drive=sys \
	-drive file="$work/seed.iso",format=raw,if=none,id=seed,readonly=on -device virtio-blk-pci,drive=seed \
	-netdev user,id=n0 -device virtio-net-pci,netdev=n0,romfile= \
	-serial "file:$out.log" -monitor none
grep -q '^APPLIANCE-BUILD-OK' "$out.log" || { tail -40 "$out.log"; echo "provisioning failed" >&2; exit 1; }
echo "built $out"
