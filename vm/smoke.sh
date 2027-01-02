#!/bin/sh
# Boot a built system disk with a new data disk and wait for T3 to answer.
# The VM gets three adapters: a QEMU user-mode one, where T3 must answer, an
# unknown one, which counts as LAN, where it must not, and a NAT one, where
# everything must. Ports: T3 on user and LAN, then port 8000 on NAT, LAN and user.
# Writes go to throwaway files, so the disk stays as built.
#   ./smoke.sh <system.raw>
set -eu
disk=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
arch=${BUILD_ARCH:-amd64} port=${PORT:-23773} limit=${LIMIT:-900}
work=$(mktemp -d) qemu=
trap '[ -z "$qemu" ] || kill "$qemu" 2>/dev/null; rm -rf "$work"' EXIT
qemu-img create -q -f qcow2 -b "$disk" -F raw "$work/system.qcow2"
qemu-img create -q -f raw "$work/data.raw" 32G
printf T3CODE-DATA-NEW | dd of="$work/data.raw" conv=notrunc 2>/dev/null
accel=tcg cpu=max
case $arch in
amd64) set -- qemu-system-x86_64 -machine q35; [ -w /dev/kvm ] && accel=kvm cpu=host ;;
arm64) set -- qemu-system-aarch64 -machine virt -bios "${EFI_CODE:-/usr/share/qemu-efi-aarch64/QEMU_EFI.fd}"; cpu=max,pauth-impdef=on ;;
esac
if [ "$(uname -s)" = Darwin ] && [ "$arch" = amd64 ] && [ "$(uname -m)" = x86_64 ]; then accel=hvf cpu=host; fi
"$@" -accel "$accel" -cpu "$cpu" -smp 4 -m 4096 -display none \
	-drive file="$work/system.qcow2",if=none,id=sys -device virtio-blk-pci,drive=sys \
	-drive file="$work/data.raw",format=raw,if=none,id=data -device virtio-blk-pci,drive=data \
	-netdev "user,id=lan,net=10.9.9.0/24,hostfwd=tcp:127.0.0.1:$((port + 1))-:3773,hostfwd=tcp:127.0.0.1:$((port + 3))-:8000" \
	-device virtio-net-pci,netdev=lan,mac=06:00:00:00:00:01,romfile= \
	-netdev "user,id=user,hostfwd=tcp:127.0.0.1:$port-:3773,hostfwd=tcp:127.0.0.1:$((port + 4))-:8000" \
	-device virtio-net-pci,netdev=user,mac=02:54:a2:00:00:02,romfile= \
	-netdev "user,id=nat,net=10.9.8.0/24,hostfwd=tcp:127.0.0.1:$((port + 2))-:8000" \
	-device virtio-net-pci,netdev=nat,mac=02:54:a1:00:00:03,romfile= \
	-chardev "socket,id=tty,path=$work/tty,server=on,wait=off,logfile=$disk.smoke.log" \
	-serial chardev:tty -monitor none &
qemu=$!
start=$(date +%s)
until curl -fso /dev/null -m 5 "http://127.0.0.1:$port/"; do
	now=$(($(date +%s) - start))
	kill -0 $qemu || exit 1
	[ $now -lt "$limit" ] || { tail -60 "$disk.smoke.log"; echo "T3 did not answer in ${limit}s" >&2; exit 1; }
	sleep 2
done
echo "$arch ($accel): T3 answered after $(($(date +%s) - start))s"
python3 "$(dirname "$0")/smoke-lan.py" "$work/tty" "$port"
# The pairing page must carry the VM's instructions, not the router's.
curl -fsS -m 20 "http://127.0.0.1:$port/routeros-pairing.js" | grep -q 'HOST = "vm"'
