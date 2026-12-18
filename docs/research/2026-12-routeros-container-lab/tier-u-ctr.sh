#!/bin/sh
# Container side of #7 phase 3, tier U (user-space protocols). Runs inside
# app-t3code through /container/shell; tier-u.sh uploads it and calls one
# subcommand at a time, each well under RouterOS's ~60 s reply limit.
# As node, everything it starts writes under /tmp/lab, records its process
# group in /tmp/lab/pids, and is stopped by `stop` (as node), which touches
# nothing else. Root runs only the steps that need it (tier-u.sh starts it
# with a clean environment and a system PATH), on paths tier-u.sh names,
# never on anything node could have planted. Every directory a run makes
# holds a .owner file with the run's tag; stop and rm-owned act only on a
# directory whose .owner matches, and leave anything else alone.
#
#   tier-u-ctr.sh info
#   tier-u-ctr.sh mkdir-pw <tag> <dir> (as node: a 0700 directory for the uploaded password file)
#   tier-u-ctr.sh start <tag> <peer-link-ip> <host-app-ip> <ctr-ip>   (exit 3: /tmp/lab exists)
#   tier-u-ctr.sh broker
#   tier-u-ctr.sh snmp-dns <peer-link-ip>
#   tier-u-ctr.sh radius <peer-link-ip>
#   tier-u-ctr.sh btest-client <peer-link-ip>
#   tier-u-ctr.sh discover
#   tier-u-ctr.sh api <target> <pw-file> <via>...
#   tier-u-ctr.sh mqtt-pub <tag>
#   tier-u-ctr.sh collect
#   tier-u-ctr.sh trap-start           (as node: binding UDP 162 fails)
#   tier-u-ctr.sh trap-start <tag> <dir>   (as root: a new 0755 <dir> for its files, exit 3 if it
#                                       exists; the listener stops after 30 s)
#   tier-u-ctr.sh trap-read <dir>      (as node: decodes into /tmp/lab)
#   tier-u-ctr.sh stop <tag>           (as node: stops the listeners, removes /tmp/lab)
#   tier-u-ctr.sh rm-owned <tag> <path>... (removes each path if this run made it, see below)
#   tier-u-ctr.sh b64 <any of the above>   (output base64-encoded, then a last line rc=<exit status>)
L=/tmp/lab
step() { printf '\n--- %s\n' "$*"; }
# bg <name> <cmd...>: start detached in its own session, log to $L/<name>.log,
# and record "<name> <pid>" (the pid is also the process group) in $L/pids.
bg() {
	n=$1
	shift
	setsid "$@" </dev/null >"$L/$n.log" 2>&1 &
	echo "$n $!" >>"$L/pids"
}
pid_of() { awk -v n="$1" '$1 == n { p = $2 } END { print p }' "$L/pids" 2>/dev/null; }
# signal <TERM|INT> <name>: signal that listener's process group. pkill -g,
# because dash's kill builtin takes no negative pid (no process groups).
signal() {
	p=$(pid_of "$2")
	[ -n "$p" ] && pkill -"$1" -g "$p"
}
port_open() { # port_open tcp|udp <hex port>
	grep -q ":$2 " "/proc/net/$1" "/proc/net/${1}6" 2>/dev/null
}
wait_port() { # wait_port tcp|udp <hex port> <seconds>
	i=0
	while [ "$i" -lt "$3" ]; do
		port_open "$1" "$2" && return 0
		sleep 1
		i=$((i + 1))
	done
	return 1
}

case "$1" in
b64) # b64 <subcommand> [args]: the same, base64-encoded, and its exit status
	# as the last line (tier-u.sh decodes it and returns that status)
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
	printf 'ip_unprivileged_port_start=%s ping_group_range=%s\n' \
		"$(cat /proc/sys/net/ipv4/ip_unprivileged_port_start)" \
		"$(tr '\t' ' ' </proc/sys/net/ipv4/ping_group_range)"
	grep CapEff /proc/self/status
	for b in centrs snmpget snmpwalk radtest radclient dig socat nfcapd nfdump tshark \
		bird birdc mosquitto_pub mosquitto_sub uvx python3 text2pcap od; do
		printf '%-14s %s\n' "$b" "$(command -v "$b" || echo MISSING)"
	done
	printf 'centrs %s\n' "$(centrs --help 2>&1 | head -1 | cut -d: -f1)"
	bird --version 2>&1 | head -1
	tshark --version 2>&1 | head -1
	nfcapd -V 2>&1 | head -1
	step "this script: root's copy, in a directory root made, hash checked by tier-u.sh"
	ls -lnd "$(dirname "$0")" "$0"
	step "udpdump run directly, not through the tshark wrapper"
	ud=$(ls /data/.local/share/t3code-tools/groups/capture/*/root/usr/lib/*/wireshark/extcap/udpdump 2>/dev/null | head -1)
	echo "$ud" | sed 's|groups/capture/[^/]*/|groups/capture/<id>/|'
	"$ud" --extcap-interfaces 2>&1 | head -2
	step "udpdump through the wrapper (tshark -D)"
	tshark -D 2>&1 | grep -i udpdump
	;;
mkdir-pw)
	# RouterOS writes an upload as root:root 0666 (README, finding 7); inside
	# this directory only node and root can reach it.
	mkdir -m 700 "$3" || exit 1
	echo "$2" >"$3/.owner" || {
		rmdir "$3"
		exit 1
	}
	ls -lnd "$3" | awk '{print $1, $3, $4}'
	;;
start)
	tag=$2 peer=$3 host=$4 ctr=$5
	mkdir "$L" 2>/dev/null || {
		echo "$L exists: another lab's, left alone"
		exit 3
	}
	echo "$tag" >"$L/.owner" || {
		rmdir "$L"
		exit 1
	}
	# the kernel's boot id: after a restart, the recorded process groups
	# are someone else's numbers, and stop must not signal them
	cat /proc/sys/kernel/random/boot_id >"$L/boot" || exit 1
	mkdir "$L/nf"
	cd "$L" || exit 1
	echo lab7-fetch-payload >fetchme.txt
	cat >bird.conf <<EOF
router id $ctr;
log "$L/bird.log" all;
protocol device {}
protocol static s7 { ipv4; route 10.88.88.0/24 blackhole; }
# The peer dials us on 1179 (no NAT on the way in).
protocol bgp p7 {
  local $ctr port 1179 as 65001;
  neighbor $peer port 179 as 65002;
  multihop; passive;
  ipv4 { import all; export where proto = "s7"; };
}
# The host router, one hop away on the app bridge, dials us on 1179 too.
protocol bgp h16 {
  local $ctr port 1179 as 65001;
  neighbor $host port 179 as 65016;
  passive;
  ipv4 { import all; export where proto = "s7"; };
}
EOF
	step "listeners (as $(id -un))"
	bg socat socat -u UDP-RECV:5514 "OPEN:$L/syslog.txt,creat,append"
	bg nfcapd nfcapd -w "$L/nf" -p 9995 -t 60
	# udpdump is a Wireshark extcap; run it through the tshark wrapper so it
	# gets the capture payload's libraries (run directly it fails to load).
	bg tshark tshark -i udpdump -o extcap.udpdump.port:37008 \
		-o extcap.udpdump.payload:tzsp -w "$L/tzsp.pcapng" -a duration:900
	bg btest centrs btest server --bind 0.0.0.0 --no-authenticate --duration 900s
	bg http python3 -m http.server 8080 --bind 0.0.0.0
	# BIRD daemonizes itself; `stop` ends it through its own socket.
	bird -c "$L/bird.conf" -s "$L/bird.ctl"
	echo "bird exit $?"
	sleep 3
	step "sockets (hex ports: 5514=158A 9995=270B 37008=9090 2000=07D0 8080=1F90 1179=049B)"
	for p in 158A 270B 9090; do port_open udp "$p" && echo "udp $p listening" || echo "udp $p NOT listening"; done
	for p in 07D0 1F90 049B; do port_open tcp "$p" && echo "tcp $p listening" || echo "tcp $p NOT listening"; done
	;;
broker)
	# MQTT broker: none in the image; uvx fetches amqtt on first use.
	bg amqtt uvx --from amqtt amqtt
	if wait_port tcp 075B 40; then echo "tcp 075B (1883) listening"; else
		echo "amqtt did not listen on 1883 within 40 s"
		tail -5 "$L/amqtt.log"
	fi
	# Retry the subscriber in case the broker needs a moment after its port opens.
	bg mqttsub sh -c 'for i in 1 2 3 4 5 6 7 8; do
		mosquitto_sub -h 127.0.0.1 -t "lab7/#" -v -W 600 && exit 0; sleep 2; done'
	;;
snmp-dns)
	peer=$2
	step "snmpwalk -v2c system (peer)"
	snmpwalk -v2c -c public -t 3 "$peer" 1.3.6.1.2.1.1 2>&1 | head -6
	step "snmpget -v2c sysName.0 (peer)"
	snmpget -v2c -c public -t 3 "$peer" 1.3.6.1.2.1.1.5.0 2>&1
	step "dig @peer peer7.lab7"
	dig +short +time=3 +tries=1 @"$peer" peer7.lab7 2>&1
	step "ping as $(id -un) (iputils)"
	ping -c1 -W2 "$peer" 2>&1 | tail -2
	step "curl the peer's WebFig"
	curl -s -o /dev/null -w 'http %{http_code}\n' -m 5 "http://$peer/"
	;;
radius)
	peer=$2
	step "radtest PAP to User Manager, right password"
	radtest -t pap alice alicepw "$peer" 0 lab7secret 2>&1 | grep -E 'Received|Reply-Message|No reply'
	step "radtest PAP, wrong password"
	radtest -t pap alice wrong "$peer" 0 lab7secret 2>&1 | grep -E 'Received|Reply-Message|No reply'
	step "radclient Disconnect-Request to /radius/incoming (3799), right secret"
	echo "User-Name=alice" | radclient -r 1 -t 3 -x "$peer:3799" disconnect lab7secret 2>&1 |
		grep -E 'Received|Error-Cause|No reply'
	step "radclient Disconnect-Request, wrong secret"
	echo "User-Name=alice" | radclient -r 1 -t 3 -x "$peer:3799" disconnect wrongsecret 2>&1 |
		grep -E 'Received|Error-Cause|No reply'
	;;
btest-client)
	peer=$2
	for p in tcp udp; do
		for d in receive transmit; do
			step "centrs btest client $p $d (peer)"
			centrs btest client "$peer" --protocol "$p" --direction "$d" --duration 4s \
				--user admin --password '' 2>&1 | tail -1
		done
	done
	;;
discover)
	step "centrs discover (MNDP, 20 s)"
	centrs discover --timeout 20s --json >"$L/mndp.json" 2>&1
	jq -c '.data.neighbors[]? | {identity, interfaceName, ipv4, mac}' "$L/mndp.json"
	;;
api)
	# api <target> <pw-file> <via>...: one /system/identity/print per transport.
	# A target of "mndp:<ip>" means the MAC address `discover` saw for that IP.
	t=$2 pw=$3
	shift 3
	case "$t" in
	mndp:*) t=$(jq -r --arg ip "${t#mndp:}" '.data.neighbors[]? | select(.ipv4==$ip) | .mac' "$L/mndp.json" | head -1) ;;
	esac
	for v in "$@"; do
		step "centrs execute $t --via $v /system/identity/print"
		centrs execute "$t" --via "$v" -u lab7 --password-file "$pw" --timeout 10s \
			'/system/identity/print' --json 2>&1 |
			jq -c '{ok, data: (.data.ret // .data), error: .error.code}'
	done
	;;
mqtt-pub)
	step "mosquitto_pub lab7/down hello-from-container-$2"
	mosquitto_pub -h 127.0.0.1 -t lab7/down -m "hello-from-container-$2" && echo published
	;;
collect)
	cd "$L" || exit 1
	step "syslog datagrams received on UDP 5514: the bytes around each lab7 message"
	# socat appends each datagram to one file. od shows whether RouterOS ends
	# a message with a newline (it would show as \n).
	grep -o 'script,info lab7-syslog-[0-9-]*' syslog.txt
	od -c syslog.txt | grep -A1 -E 'l +a +b +7 +- +s' | head -6
	step "NetFlow (nfcapd stopped to flush; nfdump)"
	signal TERM nfcapd
	sleep 2
	nfdump -R "$L/nf" -q -o 'fmt:%pr %sa -> %da:%dp' 2>&1 | sed 's/  */ /g' | sort | uniq -c | sort -rn | head -14
	nfdump -R "$L/nf" 2>&1 | grep '^Summary'
	step "TZSP via udpdump (tshark stopped to close the file)"
	signal INT tshark
	sleep 2
	tshark -r tzsp.pcapng 2>&1 | head -6
	tshark -r tzsp.pcapng -T fields -e frame.protocols 2>/dev/null | sort | uniq -c
	step "BIRD"
	birdc -s bird.ctl show protocols 2>&1 | grep -E 'p7|h16'
	birdc -s bird.ctl show route all 2>&1 | grep -v '^BIRD' | head -24
	step "MQTT received by mosquitto_sub"
	cat mqttsub.log
	step "btest server log"
	grep -v '^ *$' btest.log | tail -8
	step "HTTP server log"
	grep -E 'GET' http.log
	;;
trap-start)
	# As root, write only into a directory created now (node owns /tmp/lab
	# and could point a name there anywhere). node may read it, not write
	# into it. The listener ends by itself.
	d=$L
	if [ -n "${3:-}" ]; then
		d=$3
		mkdir -m 755 "$d" || exit 3
		echo "$2" >"$d/.owner" || {
			rmdir "$d"
			exit 1
		}
	fi
	step "UDP 162 listener as $(id -un)"
	setsid timeout 30 socat -u UDP-RECV:162 "OPEN:$d/trap.bin,creat" </dev/null >"$d/trap-$(id -un).log" 2>&1 &
	sleep 1
	if port_open udp 00A2; then echo "udp 162 listening"; else
		echo "udp 162 NOT listening"
		cat "$d/trap-$(id -un).log"
	fi
	;;
trap-read)
	# as node: root's listener only received; the payload tools decode here
	step "trap datagram decoded with tshark (as $(id -un))"
	od -Ax -tx1 -v "$2/trap.bin" | text2pcap -q -u 1000,162 - "$L/trap.pcap" 2>/dev/null
	tshark -r "$L/trap.pcap" -T fields -e snmp.community -e snmp.name -e snmp.value.octets 2>&1
	;;
stop)
	[ -e "$L" ] || {
		echo "no $L"
		exit 0
	}
	[ "$(cat "$L/.owner" 2>/dev/null)" = "$2" ] || {
		echo "$L is not this run's ($2): left alone"
		exit 0
	}
	if [ "$(cat "$L/boot" 2>/dev/null)" != "$(cat /proc/sys/kernel/random/boot_id)" ]; then
		# started before the kernel's last restart (or never recorded):
		# its processes are gone, and the numbers may be reused
		echo "the container's kernel restarted since start: nothing to signal"
		rm -rf "$L" && echo "removed $L"
		exit
	fi
	[ -S "$L/bird.ctl" ] && birdc -s "$L/bird.ctl" down >/dev/null 2>&1
	if [ -f "$L/pids" ]; then
		while read -r n p; do
			pkill -TERM -g "$p" && echo "stopped $n ($p)"
		done <"$L/pids"
	fi
	sleep 1
	# Anything still running keeps /tmp/lab (and its pids) for another stop.
	if [ -f "$L/pids" ] && while read -r n p; do
		pgrep -g "$p" >/dev/null && echo "STILL RUNNING: $n ($p)"
	done <"$L/pids" | grep .; then exit 1; fi
	sleep 1
	if birdc -s "$L/bird.ctl" show status >/dev/null 2>&1; then
		echo "STILL RUNNING: bird"
		exit 1
	fi
	rm -rf "$L" && echo "removed $L"
	;;
rm-owned)
	# rm-owned <tag> <path>...: a directory goes if its .owner is <tag>; a
	# plain file (the raw upload) if its name contains <tag>. Anything else,
	# symlinks included, is left alone. Exit 1 only if a removal fails.
	tag=$2
	shift 2
	for f in "$@"; do
		if [ ! -e "$f" ] && [ ! -L "$f" ]; then
			echo "absent: $f"
		elif [ -d "$f" ] && [ ! -L "$f" ] && [ "$(cat "$f/.owner" 2>/dev/null)" = "$tag" ]; then
			rm -rf "$f" && echo "removed $f" || exit 1
		elif [ -f "$f" ] && [ ! -L "$f" ] && case ${f##*/} in *"$tag"*) true ;; *) false ;; esac; then
			rm -f "$f" && echo "removed $f" || exit 1
		else
			echo "not this run's ($tag): left alone: $f"
		fi
	done
	;;
*)
	sed -n '2,30p' "$0"
	exit 2
	;;
esac
