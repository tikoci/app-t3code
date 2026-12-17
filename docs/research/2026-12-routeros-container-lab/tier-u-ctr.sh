#!/bin/sh
# Container side of #7 phase 3, tier U (user-space protocols). Runs inside
# app-t3code through /container/shell; tier-u.sh uploads it and calls one
# subcommand at a time, each well under RouterOS's ~60 s reply limit.
# Everything it starts writes under /tmp/lab and is stopped by `stop`.
#
#   tier-u-ctr.sh info
#   tier-u-ctr.sh start <peer-link-ip> <host-app-ip> <ctr-ip>
#   tier-u-ctr.sh snmp-dns <peer-link-ip> <host-app-ip>
#   tier-u-ctr.sh radius <peer-link-ip>
#   tier-u-ctr.sh btest-client <peer-link-ip>
#   tier-u-ctr.sh centrs <peer-link-ip> <host-app-ip> <pw-file>
#   tier-u-ctr.sh mqtt-pub
#   tier-u-ctr.sh collect
#   tier-u-ctr.sh trap-start   (as root: binds UDP 162)
#   tier-u-ctr.sh trap-read
#   tier-u-ctr.sh stop
#   tier-u-ctr.sh b64 <any of the above>   (output base64-encoded)
L=/tmp/lab
step() { printf '\n--- %s\n' "$*"; }
bg() { # bg <log> <cmd...>: start detached, survives the shell's return
	log=$1
	shift
	setsid nohup "$@" </dev/null >"$log" 2>&1 &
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
	for b in centrs snmpget radtest radclient dig socat nfcapd tshark bird birdc \
		mosquitto_pub mosquitto_sub uvx python3 text2pcap; do
		printf '%-14s %s\n' "$b" "$(command -v "$b" || echo MISSING)"
	done
	printf 'centrs %s\n' "$(centrs --help 2>&1 | head -1 | cut -d: -f1)"
	bird --version 2>&1 | head -1
	tshark --version 2>&1 | head -1
	nfcapd -V 2>&1 | head -1
	;;
start)
	peer=$2 host=$3 ctr=$4
	rm -rf "$L"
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
	bg socat.log socat -u UDP-RECV:5514 "OPEN:$L/syslog.txt,creat,append"
	bg nfcapd.log nfcapd -w "$L/nf" -p 9995 -t 60
	# udpdump is a Wireshark extcap; run it through the tshark wrapper so it
	# gets the capture payload's libraries (run directly it fails to load).
	bg tshark.log tshark -i udpdump -o extcap.udpdump.port:37008 \
		-o extcap.udpdump.payload:tzsp -w "$L/tzsp.pcapng" -a duration:600
	bg btest-server.log centrs btest server --bind 0.0.0.0 --no-authenticate --duration 600s
	bg http.log python3 -m http.server 8080 --bind 0.0.0.0
	bird -c "$L/bird.conf" -s "$L/bird.ctl"
	echo "bird exit $?"
	# MQTT broker: none in the image; uvx fetches amqtt on first use.
	bg amqtt.log uvx --from amqtt amqtt
	wait_port tcp 075B 55 || {
		echo "amqtt did not listen on 1883"
		tail -5 amqtt.log
	}
	# The broker may take a moment after its port opens; retry the subscriber.
	bg mqtt-sub.log sh -c 'for i in 1 2 3 4 5 6 7 8 9 10; do
		mosquitto_sub -h 127.0.0.1 -t "lab7/#" -v -W 300 && exit 0; sleep 2; done'
	sleep 3
	step "sockets (hex ports: 5514=158A 9995=270B 37008=9090 2000=07D0 8080=1F90 1179=049B 1883=075B)"
	for p in 158A 270B 9090; do port_open udp "$p" && echo "udp $p listening" || echo "udp $p NOT listening"; done
	for p in 07D0 1F90 049B 075B; do port_open tcp "$p" && echo "tcp $p listening" || echo "tcp $p NOT listening"; done
	;;
snmp-dns)
	peer=$2 host=$3
	step "snmpwalk -v2c system (peer)"
	snmpwalk -v2c -c public -t 3 "$peer" 1.3.6.1.2.1.1 2>&1 | head -6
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
	radtest -t pap alice alicepw "$peer" 0 lab7secret 2>&1 | grep -E 'Received|Reply-Message|^\(0\)'
	step "radtest PAP, wrong password"
	radtest -t pap alice wrong "$peer" 0 lab7secret 2>&1 | grep -E 'Received|Reply-Message'
	step "radclient Disconnect-Request to /radius/incoming (3799)"
	echo "User-Name=alice" | radclient -r 1 -x "$peer:3799" disconnect lab7secret 2>&1 | grep -E 'Received|Error-Cause|Expected|No reply'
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
centrs)
	peer=$2 host=$3 pw=$4
	step "centrs discover (MNDP, 20 s)"
	centrs discover --timeout 20s --json 2>&1 |
		jq -c '.data.neighbors[]? | {identity, interfaceName, ipv4, mac}'
	mac=$(centrs discover --timeout 12s --json 2>/dev/null |
		jq -r --arg ip "$host" '.data.neighbors[]? | select(.ipv4==$ip) | .mac' | head -1)
	for t in "$host native-api" "$host rest-api" "$host ssh" "$mac mac-telnet" \
		"$peer native-api" "$peer rest-api"; do
		set -- $t
		step "centrs execute $1 --via $2 /system/identity/print"
		centrs execute "$1" --via "$2" -u lab7 --password-file "$pw" --timeout 15s \
			'/system/identity/print' --json 2>&1 |
			jq -c '{ok, data: (.data.ret // .data), error: .error.code}'
	done
	;;
mqtt-pub)
	step "mosquitto_pub lab7/down"
	mosquitto_pub -h 127.0.0.1 -t lab7/down -m hello-from-container && echo published
	;;
collect)
	cd "$L" || exit 1
	step "syslog received on UDP 5514 (lab7 lines)"
	# RouterOS sends each message without a line end, so match the text only.
	grep -o 'script,info lab7-syslog-[0-9]*' syslog.txt
	step "NetFlow (nfcapd stopped to flush; nfdump)"
	pkill -TERM -x nfcapd
	sleep 2
	nfdump -R "$L/nf" -q -o 'fmt:%pr %sa -> %da:%dp' 2>&1 | sed 's/  */ /g' | sort | uniq -c | sort -rn | head -14
	nfdump -R "$L/nf" 2>&1 | grep '^Summary'
	step "TZSP via udpdump (tshark stopped to close the file)"
	pkill -INT -f 'tshark -i udpdump'
	sleep 2
	tshark -r tzsp.pcapng 2>&1 | head -6
	tshark -r tzsp.pcapng -T fields -e frame.protocols 2>/dev/null | sort | uniq -c
	step "BIRD"
	birdc -s bird.ctl show protocols 2>&1 | grep -E 'p7|h16'
	birdc -s bird.ctl show route 2>&1 | grep -v '^BIRD'
	step "MQTT received by mosquitto_sub"
	cat mqtt-sub.log
	step "btest server log"
	grep -v '^ *$' btest-server.log | tail -6
	step "HTTP server log"
	grep -E 'GET' http.log
	;;
trap-start)
	step "UDP 162 listener as $(id -un)"
	bg "$L/trap.log" timeout 90 socat -u UDP-RECV:162 "OPEN:$L/trap.bin,creat"
	sleep 1
	port_open udp 00A2 && echo "udp 162 listening" || {
		echo "udp 162 NOT listening"
		cat "$L/trap.log"
	}
	;;
trap-read)
	step "trap datagram decoded with tshark"
	od -Ax -tx1 -v "$L/trap.bin" | text2pcap -q -u 1000,162 - "$L/trap.pcap" 2>/dev/null
	tshark -r "$L/trap.pcap" -T fields -e snmp.community -e snmp.name -e snmp.value.octets 2>&1
	;;
stop)
	birdc -s "$L/bird.ctl" down >/dev/null 2>&1
	pkill -f 'centrs btest server'
	pkill -f 'http.server 8080'
	pkill -f 'amqtt'
	pkill -x mosquitto_sub
	pkill -x socat
	pkill -x nfcapd
	pkill -f 'tshark -i udpdump'
	sleep 1
	ps -o user,args | grep -E 'bird|btest|http.server|amqtt|mosquitto|socat|nfcapd|tshark|udpdump' | grep -v grep || echo "nothing left running"
	;;
*)
	sed -n '2,20p' "$0"
	exit 2
	;;
esac
