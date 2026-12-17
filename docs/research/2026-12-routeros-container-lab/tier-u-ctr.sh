#!/bin/sh
# Container side of #7 phase 3, tier U (user-space protocols). Runs inside
# app-t3code through /container/shell; tier-u.sh uploads it and calls one
# subcommand at a time, each well under RouterOS's ~60 s reply limit.
# Everything it starts writes under /tmp/lab, records its process group in
# /tmp/lab/pids, and is stopped by `stop`, which touches nothing else.
#
#   tier-u-ctr.sh info
#   tier-u-ctr.sh own-pw <file>        (as root: hand the uploaded password file to node, mode 600)
#   tier-u-ctr.sh start <peer-link-ip> <host-app-ip> <ctr-ip>
#   tier-u-ctr.sh broker
#   tier-u-ctr.sh snmp-dns <peer-link-ip>
#   tier-u-ctr.sh radius <peer-link-ip>
#   tier-u-ctr.sh btest-client <peer-link-ip>
#   tier-u-ctr.sh discover
#   tier-u-ctr.sh api <target> <pw-file> <via>...
#   tier-u-ctr.sh mqtt-pub <tag>
#   tier-u-ctr.sh collect
#   tier-u-ctr.sh trap-start           (run as node, then as root: binds UDP 162)
#   tier-u-ctr.sh trap-read
#   tier-u-ctr.sh stop [<file>...]     (as root, so it can also stop the root listener; removes the files)
#   tier-u-ctr.sh b64 <any of the above>   (output base64-encoded)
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
b64) # b64 <subcommand> [args]: the same, base64-encoded (tier-u.sh decodes it)
	shift
	sh "$0" "$@" 2>&1 | base64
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
	step "how an uploaded file lands: this script"
	ls -ln "$0"
	step "udpdump run directly, not through the tshark wrapper"
	ud=$(ls /data/.local/share/t3code-tools/groups/capture/*/root/usr/lib/*/wireshark/extcap/udpdump 2>/dev/null | head -1)
	echo "$ud" | sed 's|groups/capture/[^/]*/|groups/capture/<id>/|'
	"$ud" --extcap-interfaces 2>&1 | head -2
	step "udpdump through the wrapper (tshark -D)"
	tshark -D 2>&1 | grep -i udpdump
	;;
own-pw)
	chown 1000:1000 "$2" && chmod 600 "$2" && ls -ln "$2" | awk '{print $1, $3, $4}'
	;;
start)
	peer=$2 host=$3 ctr=$4
	[ -e "$L" ] && {
		echo "$L exists: run stop first"
		exit 1
	}
	mkdir -p "$L/nf"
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
	step "UDP 162 listener as $(id -un)"
	bg "trap-$(id -un)" timeout 90 socat -u UDP-RECV:162 "OPEN:$L/trap.bin,creat"
	sleep 1
	if port_open udp 00A2; then echo "udp 162 listening"; else
		echo "udp 162 NOT listening"
		cat "$L/trap-$(id -un).log"
	fi
	;;
trap-read)
	step "trap datagram decoded with tshark"
	od -Ax -tx1 -v "$L/trap.bin" | text2pcap -q -u 1000,162 - "$L/trap.pcap" 2>/dev/null
	tshark -r "$L/trap.pcap" -T fields -e snmp.community -e snmp.name -e snmp.value.octets 2>&1
	;;
stop)
	[ -S "$L/bird.ctl" ] && birdc -s "$L/bird.ctl" down >/dev/null 2>&1
	if [ -f "$L/pids" ]; then
		while read -r n p; do
			pkill -TERM -g "$p" && echo "stopped $n ($p)"
		done <"$L/pids"
	fi
	sleep 1
	if [ -f "$L/pids" ]; then
		while read -r n p; do
			pgrep -g "$p" >/dev/null && echo "STILL RUNNING: $n ($p)"
		done <"$L/pids"
	fi
	rm -rf "$L"
	shift
	for f in "$@"; do rm -f "$f" && echo "removed $f"; done
	rm -f "$0"
	;;
*)
	sed -n '2,23p' "$0"
	exit 2
	;;
esac
