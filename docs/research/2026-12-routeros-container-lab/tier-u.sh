#!/bin/sh
# Host side of #7 phase 3, tier U: user-space protocols between app-t3code on
# a RouterOS host and two RouterOS peers, the host itself and a second CHR
# beyond it. Runs on the lab machine with centrs and jq; prints a transcript
# (RouterOS commands and outputs, container outputs) to stdout.
#
#   sh tier-u.sh [run|teardown]
#
# Prerequisites (README, "Phase 3"): two quickchr CHRs on one socket:: link,
# the host running the app, link addresses and the peer's route back to the
# app network, and the user-manager and iot packages on the peer. `run` adds
# everything else and removes it again at the end; `teardown` only removes.
set -u
H=${H:-up016}            # quickchr name of the app host
P=${P:-peer7}            # quickchr name of the peer CHR
CTR=${CTR:-app-t3code}   # the app's container
DROP=${DROP:-pcie1/apps/t3code/t3code_root/tmp} # host path of the container's /tmp
P_IP=${P_IP:-172.31.77.2}  # peer, on the link
H_IP=${H_IP:-172.18.0.1}   # host, on the app bridge
C_IP=${C_IP:-172.18.0.2}   # container
H_LINK=${H_LINK:-172.31.77.1} # host, on the link: what the peer sees after the app's masquerade
here=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp)
trap 'rm -f "$out" "$out.b64"' EXIT
tag=$(date +%s)

say() { printf '\n## %s\n' "$*"; }
# ros <router> <command>: one RouterOS command; prints it and a compact result
ros() {
	printf '%s> %s\n' "$1" "$2"
	centrs execute --quickchr "$1" --yes --timeout 60s "$2" --json 2>&1 |
		jq -c 'if .ok then (.data | if type=="object" and has("ret") then .ret else . end) else {error: .error.summary} end'
}
# ros_last <router> <command>: the last section only (bandwidth-test, fetch)
ros_last() {
	printf '%s> %s\n' "$1" "$2"
	centrs execute --quickchr "$1" --yes --timeout 60s "$2" --json 2>&1 |
		jq -c 'if .ok then (.data | if type=="array" then .[-1] else . end | del(.".section")) else {error: .error.summary} end'
}
get() { # get <router> <path> <jq filter>
	printf '%s> print %s\n' "$1" "$2"
	centrs retrieve --quickchr "$1" "$2" --format json 2>&1 |
		jq -c ".data | if type==\"array\" then .[] else . end | $3"
}
# ctr [root] <subcommand> [args]: tier-u-ctr.sh in the container. Its output
# comes back base64-encoded: /container/shell replies lose some line breaks
# (seen at what look like chunk boundaries), and base64 doesn't care.
ctr() {
	u=""
	if [ "$1" = root ]; then
		u=" user=root"
		shift
	fi
	printf '%s%s$ tier-u-ctr.sh %s\n' "$CTR" "$u" "$*"
	centrs execute --quickchr "$H" --yes --timeout 65s \
		"/container/shell $CTR$u cmd=\"sh -l /tmp/tier-u-ctr-$tag.sh b64 $*\"" --json 2>&1 |
		jq -r 'if .ok then .data.ret else "ERROR: " + .error.summary end' >"$out.b64"
	if grep -q '^ERROR: ' "$out.b64"; then cat "$out.b64"; else tr -d '\r\n ' <"$out.b64" | base64 -d; fi
}

teardown() {
	say "teardown"
	ctr root stop # root, so it also stops the root trap listener
	for r in "$P" "$H"; do
		ros "$r" '/user/remove [find name=lab7]'
		ros "$r" '/routing/bgp/connection/remove [find comment~"lab7"]'
	done
	ros "$P" '/routing/bgp/instance/remove [find name=i7]'
	ros "$H" '/routing/bgp/instance/remove [find name=i16]'
	ros "$P" '/ip/route/remove [find comment~"lab7-bgp"]'
	ros "$P" '/ip/firewall/address-list/remove [find comment~"lab7"]'
	ros "$P" '/system/logging/remove [find action=lab7]'
	ros "$P" '/system/logging/action/remove [find name=lab7]'
	ros "$P" "/ip/traffic-flow/target/remove [find dst-address=$C_IP]"
	ros "$P" '/ip/traffic-flow/set enabled=no interfaces=all active-flow-timeout=30m inactive-flow-timeout=15s'
	ros "$P" '/tool/sniffer/stop'
	ros "$P" '/tool/sniffer/set streaming-enabled=no streaming-server=0.0.0.0 filter-interface="" filter-ip-protocol=""'
	ros "$P" '/snmp/set enabled=no trap-target="" trap-version=1'
	ros "$P" '/ip/dns/set allow-remote-requests=no'
	ros "$P" '/ip/dns/static/remove [find name=peer7.lab7]'
	ros "$P" '/tool/bandwidth-server/set authenticate=yes'
	ros "$P" '/user-manager/user/remove [find name=alice]'
	ros "$P" '/user-manager/router/remove [find name~"ctr"]'
	ros "$P" '/user-manager/set enabled=no'
	ros "$P" '/radius/remove [find comment~"lab7"]'
	ros "$P" '/radius/incoming/set accept=no'
	ros "$P" '/iot/mqtt/brokers/remove [find name=b7]'
	ros "$P" '/file/remove [find name=lab7-fetch.txt]'
	ros "$H" '/ip/firewall/nat/remove [find comment~"lab7"]'
}

# A new name each time: RouterOS /file can't overwrite in the container root.
centrs transfer --quickchr "$H" upload "$here/tier-u-ctr.sh" "$DROP/tier-u-ctr-$tag.sh" >/dev/null 2>&1 ||
	{ echo "upload of tier-u-ctr.sh failed" >&2; exit 1; }

case "${1:-run}" in
teardown)
	teardown
	exit 0
	;;
run) ;;
*)
	sed -n '2,12p' "$0"
	exit 2
	;;
esac

say "tier U on $H (host) and $P (peer), $(date -u +%Y-%m-%dT%H:%MZ)"
for r in "$H" "$P"; do get "$r" /system/resource '{version, "architecture-name", "board-name"}'; done
get "$H" /container "select(.name==\"$CTR\") | {name, \"image-id\": .\"image-id\"[0:12], interface}"
get "$H" /ip/firewall/nat 'select(.chain=="srcnat") | {action, "in-interface", "src-address", dynamic, comment}'

say "upload a lab password (never printed)"
pwf=$(mktemp)
chmod 600 "$pwf"
head -c 18 /dev/urandom | base64 | tr -d '/+=' >"$pwf"
centrs transfer --quickchr "$H" upload "$pwf" "$DROP/lab7pw-$tag" >/dev/null 2>&1 && echo "uploaded lab7pw-$tag"
pw=$(cat "$pwf")
rm -f "$pwf"
ctr info

say "RouterOS setup"
for r in "$H" "$P"; do
	printf '%s> /user/add name=lab7 group=full password=*** comment=lab7\n' "$r"
	centrs execute --quickchr "$r" --yes "/user/add name=lab7 group=full password=$pw comment=lab7" --json | jq -c .ok
done
unset pw
ros "$P" '/snmp/set enabled=yes'
ros "$P" '/ip/dns/set allow-remote-requests=yes'
ros "$P" "/ip/dns/static/add name=peer7.lab7 address=$P_IP comment=lab7"
ros "$P" '/tool/bandwidth-server/set authenticate=no'
ros "$P" "/system/logging/action/add name=lab7 target=remote remote=$C_IP remote-port=5514"
ros "$P" '/system/logging/add topics=info action=lab7'
ros "$P" '/ip/traffic-flow/set enabled=yes interfaces=ether2 active-flow-timeout=10s inactive-flow-timeout=10s'
ros "$P" "/ip/traffic-flow/target/add dst-address=$C_IP port=9995 version=9"
ros "$P" "/tool/sniffer/set streaming-enabled=yes streaming-server=$C_IP:37008 filter-interface=ether2 filter-ip-protocol=icmp"
ros "$P" '/user-manager/set enabled=yes'
ros "$P" "/user-manager/router/add name=lab7ctr address=$H_LINK shared-secret=lab7secret"
ros "$P" '/user-manager/user/add name=alice password=alicepw'
ros "$P" '/radius/incoming/set accept=yes'
ros "$P" "/radius/add address=$H_LINK secret=lab7secret service=login comment=lab7"
ros "$P" '/ip/route/add dst-address=10.77.77.0/24 blackhole comment=lab7-bgp'
ros "$P" '/ip/firewall/address-list/add list=lab7-bgp address=10.77.77.0/24 comment=lab7'
ros "$P" "/routing/bgp/instance/add name=i7 as=65002 router-id=$P_IP"
ros "$H" "/routing/bgp/instance/add name=i16 as=65016 router-id=$H_IP"

say "container listeners"
ctr start "$P_IP" "$H_IP" "$C_IP"

say "BGP: both routers dial BIRD (as node) on 1179"
ros "$P" "/routing/bgp/connection/add name=c7 instance=i7 local.role=ebgp remote.address=$C_IP remote.port=1179 remote.as=65001 multihop=yes output.network=lab7-bgp comment=lab7"
ros "$H" "/routing/bgp/connection/add name=h16 instance=i16 local.role=ebgp remote.address=$C_IP remote.port=1179 remote.as=65001 comment=lab7"

say "container as client: SNMP, DNS, ping, HTTP"
ctr snmp-dns "$P_IP" "$H_IP"
say "container as client: RADIUS"
ctr radius "$P_IP"
say "container as client: btest"
ctr btest-client "$P_IP"
say "container as client: centrs (MNDP, API, REST, SSH, MAC-Telnet)"
ctr centrs "$P_IP" "$H_IP" "/tmp/lab7pw-$tag"

say "RouterOS as client of the container: btest server"
for r in "$P" "$H"; do
	for t in "tcp receive 1" "tcp transmit 1" "tcp receive 20" "udp receive 1" "udp transmit 1"; do
		set -- $t
		ros_last "$r" "/tool/bandwidth-test address=$C_IP protocol=$1 direction=$2 connection-count=$3 duration=3s"
	done
done

say "RouterOS as sender: syslog, TZSP, NetFlow (from traffic on the link), MQTT, fetch"
ros "$P" '/log/info "lab7-syslog-1"'
ros "$P" '/tool/sniffer/start'
ros_last "$H" "/ping $P_IP count=4"
ros_last "$P" "/ping $C_IP count=3"
ros "$P" '/tool/sniffer/stop'
ros "$P" "/iot/mqtt/brokers/add name=b7 address=$C_IP port=1883 client-id=peer7"
ros "$P" '/iot/mqtt/connect broker=b7'
sleep 3
ros "$P" '/iot/mqtt/publish broker=b7 topic=lab7/up message=hello-from-peer7'
ros "$P" '/iot/mqtt/subscribe broker=b7 topic=lab7/down'
ctr mqtt-pub
sleep 2
get "$P" /iot/mqtt/subscriptions/recv '{topic, data}'
ros_last "$P" "/tool/fetch url=http://$C_IP:8080/fetchme.txt dst-path=lab7-fetch.txt"
sleep 1
get "$P" /file 'select(.name=="lab7-fetch.txt") | {name, contents}'
ros "$P" '/log/info "lab7-syslog-2"'

say "SNMP trap: RouterOS sends to UDP 162 (no port setting)"
ctr trap-start
ctr root trap-start
ros "$P" "/snmp/set trap-target=$C_IP trap-version=2 trap-community=public"
ros "$P" '/snmp/send-trap oid=1.3.6.1.4.1.14988.77 type=string value=lab7-trap'
sleep 2
ctr trap-read

say "BGP state on the routers"
sleep 5
for r in "$P" "$H"; do
	get "$r" /routing/bgp/session '{name, "remote.address", established}'
	get "$r" /ip/route 'select(.bgp=="true") | {"dst-address", gateway}'
done

say "collect in the container (NetFlow waits for its 10 s flow timeout)"
sleep 15
ctr collect

say "the app's masquerade and server-to-client UDP (btest udp receive from the peer)"
ros_last "$P" "/tool/bandwidth-test address=$C_IP protocol=udp direction=receive duration=3s"
ros "$H" "/ip/firewall/nat/add chain=srcnat src-address=$C_IP/32 dst-address=$P_IP/32 action=accept comment=lab7-no-masq place-before=0"
ros_last "$P" "/tool/bandwidth-test address=$C_IP protocol=udp direction=receive duration=3s"

teardown
