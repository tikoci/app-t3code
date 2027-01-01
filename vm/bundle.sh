#!/bin/sh
# Wrap a built system disk in a UTM bundle.
#   ./bundle.sh <system.raw> <apple|qemu> <out-dir>
# Slots: bridge, NAT, user (the Apple backend has no user-mode network).
set -eu
disk=$1 backend=$2 outdir=$3
arch=${BUILD_ARCH:-amd64}
case $arch in amd64) uarch=x86_64 target=q35 ;; arm64) uarch=aarch64 target=virt ;; esac
name=app-t3code.$uarch.$backend
b=$outdir/$name.utm
[ ! -e "$b" ] || { echo "$b exists" >&2; exit 1; }
mkdir -p "$b/Data"
# -c clones on APFS; elsewhere fall back to a sparse copy.
cp -c "$disk" "$b/Data/system.img" 2>/dev/null || cp --sparse=always "$disk" "$b/Data/system.img"
truncate -s "${DATA_SIZE:-32G}" "$b/Data/data.img" 2>/dev/null || mkfile -n "${DATA_SIZE:-32g}" "$b/Data/data.img"

mac() { od -An -N5 -tx1 /dev/urandom | awk 'NR==1 {printf "02:%s:%s:%s:%s:%s", $1,$2,$3,$4,$5}'; }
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
nic() { # mode [port-forwards]
	if [ "$backend" = apple ]; then
		echo "<dict><key>MacAddress</key><string>$(mac)</string><key>Mode</key><string>$1</string></dict>"
	else
		echo "<dict><key>Hardware</key><string>virtio-net-pci</string><key>IsolateFromHost</key><false/><key>MacAddress</key><string>$(mac)</string><key>Mode</key><string>$1</string><key>PortForward</key><array>${2:-}</array></dict>"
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
<key>Notes</key><string>T3 Code: http://t3code.local:3773 - pair with "t3app pairing" in this VM's terminal window.</string>
<key>UUID</key><string>$(uuid)</string></dict>
<key>Drive</key><array>$(drive system.img)$(drive data.img)</array>
X
	if [ "$backend" = apple ]; then
		cp "${EFI_VARS:?set EFI_VARS to an Apple EFI variable store}" "$b/Data/efi_vars.fd"
		cat <<X
<key>Backend</key><string>Apple</string>
<key>Network</key><array>$(nic Bridged)$(nic Shared)</array>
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
<key>Network</key><array>$(nic Bridged)$(nic Shared)$(nic Emulated "$fwd")</array>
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
echo "$b"
