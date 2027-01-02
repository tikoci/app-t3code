#!/bin/sh
# Look inside a built system disk for anything two installs must not share.
# Linux, as root:  ./check-disk.sh <system.raw>
set -eu
mnt=$(mktemp -d) loop=$(losetup -rP --show -f "$1")
trap 'umount "$mnt" 2>/dev/null; losetup -d "$loop"; rmdir "$mnt"' EXIT
# The root file system is partition 1 in Debian's images. noload: it is read-only.
mount -o ro,noload "${loop}p1" "$mnt"
for f in etc/shadow etc/machine-id etc/appliance/firewall.nft; do
	[ -f "$mnt/$f" ] || { echo "$f is missing: not an appliance disk?" >&2; exit 1; }
done
bad=0
for f in "$mnt"/var/lib/systemd/random-seed "$mnt"/var/lib/systemd/credential.secret \
	"$mnt"/etc/ssh/ssh_host_* "$mnt"/home/* "$mnt"/root/.ssh/authorized_keys; do
	[ ! -e "$f" ] || { echo "left in the image: ${f#"$mnt"}" >&2; bad=1; }
done
[ ! -s "$mnt/etc/machine-id" ] || { echo "the image has a machine ID" >&2; bad=1; }
# Debian links this one to /etc/machine-id.
if [ -f "$mnt/var/lib/dbus/machine-id" ] && [ ! -L "$mnt/var/lib/dbus/machine-id" ]; then
	echo "the image has a D-Bus machine ID" >&2; bad=1
fi
# Everything that listens is open on the NAT adapter, and SECURITY.md promises no SSH.
[ ! -e "$mnt/usr/sbin/sshd" ] || { echo "the image has an SSH server" >&2; bad=1; }
found=0; grep -E '^[^:]+:\$' "$mnt/etc/shadow" || found=$?
case $found in 1) ;; 0) echo "an account has a password" >&2; bad=1 ;; *) echo "cannot read etc/shadow" >&2; bad=1 ;; esac
[ $bad = 0 ] && echo "nothing per-install in $1"
