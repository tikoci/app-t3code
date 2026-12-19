#!/bin/sh
# Container side of #7 phase 3, tier R (raw sockets). Runs inside app-t3code
# through /container/shell; tier-r.sh uploads it and calls one subcommand at
# a time, each well under RouterOS's ~60 s reply limit, once as node and,
# where root is the question, again as root.
#
# Root gets a clean environment and a system PATH from tier-r.sh, so it
# names the payload tools by their full path ($T). Those tools live under
# /data, which node owns: root running them (and copying them, for the
# file-capability test) trusts node, which in this lab is the probe itself
# (README, tier R finding 3). Root writes only into directories it makes
# during the run, each with the run's tag in .owner; rm-owned and ospf-stop
# act only on a matching tag. The one long-lived process is root's BIRD
# (ospf-start), which ospf-stop ends through its own socket and confirms
# gone by matching its exact arguments in /proc. ospf-stop and rm-owned
# report a path pending (exit 1, so teardown keeps its entry) while a step
# for it still runs, or while its BIRD runs. Root's ospf-stop flushes every
# proto bird route left; tier-r.sh starts only after `clean` finds no BIRD
# and no such route, so on this single-actor lab those are this run's.
#
#   tier-r-ctr.sh clean  (as root: exit 1 if a BIRD runs or a proto bird route exists)
#   tier-r-ctr.sh info
#   tier-r-ctr.sh icmp <peer-ip> <host-ip>
#   tier-r-ctr.sh l2 <host-ip> <host-link-local>
#   tier-r-ctr.sh capture <tag> <dir>    (as root: a new <dir>; 32 s of the bridge's multicast)
#   tier-r-ctr.sh announce <mndp|lldp> <identity>
#   tier-r-ctr.sh dhcp
#   tier-r-ctr.sh pppoe
#   tier-r-ctr.sh syn <ip>...
#   tier-r-ctr.sh ospf-node <tag> <dir> (as node: BIRD with OSPF in a new <dir>; started, read, ospf-stop)
#   tier-r-ctr.sh ospf-start <tag> <dir> <ctr-ip>  (as root: BIRD with OSPF and kernel export, left running)
#   tier-r-ctr.sh ospf-show <dir>
#   tier-r-ctr.sh ospf-stop <tag> <dir> (ends that BIRD, if <dir> is this run's, and confirms it exited)
#   tier-r-ctr.sh caps-grant <tag> <rootfs-dir> <data-dir>  (as root: copies with file capabilities)
#   tier-r-ctr.sh caps-use <rootfs-dir> <data-dir> <host-ip> <host-link-local>  (as node)
#   tier-r-ctr.sh rm-owned <tag> <path>...
#   tier-r-ctr.sh b64 <any of the above>  (output base64-encoded, then a last line rc=<exit status>)
T=${T:-/data/.local/share/t3code-tools/bin} # overridable for local fixtures; root runs with env -i
IF=veth-app-t3code
step() { printf '\n--- %s\n' "$*"; }
# newdir <tag> <dir>: publish <dir> (0755) with the run's tag already in
# .owner: built as <dir>.new, then renamed into place, so <dir> never exists
# without its tag. Exit 3 if <dir> or <dir>.new exists. A .new left by a step
# that died halfway is swept by rm-owned.
newdir() {
	if [ -e "$2" ] || [ -L "$2" ] || ! mkdir -m 755 "$2.new" 2>/dev/null; then
		echo "$2 or $2.new exists: not this run's, left alone"
		exit 3
	fi
	# --update=none-fail: refuse an existing destination, even an empty directory
	echo "$1" >"$2.new/.owner" && mv -T --update=none-fail "$2.new" "$2" && owned "$1" "$2" || {
		echo "could not publish $2"
		exit 1
	}
}
# procs <tag> <path> <helper|bird>: pids of processes, other than the caller,
# its ancestors (ospf-node calls ospf-stop) and copies of it (its subshells),
# matched on /proc/<pid>/cmdline (BIRD's pid file is empty while it starts
# and gone before it exits):
#   helper  this script (an argument named .../tier-r-ctr.sh) with <tag> and
#           <path> as arguments: a step for <path> still in flight. Only
#           keeps an entry pending, never signalled, so a loose match is safe.
#   bird    byte for byte the argv this script starts BIRD with, either the
#           wrapper (/bin/sh <wrapper> -c <path>/b.conf -s <path>/ctl) or the
#           payload ELF it execs (<elf> -c ...), both as recorded at launch.
#           ospf-stop signals these, so nothing looser matches.
procs() {
	# $$ names the script even in a subshell, so start from awk's parent: the
	# shell running this (a subshell has its own pid, the same command line)
	me=$(awk '$1 == "PPid:" {print $2}' /proc/self/status)
	mine=$(od -An -tx1 -v "/proc/$me/cmdline" 2>/dev/null | tr -d ' \n')
	anc=" " ap=$me
	while [ -n "$ap" ] && [ "$ap" -gt 1 ]; do
		anc="$anc$ap "
		ap=$(awk '$1 == "PPid:" {print $2}' "/proc/$ap/status" 2>/dev/null)
	done
	if [ "$3" = bird ]; then
		# the ELF recorded at launch: $T/bird may point at a newer payload by now
		# the wrapper and ELF recorded at launch (launch_bird)
		w= e=
		[ -f "$2/wrapper" ] && [ ! -L "$2/wrapper" ] && w=$(cat "$2/wrapper")
		[ -f "$2/elf" ] && [ ! -L "$2/elf" ] && e=$(cat "$2/elf")
		[ -n "$w" ] || w=$(readlink -f "$T/bird")
		[ -n "$e" ] || e=$(payload_elf bird)
		w1=$(printf '/bin/sh\0%s\0-c\0%s\0-s\0%s\0' "$w" "$2/b.conf" "$2/ctl" | od -An -tx1 -v | tr -d ' \n')
		w2=$(printf '%s\0-c\0%s\0-s\0%s\0' "$e" "$2/b.conf" "$2/ctl" | od -An -tx1 -v | tr -d ' \n')
	fi
	for pd in /proc/[0-9]*; do
		case "$anc" in *" ${pd#/proc/} "*) continue ;; esac
		x=$({ od -An -tx1 -v "$pd/cmdline"; } 2>/dev/null | tr -d ' \n')
		[ -n "$x" ] || continue # gone meanwhile, or a kernel thread
		# this call's own subshells and not-yet-exec'd children
		[ "$x" = "$mine" ] && continue
		if [ "$3" = bird ]; then
			[ "$x" = "$w1" ] || [ "$x" = "$w2" ] || continue
		else
			{ tr '\0' '\n' <"$pd/cmdline"; } 2>/dev/null | awk -v t="$1" -v d="$2" '
				{ n = split($0, b, "/"); if (b[n] == "tier-r-ctr.sh") h = 1
				  if ($0 == t) ht = 1; if ($0 == d) hd = 1 }
				END { exit !(h && ht && hd) }' || continue
		fi
		echo "${pd#/proc/}"
	done
}
# settled <tag> <path>: 0 unless a step for <path> still runs (then 1:
# pending, keep the journal entry). tier-r.sh also waits out a container
# call whose reply it lost before it tears down.
settled() {
	if [ -n "$(procs "$1" "$2" helper)" ]; then
		echo "a step for $2 is still running: kept for a later teardown"
		return 1
	fi
}
# sweep_new <tag> <path>: remove <path>.new, the staging directory of a
# newdir (or of the helper upload) that died before its rename, only if it
# is positively this run's (tagged) and holds nothing but .owner and the
# helper copy, and no link; or if it is empty and its name carries the tag
# (an interrupted rm_tagged). Anything else stays, named in the output.
# Exit 1 if it can't be inspected.
sweep_new() {
	n=$2.new
	[ -e "$n" ] || [ -L "$n" ] || return 0
	if tagged "$1" "$n"; then
		extra=$(find "$n" -mindepth 1 \( -type l -o ! \( -name .owner -o -name tier-r-ctr.sh \) \) -print -quit) || {
			echo "could not inspect $n"
			return 1
		}
		if [ -z "$extra" ]; then
			rm_tagged "$n" && echo "removed $n (unpublished)"
			return
		fi
	elif empty_tagname "$1" "$n"; then
		rmdir "$n" && echo "removed $n (unpublished, empty)"
		return
	fi
	echo "$n is not this run's unpublished directory: left alone"
}
# rm_tagged <dir>: contents first, .owner last, then the directory, so an
# interrupted removal stays recognisable until only an empty directory is left
rm_tagged() {
	find "$1" -mindepth 1 ! -path "$1/.owner" -delete && rm -f "$1/.owner" && rmdir "$1"
}
# empty_tagname <tag> <dir>: an empty directory (not a link) whose name
# carries the tag: what an interrupted rm_tagged leaves last
empty_tagname() {
	[ -d "$2" ] && [ ! -L "$2" ] && case ${2##*/} in *"$1"*) true ;; *) false ;; esac && [ -z "$(ls -A "$2")" ]
}
# routes_gone: BIRD's kernel routes (proto bird) are gone from the
# container's table; root flushes any left (BIRD killed before it could)
routes_gone() {
	r=$(ip route show proto bird) || {
		echo "kernel routes: could not read"
		return 1
	}
	if [ -n "$r" ] && [ "$(id -u)" = 0 ]; then
		ip route flush proto bird && r=$(ip route show proto bird) || return 1
	fi
	n=$(printf '%s' "$r" | grep -c .)
	echo "kernel routes left: $n"
	[ "$n" = 0 ]
}
# tagged <tag> <dir>: <dir> is a directory (not a link) whose .owner is a
# regular file (not a link or FIFO) holding <tag>
tagged() { [ -d "$2" ] && [ ! -L "$2" ] && [ -f "$2/.owner" ] && [ ! -L "$2/.owner" ] && [ "$(cat "$2/.owner")" = "$1" ]; }
owned() { tagged "$1" "$2"; }
# payload_elf <tool>: the ELF a payload wrapper in $T runs (wrappers exec "$p/root/...")
payload_elf() {
	w=$(readlink -f "$T/$1") || return 1
	wrapper_elf "$w"
}
# wrapper_elf <wrapper>: the ELF that one resolved payload wrapper execs
wrapper_elf() {
	p=${1%/bin/*}
	e=$(sed -n 's|^exec "\$p\(/root/[^"]*\)".*|\1|p' "$1")
	[ -n "$e" ] && [ -f "$p$e" ] && echo "$p$e"
}
# launch_bird <dir>: resolve the bird wrapper once (the background installer
# may activate a new payload at any time), record it and its ELF in <dir>,
# and launch that same wrapper: what ospf-stop matches is what ran
launch_bird() {
	w=$(readlink -f "$T/bird") && e=$(wrapper_elf "$w") || exit 1
	printf '%s\n' "$w" >"$1/wrapper" && printf '%s\n' "$e" >"$1/elf" || exit 1
	"$w" -c "$1/b.conf" -s "$1/ctl"
}
# python3 helpers (stdlib only): one LLDP frame or MNDP datagram, or a PPPoE PADI
announce_py='
import socket, struct, sys
IF = "veth-app-t3code"
kind, ident = sys.argv[1], sys.argv[2].encode()
mac = bytes.fromhex(open(f"/sys/class/net/{IF}/address").read().strip().replace(":", ""))
ip = socket.inet_aton(sys.argv[3])
if kind == "lldp":  # raw AF_PACKET: needs CAP_NET_RAW
    def tlv(t, v): return struct.pack("!H", (t << 9) | len(v)) + v
    body = (tlv(1, b"\x04" + mac) + tlv(2, b"\x05" + IF.encode()) + tlv(3, struct.pack("!H", 120))
            + tlv(5, ident) + tlv(6, b"app-t3code tier R probe")
            + tlv(8, b"\x05\x01" + ip + b"\x02" + struct.pack("!I", 2) + b"\x00") + tlv(0, b""))
    s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW)
    s.bind((IF, 0))
    n = s.send(bytes.fromhex("0180c200000e") + mac + b"\x88\xcc" + body)
else:  # MNDP: a UDP broadcast to 5678, no privilege
    def tlv(t, v): return struct.pack("!HH", t, len(v)) + v
    body = (b"\x00\x00\x00\x01" + tlv(1, mac) + tlv(5, ident) + tlv(7, b"tier-r")
            + tlv(8, b"Linux") + tlv(16, IF.encode()) + tlv(17, ip))
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    n = s.sendto(body, ("255.255.255.255", 5678))
print(kind, "sent", n, "bytes")
'
padi_py='
import socket, struct, time
IF = "veth-app-t3code"
mac = bytes.fromhex(open(f"/sys/class/net/{IF}/address").read().strip().replace(":", ""))
s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.htons(0x8863))
s.bind((IF, 0x8863))
tags = struct.pack("!HH", 0x0101, 0) + struct.pack("!HH", 0x0103, 4) + b"lab7"
s.send(b"\xff" * 6 + mac + b"\x88\x63" + struct.pack("!BBHH", 0x11, 0x09, 0, len(tags)) + tags)
print("PADI sent")
s.settimeout(1)
end = time.time() + 3
while time.time() < end:
    try:
        f = s.recv(1514)
    except socket.timeout:
        continue
    if f[14:16] != b"\x11\x07":
        continue
    n = struct.unpack("!H", f[18:20])[0]
    p, out = f[20:20 + n], {"from": f[6:12].hex(":")}
    while len(p) >= 4:
        t, l = struct.unpack("!HH", p[:4])
        v, p = p[4:4 + l], p[4 + l:]
        k = {0x0101: "service", 0x0102: "ac-name"}.get(t)
        if k:
            out.setdefault(k, []).append(v.decode(errors="replace"))
    print("PADO", out)
'

case "$1" in
b64)
	shift
	o=$(sh "$0" "$@" 2>&1)
	rc=$?
	{
		[ -n "$o" ] && printf '%s\n' "$o"
		echo "rc=$rc"
	} | base64
	;;
info)
	step "who and what"
	id
	grep -E '^(CapEff|CapBnd|NoNewPrivs)' /proc/self/status | tr '\t' ' '
	printf 'ping_group_range=%s\n' "$(tr '\t' ' ' </proc/sys/net/ipv4/ping_group_range)"
	for b in ping traceroute mtr mtr-packet setcap getcap python3; do
		printf '%-11s %s\n' "$b" "$(command -v "$b" || echo MISSING)"
	done
	for b in tcpdump tshark arping arp-scan ndisc6 nmap bird birdc; do
		printf '%-11s %s\n' "$b" "$([ -x "$T/$b" ] && echo "$T/$b" || echo MISSING)"
	done
	getcap /usr/bin/mtr-packet /usr/bin/ping
	"$T/bird" --version 2>&1 | head -1
	"$T/nmap" --version 2>&1 | head -1
	step "mounts: / and /data"
	awk '$2 == "/" || $2 == "/data" {print $2, $3, $4}' /proc/mounts
	step "this script: root's copy, in a directory root made, hash checked by tier-r.sh"
	ls -lnd "$(dirname "$0")" "$0"
	;;
icmp)
	peer=$2 host=$3
	step "ping the peer (iputils, as $(id -un))"
	ping -c2 -W2 "$peer" 2>&1 | tail -2
	step "traceroute -I (ICMP) to the peer"
	traceroute -n -I -q1 -w1 "$peer" 2>&1 | tail -3
	step "traceroute -T (TCP SYN) to the peer's 80"
	traceroute -n -T -p 80 -q1 -w1 "$peer" 2>&1 | tail -3
	step "mtr to the peer (mtr-packet has cap_net_raw=ep)"
	mtr -n -r -c2 "$peer" 2>&1 | tail -3
	step "ping the host"
	ping -c1 -W2 "$host" 2>&1 | tail -1
	;;
l2)
	host=$2 ll=$3
	step "arping the host"
	"$T/arping" -c2 -w3 -i "$IF" "$host" 2>&1 | tail -3
	step "arp-scan the app bridge (172.18.0.0/29)"
	"$T/arp-scan" -I "$IF" -q -t 300 -r 1 172.18.0.0/29 2>&1 | grep -E '^172|packets|ERROR|ermission|privilege' | head -4
	step "ndisc6 the host's link-local address"
	"$T/ndisc6" -1 -r1 -w1000 "$ll" "$IF" 2>&1 | tail -2
	;;
capture)
	# as root: 32 s of the app bridge's multicast (the host announces every 30 s)
	newdir "$2" "$3"
	step "tcpdump -i $IF (as $(id -un)): multicast and broadcast, 32 s"
	timeout 32 "$T/tcpdump" -Z root -ni "$IF" -w "$3/disc.pcap" 'ether multicast and not ip6' 2>&1 | tail -2
	step "what the host announced (tshark -r)"
	"$T/tshark" -r "$3/disc.pcap" -T fields -e frame.protocols -e eth.src -e eth.dst 2>/dev/null | sort | uniq -c
	"$T/tshark" -r "$3/disc.pcap" -Y lldp -T fields -e lldp.tlv.system.name -e lldp.port.id 2>/dev/null | head -1
	"$T/tshark" -r "$3/disc.pcap" -Y cdp -T fields -e cdp.deviceid -e cdp.platform 2>/dev/null | head -1
	;;
announce)
	step "$2 announcement as $(id -un), identity $3"
	python3 -c "$announce_py" "$2" "$3" 172.18.0.2 2>&1 | tail -1
	;;
dhcp)
	step "nmap --script broadcast-dhcp-discover (as $(id -un))"
	"$T/nmap" -e "$IF" --script broadcast-dhcp-discover 2>&1 |
		grep -v -E '^(Starting|Nmap done|WARNING: No targets|$)' | head -12
	;;
pppoe)
	step "PPPoE PADI from python3 (as $(id -un))"
	python3 -c "$padi_py" 2>&1 | tail -3
	step "nmap --script broadcast-pppoe-discover"
	"$T/nmap" -d -e "$IF" --script broadcast-pppoe-discover 2>&1 |
		grep -E 'broadcast-pppoe-discover|pppoe.lua:[0-9]+: bad|privileges' | head -3
	;;
syn)
	shift
	for ip in "$@"; do
		step "nmap -sS $ip (as $(id -un))"
		"$T/nmap" -n -sS -p 22,80,179,8728 "$ip" 2>&1 | grep -E '/tcp|requires|QUITTING' | head -5
	done
	;;
ospf-node)
	# as node: BIRD starts, but its OSPF socket is refused
	newdir "$2" "$3"
	cat >"$3/b.conf" <<EOF
router id 172.18.0.2;
log "$3/bird.log" all;
protocol device {}
protocol ospf v2 o7 { ipv4 { import all; export none; }; area 0 { interface "$IF" { type broadcast; }; }; }
EOF
	step "BIRD with OSPF on $IF (as $(id -un))"
	launch_bird "$3"
	echo "bird exit $?"
	sleep 2
	"$T/birdc" -s "$3/ctl" show protocols 2>&1 | grep o7
	grep -E 'ERR|o7' "$3/bird.log" | cut -d' ' -f3-
	sh "$0" ospf-stop "$2" "$3"
	;;
ospf-start)
	# as root: OSPF with the host, and the OSPF routes exported to the
	# container's kernel table (needs CAP_NET_ADMIN); BIRD removes them at exit
	newdir "$2" "$3"
	cat >"$3/b.conf" <<EOF
router id $4;
log "$3/bird.log" all;
protocol device {}
protocol static s7 { ipv4; route 10.88.88.0/24 blackhole; }
protocol kernel k7 { ipv4 { import none; export where proto = "o7"; }; }
protocol ospf v2 o7 {
  ipv4 { import all; export where proto = "s7"; };
  area 0 { interface "$IF" { type broadcast; }; };
}
EOF
	step "BIRD with OSPF on $IF and kernel export (as $(id -un))"
	launch_bird "$3"
	echo "bird exit $?"
	sleep 2
	"$T/birdc" -s "$3/ctl" show protocols 2>&1 | grep -E 'o7|k7'
	;;
ospf-show)
	step "BIRD: OSPF neighbours and routes"
	"$T/birdc" -s "$2/ctl" show ospf neighbors 2>&1 | grep -v -E '^(BIRD|o7:|Router ID)'
	"$T/birdc" -s "$2/ctl" show route 2>&1 | grep -v '^BIRD'
	step "the container's kernel table (proto bird)"
	ip route show proto bird
	;;
ospf-stop)
	# ospf-stop <tag> <dir>: end the BIRD started in <dir> (as the user who
	# started it) and confirm it is gone; exit 1 while it isn't, or while its
	# start is still in flight
	settled "$2" "$3" || exit 1
	# absent, owned, or the empty tag-named directory an interrupted
	# rm-owned leaves: all still get the BIRD and route checks below
	if [ -e "$3" ] && ! owned "$2" "$3" && ! empty_tagname "$2" "$3"; then
		echo "$3 is not this run's ($2): left alone"
		exit 0
	fi
	[ -n "$(procs "$2" "$3" bird)" ] || {
		echo "no BIRD running from $3"
		routes_gone
		exit
	}
	"$T/birdc" -s "$3/ctl" down >/dev/null 2>&1
	i=0
	while [ -n "$(procs "$2" "$3" bird)" ] && [ "$i" -lt 8 ]; do
		sleep 1
		i=$((i + 1))
	done
	bp=$(procs "$2" "$3" bird)
	if [ -n "$bp" ]; then
		# shellcheck disable=SC2086 # one pid per word
		kill -TERM $bp 2>/dev/null
		sleep 2
	fi
	bp=$(procs "$2" "$3" bird)
	if [ -n "$bp" ]; then
		echo "STILL RUNNING: bird ($(echo $bp))"
		exit 1
	fi
	printf 'bird stopped; '
	routes_gone
	;;
caps-grant)
	# as root: copies of image and payload tools with file capabilities, on
	# the root filesystem (overlay) and on /data (ext4, nosuid)
	tag=$2 rd=$3 dd=$4
	newdir "$tag" "$rd"
	newdir "$tag" "$dd"
	step "copies with file capabilities (as $(id -un))"
	for d in "$rd" "$dd"; do
		cp /usr/bin/ping "$d/ping" && setcap cap_net_raw+ep "$d/ping"
	done
	for t in tcpdump arp-scan ndisc6 arping; do
		e=$(payload_elf "$t") || {
			echo "$t: no payload ELF found"
			continue
		}
		cp "$e" "$rd/$t" && setcap cap_net_raw,cap_net_admin+ep "$rd/$t"
	done
	getcap "$rd"/* "$dd"/* | sed "s|$rd|<rootfs>|; s|$dd|<data>|"
	step "libraries the image lacks (they come from the payload through LD_LIBRARY_PATH)"
	for t in tcpdump arp-scan ndisc6 arping; do
		[ -f "$rd/$t" ] && printf '%-9s %s\n' "$t" "$(ldd "$rd/$t" 2>/dev/null | awk '/not found/ {printf "%s ", $1}')"
	done
	;;
caps-use)
	# as node: the copies root made
	rd=$2 dd=$3 host=$4 ll=$5
	step "as $(id -un): the capability set is unchanged"
	grep CapEff /proc/self/status | tr '\t' ' '
	step "ping, rootfs copy"
	"$rd/ping" -c1 -W2 "$host" 2>&1 | tail -1
	step "ping, /data copy (nosuid)"
	"$dd/ping" -c1 -W2 "$host" 2>&1 | tail -1
	# a capability makes the exec secure, so the loader ignores
	# LD_LIBRARY_PATH: a tool whose libraries are only in the payload fails
	lib=$(dirname "$(dirname "$(payload_elf arping)")")/lib/x86_64-linux-gnu
	step "tcpdump, rootfs copy (5 s)"
	timeout 5 "$rd/tcpdump" -ni "$IF" -c1 arp 2>&1 | tail -2
	step "arp-scan, rootfs copy"
	"$rd/arp-scan" -I "$IF" -q -t 300 -r 1 "$host" 2>&1 | grep -E '^172|ERROR|ermission|privilege' | head -2
	step "ndisc6, rootfs copy"
	"$rd/ndisc6" -1 -r1 -w1000 "$ll" "$IF" 2>&1 | tail -2
	step "arping, rootfs copy, with LD_LIBRARY_PATH set to its payload's libraries"
	LD_LIBRARY_PATH=$lib "$rd/arping" -c1 -w2 -i "$IF" "$host" 2>&1 | tail -1
	;;
clean)
	r=$(ip route show proto bird) || {
		echo "kernel routes: could not read"
		exit 1
	}
	if [ -n "$r" ]; then
		echo "the container already has proto bird routes:"
		echo "$r"
		exit 1
	fi
	for c in /proc/[0-9]*/comm; do
		[ "$(cat "$c" 2>/dev/null)" = bird ] || continue
		p=${c%/comm}
		echo "a BIRD is already running (pid ${p#/proc/})"
		exit 1
	done
	echo "no BIRD running and no proto bird routes"
	;;
rm-owned)
	# rm-owned <tag> <path>...: a directory goes if its .owner is <tag>; a
	# plain file (the raw upload) if its name contains <tag>. Anything else,
	# symlinks included, is left alone. Exit 1 if a removal fails, or while
	# a path isn't settled or its BIRD still runs (the entry stays journalled).
	tag=$2
	shift 2
	for f in "$@"; do
		settled "$tag" "$f" || exit 1
		sweep_new "$tag" "$f" || exit 1
		if [ ! -e "$f" ] && [ ! -L "$f" ]; then
			echo "absent: $f"
		elif owned "$tag" "$f" && [ -n "$(procs "$tag" "$f" bird)" ]; then
			echo "BIRD still running from $f: not removing it"
			exit 1
		elif owned "$tag" "$f"; then
			rm_tagged "$f" && echo "removed $f" || exit 1
		elif empty_tagname "$tag" "$f"; then
			# empty, named with the tag: what an interrupted removal leaves last
			rmdir "$f" && echo "removed $f (empty)" || exit 1
		elif [ -f "$f" ] && [ ! -L "$f" ] && case ${f##*/} in *"$tag"*) true ;; *) false ;; esac; then
			rm -f "$f" && echo "removed $f" || exit 1
		else
			echo "not this run's ($tag): left alone: $f"
		fi
	done
	;;
*)
	sed -n '2,37p' "$0"
	exit 2
	;;
esac
