#!/bin/bash
# Runs once, as root, inside the image being built (see build.sh).
set -euo pipefail
# build.sh may name an exact digest; the Quadlet unit runs it under this tag.
tag=ghcr.io/tikoci/app-t3code:0.1
image=$(cat /run/seed/image)
export DEBIAN_FRONTEND=noninteractive

apt-get update -q
apt-get install -qy --no-install-recommends podman nftables systemd-resolved qemu-guest-agent \
	iproute2 iputils-ping tcpdump curl
apt-get purge -qy openssh-server unattended-upgrades netplan.io || true

# --no-same-owner: the files come from a build host's checkout.
tar -C / --no-same-owner --no-overwrite-dir -xf /run/seed/rootfs.tar
chmod 755 /usr/local/bin/* /usr/local/sbin/*
# The console greeting replaces Debian's login text.
: > /etc/motd
rm -f /etc/update-motd.d/*

# Fail the build, not the first boot, when Podman cannot read the unit.
/usr/lib/systemd/system-generators/podman-system-generator --dryrun >/dev/null
podman pull -q "$image"
[ "$image" = "$tag" ] || podman tag "$image" "$tag"
podman image exists "$tag"
# Codex takes the agent note inside its config, so let the image's own script write that.
podman run --rm --network none --user root --entrypoint bun -e HOME=/tmp \
	-v /run/seed/install-agent-note.ts:/tmp/install-agent-note.ts:ro -v /usr/local/share/appliance/agent:/vm \
	"$tag" --no-install /tmp/install-agent-note.ts --root /vm
test -s /usr/local/share/appliance/agent/etc/codex/config.toml
echo t3code > /etc/hostname
sed -i 's/^127\.0\.1\.1.*/127.0.1.1 t3code/' /etc/hosts
systemctl enable systemd-networkd systemd-resolved appliance-slots appliance-firewall appliance-data appliance-lan
systemctl enable qemu-guest-agent || true
systemctl disable ssh 2>/dev/null || true

# Hand over from cloud-init to the appliance's own units, and leave nothing in
# the image that two installs must not share.
# The seed service writes a new seed at shutdown, so stop it first.
systemctl stop systemd-random-seed
touch /etc/cloud/cloud-init.disabled
rm -rf /etc/netplan /run/systemd/network/* /var/lib/cloud /root/.ssh /etc/ssh/ssh_host_* /var/lib/systemd/random-seed
: > /etc/machine-id
passwd -l root
# Debian's cloud user has sudo; the appliance has no login user.
userdel --force --remove debian
if id debian 2>/dev/null; then exit 1; fi
apt-get autoremove -qy --purge; apt-get clean
rm -rf /var/lib/apt/lists/* /var/log/journal/*
podman image ls
df -h /
fstrim -av
sync
printf '\nAPPLIANCE-BUILD-OK\n'
