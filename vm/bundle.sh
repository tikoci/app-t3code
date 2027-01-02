#!/bin/sh
# Wrap a built system disk in a UTM bundle with a blank data disk.
#   ./bundle.sh <system.raw> <apple|qemu> <out-dir>
# Slots: bridge, NAT, user (the Apple backend has no user-mode network).
# Both disks are sparse inside the file, so they survive zip and unzip small:
# ASIF for Apple (needs macOS 26), qcow2 for QEMU.
set -eu
disk=$1 backend=$2 outdir=$3
here=$(cd "$(dirname "$0")" && pwd)
arch=${BUILD_ARCH:-amd64}
case $arch in amd64) uarch=x86_64 target=q35 ;; arm64) uarch=aarch64 target=virt ;; esac
name=app-t3code.$uarch.$backend
final=$outdir/$name.utm
[ ! -e "$final" ] || { echo "$final exists" >&2; exit 1; }
# Built under another name, so a failed run leaves no half bundle behind.
b=$outdir/.$name.partial dev='' attaching=''
cleanup() {
	if [ -z "$dev" ] && [ -n "$attaching" ]; then
		sleep 2 # cancelled while attaching: macOS may still be adding the disk
		dev=$(hdiutil info | awk -v f="$attaching" '/^image-path/ {p = $0} /^\/dev\/disk/ && index(p, f) {print $1; exit}')
	fi
	if [ -n "$dev" ] && ! diskutil eject "$dev" >/dev/null; then
		echo "$dev is still attached; run: diskutil eject $dev" >&2
	fi
	rm -rf "$b"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
rm -rf "$b"
mkdir -p "$b/Data"

# appliance-data formats only a disk that starts with this marker.
marker=T3CODE-DATA-NEW
asif() { diskutil image create blank --fs none --format ASIF --size "$1" "$2" >/dev/null; }
attach() { # sets dev and raw
	attaching=.$name.partial/Data/${1##*/}
	dev=$(diskutil image attach --noMount "$1" | grep -o '/dev/disk[0-9]*' | head -1)
	[ -n "$dev" ] || { echo "could not attach $1" >&2; exit 1; }
	raw=/dev/r${dev#/dev/}
}
eject() { diskutil eject "$dev" >/dev/null; dev=''; attaching=''; }
if [ "$backend" = apple ]; then
	ext=asif
	asif "${DATA_SIZE:-32G}" "$b/Data/data.asif"
	attach "$b/Data/data.asif"
	printf %s "$marker" | dd of="$raw" bs=4096 conv=sync 2>/dev/null
	eject
	asif "$(stat -f %z "$disk")" "$b/Data/system.asif"
	attach "$b/Data/system.asif"
	# `diskutil image create from` stores the zeros too; skip them instead.
	dd if="$disk" of="$raw" bs=1m conv=sparse 2>/dev/null
	want=$(openssl sha256 -r < "$disk") got=$(dd if="$raw" bs=1m 2>/dev/null | openssl sha256 -r)
	[ "$want" = "$got" ] || { echo "the ASIF copy differs from $disk" >&2; exit 1; }
	eject
	swift "$here/efi-vars.swift" "$b/Data/efi_vars.fd"
else
	ext=qcow2
	qemu-img convert -O qcow2 "$disk" "$b/Data/system.qcow2"
	qemu-img create -q -f raw "$b/data.raw" "${DATA_SIZE:-32G}"
	printf %s "$marker" | dd of="$b/data.raw" conv=notrunc 2>/dev/null
	qemu-img convert -O qcow2 "$b/data.raw" "$b/Data/data.qcow2"
	rm "$b/data.raw"
fi

# The prefix tells appliance-slots what the adapter is: a0 bridge, a1 NAT,
# a2 QEMU user-mode. T3 is closed on everything but a1 and a2 by default.
mac() { od -An -N3 -tx1 /dev/urandom | awk -v p="02:54:$1" 'NR==1 {printf "%s:%s:%s:%s", p,$1,$2,$3}'; }
uuid() { uuidgen | tr '[:lower:]' '[:upper:]'; }
terminal() { # extra keys; SERIAL=Ptty gives tests a device to drive instead of a window
	[ "${SERIAL:-Terminal}" = Terminal ] || { echo "<dict><key>Mode</key><string>$SERIAL</string>${1:-}</dict>"; return; }
	echo "<dict><key>Mode</key><string>Terminal</string>${1:-}<key>Terminal</key><dict><key>BackgroundColor</key><string>#000000</string><key>CursorBlink</key><true/><key>Font</key><string>Menlo</string><key>FontSize</key><integer>12</integer><key>ForegroundColor</key><string>#ffffff</string></dict></dict>"
}

drive() { # name
	if [ "$backend" = apple ]; then
		echo "<dict><key>Identifier</key><string>$(uuid)</string><key>ImageName</key><string>$1</string><key>Nvme</key><false/><key>ReadOnly</key><false/></dict>"
	else
		echo "<dict><key>Identifier</key><string>$(uuid)</string><key>ImageName</key><string>$1</string><key>ImageType</key><string>Disk</string><key>Interface</key><string>VirtIO</string><key>InterfaceVersion</key><integer>1</integer><key>ReadOnly</key><false/></dict>"
	fi
}
nic() { # role mode [port-forwards]
	if [ "$backend" = apple ]; then
		echo "<dict><key>MacAddress</key><string>$(mac "$1")</string><key>Mode</key><string>$2</string></dict>"
	else
		echo "<dict><key>Hardware</key><string>virtio-net-pci</string><key>IsolateFromHost</key><false/><key>MacAddress</key><string>$(mac "$1")</string><key>Mode</key><string>$2</string><key>PortForward</key><array>${3:-}</array></dict>"
	fi
}
{
	cat <<X
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>ConfigurationVersion</key><integer>4</integer>
<key>Display</key><array/>
<key>Information</key><dict><key>Icon</key><string>linux</string><key>IconCustom</key><false/>
<key>Name</key><string>$name</string>
<key>Notes</key><string>[Open T3 Code](http://t3code.local:3773). For a sign-in link, run **pair** in this VM's window.</string>
<key>UUID</key><string>$(uuid)</string></dict>
<key>Drive</key><array>$(drive system.$ext)$(drive data.$ext)</array>
X
	if [ "$backend" = apple ]; then
		cat <<X
<key>Backend</key><string>Apple</string>
<key>Network</key><array>$(nic a0 Bridged)$(nic a1 Shared)</array>
<key>Serial</key><array>$(terminal)</array>
<key>System</key><dict><key>Architecture</key><string>$uarch</string>
<key>Boot</key><dict><key>EfiVariableStoragePath</key><string>efi_vars.fd</string><key>OperatingSystem</key><string>Linux</string><key>UEFIBoot</key><true/></dict>
<key>CPUCount</key><integer>4</integer><key>GenericPlatform</key><dict/><key>MemorySize</key><integer>4096</integer></dict>
<key>Virtualization</key><dict><key>Audio</key><false/><key>Balloon</key><true/><key>ClipboardSharing</key><false/><key>Entropy</key><true/><key>Keyboard</key><string>Disabled</string><key>Pointer</key><string>Disabled</string></dict>
X
	else
		# Not 3773: the T3 Code desktop app listens there on the host.
		fwd='<dict><key>GuestPort</key><integer>3773</integer><key>HostAddress</key><string>127.0.0.1</string><key>HostPort</key><integer>13773</integer><key>Protocol</key><string>TCP</string></dict>'
		cat <<X
<key>Backend</key><string>QEMU</string>
<key>Input</key><dict><key>MaximumUsbShare</key><integer>3</integer><key>UsbBusSupport</key><string>3.0</string><key>UsbSharing</key><false/></dict>
<key>Network</key><array>$(nic a0 Bridged)$(nic a1 Shared)$(nic a2 Emulated "$fwd")</array>
<key>QEMU</key><dict><key>AdditionalArguments</key><array/><key>BalloonDevice</key><false/><key>DebugLog</key><false/><key>Hypervisor</key><true/><key>PS2Controller</key><false/><key>RNGDevice</key><true/><key>RTCLocalTime</key><false/><key>TPMDevice</key><false/><key>TSO</key><false/><key>UEFIBoot</key><true/></dict>
<key>Serial</key><array>$(terminal "<key>Target</key><string>Auto</string>")</array>
<key>Sharing</key><dict><key>ClipboardSharing</key><false/><key>DirectoryShareMode</key><string>None</string><key>DirectoryShareReadOnly</key><false/></dict>
<key>Sound</key><array/>
<key>System</key><dict><key>Architecture</key><string>$uarch</string><key>CPU</key><string>default</string><key>CPUCount</key><integer>4</integer><key>CPUFlagsAdd</key><array/><key>CPUFlagsRemove</key><array/><key>ForceMulticore</key><false/><key>JITCacheSize</key><integer>0</integer><key>MemorySize</key><integer>4096</integer><key>Target</key><string>$target</string></dict>
X
	fi
	echo '</dict></plist>'
} > "$b/config.plist"
command -v plutil >/dev/null && plutil -lint "$b/config.plist"
mv "$b" "$final"
echo "$final"
