#!/bin/sh
# Container capability probe for #7: what a process in a RouterOS container
# can do, printed as one JSON object on stdout.
#
# Plain POSIX sh with only coreutils/BusyBox-level tools, so the same probe
# runs in a bare Alpine and in app-t3code. Comparing the two runs separates
# RouterOS behavior from image behavior. Optional tools (iproute2 `ip`,
# `nft`) are used when present, and the JSON records which `ip` ran.
# Read-only, apart from the tests below, which clean up after themselves:
# creating and deleting one link per type, a tmpfs mount in a temp dir, and
# a short-lived listener (only its own child is stopped).
#
# Usage: sh probe.sh [label] > result.json
set -u

label=${1:-}
tmp=$(mktemp -d 2>/dev/null || echo /tmp/probe.$$)
mkdir -p "$tmp"
trap 'rm -rf "$tmp"' EXIT

# JSON string from stdin: escape backslash, quote, tab; drop other control
# characters; join lines with \n.
jstr() {
	printf '"'
	tr -d '\000-\010\013-\037' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/	/\\t/g' | awk 'NR>1{printf "\\n"} {printf "%s", $0}'
	printf '"'
}
js() { printf '%s' "$1" | jstr; }
# A file's first line, or null when unreadable.
first() { if [ -r "$1" ]; then head -n 1 "$1" | jstr; else printf null; fi; }
field() { # field <file> <name>: the value of "Name:\tvalue" in a /proc status file
	v=$(sed -n "s/^$2:[[:space:]]*//p" "$1" 2>/dev/null | head -n 1)
	if [ -n "$v" ]; then js "$v"; else printf null; fi
}
# Run a command; record exit status and the first lines of its output.
try() { # try <name> <command...>
	name=$1; shift
	"$@" >"$tmp/out" 2>&1
	rc=$?
	printf '%s{"name":%s,"cmd":%s,"rc":%s,"out":%s}' "$sep" "$(js "$name")" "$(js "$*")" "$rc" "$(head -n 3 "$tmp/out" | jstr)"
	sep=,
}

printf '{"probe":"routeros-container-lab/probe.sh","version":2'
printf ',"label":%s' "$(js "$label")"
printf ',"date":%s' "$(date -u +%Y-%m-%dT%H:%M:%SZ | jstr)"

# Who and where
printf ',"id":%s' "$(id 2>&1 | jstr)"
printf ',"uid":%s' "$(id -u)"
printf ',"kernel":%s' "$(uname -r | jstr)"
printf ',"machine":%s' "$(uname -m | jstr)"
printf ',"os":%s' "$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release 2>/dev/null | tr -d '"' | jstr)"
printf ',"hostname":%s' "$(hostname 2>/dev/null | jstr)"

# Process security state, for this process and PID 1
for who in self 1; do
	f=/proc/$who/status
	printf ',"status_%s":{' "$who"
	s=
	for k in Uid Gid CapInh CapPrm CapEff CapBnd CapAmb NoNewPrivs Seccomp Seccomp_filters; do
		printf '%s"%s":%s' "$s" "$k" "$(field "$f" "$k")"
		s=,
	done
	printf '}'
done

# Namespace-scoped sysctls that decide unprivileged networking
printf ',"sysctl":{'
s=
for k in net/ipv4/ping_group_range net/ipv4/ip_unprivileged_port_start net/ipv4/ip_forward net/ipv6/conf/all/forwarding net/core/bpf_jit_enable kernel/unprivileged_userns_clone user/max_user_namespaces kernel/unprivileged_bpf_disabled; do
	printf '%s"%s":%s' "$s" "$(echo "$k" | tr / .)" "$(first "/proc/sys/$k")"
	s=,
done
printf '}'

# Devices
printf ',"dev_count":%s' "$(find /dev 2>/dev/null | wc -l | tr -d ' ')"
printf ',"dev":{'
s=
for d in net/tun ppp kvm fuse vhost-net vhost-vsock loop-control mem kmsg ttyS0 ttyUSB0 ttyACM0 bus/usb; do
	if [ -e "/dev/$d" ]; then v=$(ls -ld "/dev/$d" 2>/dev/null | awk '{print $1}'); else v=; fi
	if [ -n "$v" ]; then printf '%s"%s":%s' "$s" "$d" "$(js "$v")"; else printf '%s"%s":null' "$s" "$d"; fi
	s=,
done
printf '}'
printf ',"dev_list":%s' "$(ls /dev 2>/dev/null | tr '\n' ' ' | jstr)"

# Mounts and cgroups
printf ',"mounts":%s' "$(awk '$2=="/" || $2=="/proc" || $2=="/sys" || $2=="/dev" || $2 ~ /^\/sys\/fs\/cgroup/ || $2=="/data" {print $1, $2, $3, $4}' /proc/mounts 2>/dev/null | jstr)"
printf ',"cgroup":%s' "$(cat /proc/self/cgroup 2>/dev/null | jstr)"
printf ',"cgroup_controllers":%s' "$(first /sys/fs/cgroup/cgroup.controllers)"
if [ -w /sys/fs/cgroup ]; then w=true; else w=false; fi
printf ',"cgroup_writable":%s' "$w"

# Kernel modules visible from the container (the host's list)
printf ',"modules":%s' "$(awk '{print $1}' /proc/modules 2>/dev/null | sort | tr '\n' ' ' | jstr)"
printf ',"filesystems":%s' "$(awk '{print $NF}' /proc/filesystems 2>/dev/null | sort -u | tr '\n' ' ' | jstr)"

# Network view
printf ',"interfaces":%s' "$(ls /sys/class/net 2>/dev/null | tr '\n' ' ' | jstr)"
ipbin=$(command -v ip 2>/dev/null)
if [ -n "$ipbin" ] && ip -V 2>&1 | grep -q iproute2; then ipkind=iproute2; elif [ -n "$ipbin" ]; then ipkind=busybox; else ipkind=none; fi
printf ',"ip_kind":%s' "$(js "$ipkind")"
printf ',"routes":%s' "$(ip route 2>&1 | jstr)"

# Functional tests: each records rc and the first lines of output
printf ',"tests":['
sep=
if [ "$ipkind" != none ]; then
	for t in dummy wireguard vxlan gre bridge veth macvlan ipvlan; do
		case $t in
		vxlan) args="type vxlan id 42 dstport 4789 local 127.0.0.1" ;;
		gre) args="type gre remote 192.0.2.1 local 127.0.0.1" ;;
		veth) args="type veth peer name probe-v1" ;;
		macvlan | ipvlan) dev=; for n in /sys/class/net/*; do [ "${n##*/}" = lo ] || { dev=${n##*/}; break; }; done; args="link ${dev:-eth0} type $t" ;;
		*) args="type $t" ;;
		esac
		# shellcheck disable=SC2086 # args holds several words on purpose
		try "link-$t" ip link add probe-$t $args
		ip link del "probe-$t" >/dev/null 2>&1
	done
	try tuntap ip tuntap add mode tun name probe-tun
	ip tuntap del mode tun name probe-tun >/dev/null 2>&1
	try addr-add ip addr add 192.0.2.254/32 dev lo
	ip addr del 192.0.2.254/32 dev lo >/dev/null 2>&1
	try xfrm-read ip xfrm state
fi
try ping-loopback ping -c 1 -W 2 127.0.0.1
try mount-tmpfs mount -t tmpfs probe "$tmp"
umount "$tmp" >/dev/null 2>&1
if command -v nft >/dev/null 2>&1; then try nft-list nft list ruleset; fi
if command -v unshare >/dev/null 2>&1; then
	try unshare-user unshare -U true
	try unshare-net unshare -n true
	# Rootless: a user namespace mapped to root plus a private network
	# namespace. If this works, a non-root user can build throwaway links
	# (not connected to the container's own network) without capabilities.
	if [ "$ipkind" = iproute2 ]; then
		try userns-veth unshare -U -r -n sh -c 'ip link add probe-a type veth peer name probe-b && ip link set probe-a up && ip -br link'
		try userns-tun unshare -U -r -n ip tuntap add mode tun name probe-tun
	fi
fi
# KVM: the device node, then a real open through QEMU when it's installed.
if [ -e /dev/kvm ]; then
	if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then r=0; else r=1; fi
	printf '%s{"name":"kvm-access","cmd":"test -r -w /dev/kvm","rc":%s,"out":""}' "$sep" "$r"
	sep=,
	if command -v qemu-system-x86_64 >/dev/null 2>&1; then
		try kvm-qemu sh -c 'echo quit | timeout 20 qemu-system-x86_64 -accel kvm -M pc -S -display none -nodefaults -monitor stdio'
	fi
fi
# A listener on a low port (0 < 1024). Success means a socket in LISTEN on
# port 80 (state 0A, port 0050 in /proc/net/tcp*), not just a quiet nc.
listening80() { cat /proc/net/tcp /proc/net/tcp6 2>/dev/null | awk '$2 ~ /:0050$/ && $4 == "0A" {f=1} END {exit !f}'; }
if command -v nc >/dev/null 2>&1; then
	if listening80; then
		r=2; echo "port 80 already in LISTEN before the test" >"$tmp/nc80"
	else
		nc -l -p 80 </dev/null >/dev/null 2>"$tmp/nc80" &
		ncpid=$!
		sleep 1
		if listening80; then r=0; else r=1; fi
		kill "$ncpid" >/dev/null 2>&1
		wait "$ncpid" 2>/dev/null
	fi
	printf '%s{"name":"listen-80","cmd":"nc -l -p 80 (checked in /proc/net/tcp)","rc":%s,"out":%s}' "$sep" "$r" "$(head -n 2 "$tmp/nc80" | jstr)"
	sep=,
fi
printf ']'
printf '}\n'
