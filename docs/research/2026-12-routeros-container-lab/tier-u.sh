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
# app network, and the user-manager and iot packages on the peer.
#
# `run` records every item it adds (by RouterOS id), every setting it
# changes (with its value before) and every file or directory it puts on a
# router or in the container, in $STATE (in a private directory), and undoes
# exactly those at the end, also on an error or an interrupt. Container
# directories carry the run's tag in a .owner file and are removed only if
# it matches. Teardown keeps the entries it could not undo in $STATE (and
# fails); `teardown` replays them. Setup steps the tests depend on stop the
# run.
#
# QC, if set, is the quickchr command (e.g. "bun .../quickchr/src/cli/index.ts").
# With it the NAT test also captures the peer's link NIC, which needs that NIC
# created with ,capture=off (README). The pcap is summarised, and stays in
# quickchr's machine directory (it holds only the windows capture was on).
set -u
H=${H:-up016}            # quickchr name of the app host
P=${P:-peer7}            # quickchr name of the peer CHR
CTR=${CTR:-app-t3code}   # the app's container
DROP=${DROP:-pcie1/apps/t3code/t3code_root/tmp} # host path of the container's /tmp
P_IP=${P_IP:-172.31.77.2}  # peer, on the link
H_IP=${H_IP:-172.18.0.1}   # host, on the app bridge
C_IP=${C_IP:-172.18.0.2}   # container
H_LINK=${H_LINK:-172.31.77.1} # host, on the link: what the peer sees after the app's masquerade
QC=${QC:-}
SD=${XDG_STATE_HOME:-$HOME/.local/state}/tier-u
STATE=$SD/$H-$P.state
here=$(cd "$(dirname "$0")" && pwd)
# digits only (RouterOS log action names), and not guessable from the clock
tag=$(date +%s)$(od -An -N2 -tu2 /dev/urandom | tr -dc 0-9)
out=$(mktemp)
sec="" # local directory for the lab password and its .rsc, made by `run`

say() { printf '\n## %s\n' "$*"; }
die() {
	printf '\nABORT: %s\n' "$*"
	exit 1
}
# ex <router> <command>: run one RouterOS command; JSON result in $out
# (stdin from /dev/null throughout: teardown feeds its loop on stdin)
ex() { centrs execute --quickchr "$1" --yes --timeout 60s "$2" --json </dev/null >"$out" 2>&1; }
retr() { centrs retrieve --quickchr "$1" "$2" --format json </dev/null >"$out" 2>&1; }
show() { jq -c 'if .ok then (.data | if type=="object" and has("ret") then .ret else . end) else {error: .error.summary} end' "$out"; }
ok() { [ "$(jq -r .ok "$out" 2>/dev/null)" = true ]; }
jr() { echo "$*" >>"$STATE" || die "could not write $STATE"; } # journal one entry
# ros <router> <command>: print the command and a compact result
ros() {
	printf '%s> %s\n' "$1" "$2"
	ex "$1" "$2"
	show
}
# ros_last <router> <command>: the last section only (bandwidth-test, fetch, ping)
ros_last() {
	printf '%s> %s\n' "$1" "$2"
	ex "$1" "$2"
	jq -c 'if .ok then (.data | if type=="array" then .[-1] else . end | del(.".section")) else {error: .error.summary} end' "$out"
}
get() { # get <router> <path> <jq filter>
	printf '%s> print %s\n' "$1" "$2"
	centrs retrieve --quickchr "$1" "$2" --format json </dev/null 2>&1 |
		jq -c ".data | if type==\"array\" then .[] else . end | $3"
}
# add <router> <menu> <args>: add an item, record its id for teardown; stop on failure
add() {
	printf '%s> %s/add %s\n' "$1" "$2" "$3"
	ex "$1" "$2/add $3"
	show
	ok || die "$2/add failed on $1"
	id=$(jq -r '.data.ret // empty' "$out")
	# Some adds (/ip/route) answer without the id: find the item by its
	# comment= or name= instead.
	if [ -z "$id" ]; then
		k=comment
		v=$(printf '%s\n' "$3" | tr ' ' '\n' | sed -n 's/^comment=//p')
		[ -z "$v" ] && k=name && v=$(printf '%s\n' "$3" | tr ' ' '\n' | sed -n 's/^name=//p')
		retr "$1" "$2"
		id=$(jq -r --arg k "$k" --arg v "$v" '[.data[]? | select(.[$k]==$v) | .".id"] | last // empty' "$out")
	fi
	case "$id" in
	\**) jr "$1 rm $2 $id" ;;
	*) die "no id from $2/add on $1" ;;
	esac
}
# setting <router> <menu> <args>: save the current values of the keys in
# <args> for teardown, then set them; stop on failure
setting() {
	keys=$(printf '%s\n' "$3" | tr ' ' '\n' | sed -n 's/=.*//p' | tr '\n' ' ')
	retr "$1" "$2"
	ok || die "could not read $2 on $1"
	# A key RouterOS doesn't print is empty: restore it as "".
	before=$(jq -r --arg k "$keys" '.data as $d | [$k | split(" ")[] | select(. != "") |
		"\(.)=\"\($d[.] // "")\""] | join(" ")' "$out")
	jr "$1 set $2 $before"
	ros "$1" "$2/set $3"
	ok || die "$2/set failed on $1"
}
# ctr [root] <subcommand> [args]: tier-u-ctr.sh in the container; returns
# its exit status, or 254 for a reply that doesn't decode and 255 for no
# reply. Its output comes back base64-encoded, the status as the last line:
# some /container/shell replies arrived with line breaks missing (README,
# finding 9), and base64 doesn't care. Root gets a clean environment with a
# system PATH: the image's PATH puts directories node can write first.
ctr() {
	u="" run="sh -l"
	if [ "$1" = root ]; then
		u=" user=root" run="/usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root /bin/sh"
		shift
	fi
	printf '%s%s$ tier-u-ctr.sh %s\n' "$CTR" "$u" "$*"
	centrs execute --quickchr "$H" --yes --timeout 65s \
		"/container/shell $CTR$u cmd=\"$run /tmp/tier-u-$tag/tier-u-ctr.sh b64 $*\"" --json </dev/null >"$out.b64" 2>&1
	if [ "$(jq -r .ok "$out.b64" 2>/dev/null)" != true ]; then
		jq -r '"ERROR: " + (.error.summary // "no JSON reply")' "$out.b64" 2>/dev/null || cat "$out.b64"
		return 255
	fi
	jq -r .data.ret "$out.b64" | tr -d '\r\n ' | base64 -d >"$out.txt" 2>/dev/null || {
		cat "$out.txt"
		echo "ERROR: the reply is not valid base64"
		return 254
	}
	rc=$(sed -n '$s/^rc=\([0-9]\{1,3\}\)$/\1/p' "$out.txt")
	if [ -z "$rc" ] || [ "$rc" -gt 255 ]; then
		cat "$out.txt"
		echo "ERROR: the reply has no exit status"
		return 254
	fi
	sed '$d' "$out.txt"
	return "$rc"
}
# upload_ctr <journal>: put tier-u-ctr.sh in the container where root can
# trust it. The upload lands as a 0666 file in /tmp (README, finding 7), so
# root copies it into a directory it makes now (0755, with the run's tag in
# .owner), removes the upload, and prints the copy's hash, which must match
# the local file before anything runs it. Journalled before it exists.
upload_ctr() {
	up=/tmp/tier-u-up-$tag.sh hd=/tmp/tier-u-$tag
	want=$(sha256sum <"$here/tier-u-ctr.sh") || return 1
	want=${want%% *}
	echo "$H ctrrm root $tag $up $hd" >>"$1" || return 1
	centrs transfer --quickchr "$H" upload "$here/tier-u-ctr.sh" "$DROP/${up#/tmp/}" </dev/null >/dev/null 2>&1 || return 1
	# .owner right after mkdir (or no directory at all), so a failed copy
	# still leaves a directory teardown recognises
	centrs execute --quickchr "$H" --yes --timeout 65s \
		"/container/shell $CTR user=root cmd=\"umask 022; /usr/bin/test -f $up && /usr/bin/mkdir -m 755 $hd && (echo $tag > $hd/.owner || /usr/bin/rmdir $hd) && /usr/bin/test -f $hd/.owner && /usr/bin/cp -P $up $hd/tier-u-ctr.sh && /usr/bin/test ! -L $hd/tier-u-ctr.sh && /usr/bin/sha256sum $hd/tier-u-ctr.sh; /usr/bin/rm -f $up\"" \
		--json </dev/null >"$out" 2>&1
	ok || {
		show
		return 1
	}
	got=$(jq -r '.data.ret // empty' "$out" | cut -d' ' -f1)
	case "$want$got" in
	*[!0-9a-f]* | "") false ;;
	*) [ ${#want} = 64 ] && [ "$got" = "$want" ] ;;
	esac || {
		echo "$hd/tier-u-ctr.sh: sha256 '$got', expected $want: not running it"
		return 1
	}
}
# undo <router> <kind> <rest>: undo one journal entry; non-zero if it is
# still in place. Container entries need a helper: teardown uploads its own.
undo() {
	case "$2" in
	ctrlab) # rest: <tag>
		helper && ctr stop "$3" ;;
	ctrrm) # rest: <user> <tag> <path>...
		helper || return 1
		if [ "${3%% *}" = root ]; then ctr root rm-owned ${3#* }; else ctr rm-owned ${3#* }; fi ;;
	capoff) # rest: <nic>
		echo "quickchr set $1 --capture $3=off"
		[ -n "$QC" ] && $QC set "$1" --capture "$3=off" ;;
	mqttoff) # rest: <broker>; disconnect only a connected broker (README, finding 8)
		retr "$1" /iot/mqtt/brokers
		ok || return 1
		c=$(jq -r --arg n "$3" '.data[]? | select(.name==$n) | .connected' "$out")
		echo "$1: broker $3 connected=${c:-absent}"
		[ "$c" = true ] || return 0
		ros "$1" "/iot/mqtt/disconnect broker=$3"
		ok ;;
	rm) # rest: <menu> <id>; an item already gone counts as removed
		ros "$1" "${3% *}/remove ${3##* }"
		ok || jq -e '.error.summary // "" | test("no such item")' "$out" >/dev/null ;;
	set) # rest: <menu> <key="value" ...>
		m=${3%% *}
		v=${3#"$m"}
		[ -z "${v# }" ] && return 0
		ros "$1" "$m/set${v}"
		ok ;;
	cmd)
		ros "$1" "$3"
		ok ;;
	*)
		echo "unknown journal entry: $*"
		return 1 ;;
	esac
}
helper() { # a fresh, checked copy under a new name, once: the run's may be gone
	case "$helper" in
	up) return 0 ;;
	failed) return 1 ;;
	esac
	tag=$tag-td
	# journalled in $STATE itself: if teardown dies, the next one finds it
	tdentry="$H ctrrm root $tag /tmp/tier-u-up-$tag.sh /tmp/tier-u-$tag"
	if upload_ctr "$STATE"; then helper=up; else
		helper=failed
		return 1
	fi
}

teardown() {
	trap - EXIT INT TERM
	[ -n "$sec" ] && rm -rf "$sec"
	[ -f "$STATE" ] || {
		echo "no state file $STATE: nothing to undo"
		return 0
	}
	say "teardown (undo $STATE, last first)"
	rev=$STATE.rev left=$STATE.left
	if ! sed '1!G;h;$!d' "$STATE" >"$rev" || ! : >"$left"; then
		echo "teardown FAILED: could not read $STATE or write beside it; nothing undone"
		return 1
	fi
	helper="" bad=0 tdentry=""
	while read -r r kind rest; do
		undo "$r" "$kind" "$rest" </dev/null && continue
		echo "  NOT UNDONE: $r $kind $rest"
		echo "$r $kind $rest" >>"$left" || bad=1
	done <"$rev"
	# teardown's own helper copy goes last, by itself (upload_ctr added its
	# entry to $STATE, after the ones being replayed)
	if [ -n "$helper" ] && grep -qxF "$tdentry" "$STATE"; then
		[ "$helper" = up ] && ctr root rm-owned "$tag" "/tmp/tier-u-up-$tag.sh" "/tmp/tier-u-$tag" ||
			echo "$tdentry" >>"$left" || bad=1
	fi
	rm -f "$out" "$out.b64" "$out.txt"
	if [ "$bad" = 1 ]; then
		echo "teardown INCOMPLETE: could not record what is left; $STATE is unchanged (some of it is undone)"
		rm -f "$rev"
		return 1
	fi
	if [ -s "$left" ]; then
		if sed '1!G;h;$!d' "$left" >"$STATE.new" && mv "$STATE.new" "$STATE"; then
			rm -f "$rev" "$left"
			echo "teardown INCOMPLETE: $(wc -l <"$STATE") entries kept in $STATE; fix the cause and run 'sh tier-u.sh teardown'"
		else
			echo "teardown INCOMPLETE: could not rewrite $STATE; what is left is in $left"
		fi
		return 1
	fi
	rm -f "$rev" "$left"
	rm -f "$STATE" || {
		echo "teardown done, but $STATE could not be removed"
		return 1
	}
	echo "teardown complete"
}
# private_state: the state directory must be mine, not a link, mode 0700;
# then one run or teardown at a time per router pair
private_state() {
	mkdir -p -m 700 "$SD" || die "could not create $SD"
	[ -d "$SD" ] && [ ! -L "$SD" ] && [ -O "$SD" ] && [ "$(stat -c %a "$SD")" = 700 ] ||
		die "$SD must be a directory of mine with mode 0700"
	[ ! -e "$STATE" ] || { [ -f "$STATE" ] && [ ! -L "$STATE" ] && [ -O "$STATE" ]; } ||
		die "$STATE is not a plain file of mine"
	exec 9>"$SD/$H-$P.lock" || die "could not open the lock"
	flock -n 9 || die "another run or teardown for $H and $P is going on"
}

case "${1:-run}" in
teardown)
	trap - EXIT
	private_state
	teardown
	exit
	;;
run) ;;
*)
	sed -n '2,25p' "$0"
	exit 2
	;;
esac

private_state
(set -C && : >"$STATE") 2>/dev/null || die "$STATE exists: a previous run did not clean up; run 'sh tier-u.sh teardown' first"
sec=$(mktemp -d) || die "mktemp failed"
trap teardown EXIT
trap 'exit 130' INT TERM

say "tier U on $H (host) and $P (peer), $(date -u +%Y-%m-%dT%H:%MZ)"
for r in "$H" "$P"; do get "$r" /system/resource '{version, "architecture-name", "board-name"}'; done
get "$H" /container "select(.name==\"$CTR\") | {name, \"image-id\": .\"image-id\"[0:12], interface}"
get "$H" /ip/firewall/nat 'select(.chain=="srcnat") | {action, "in-interface", "src-address", dynamic, comment}'

upload_ctr "$STATE" || die "tier-u-ctr.sh: upload or check failed"
ctr info

say "lab user lab7 on both routers, password random and never printed or put in a command line"
pwf=$sec/pw
rsc=$sec/rsc
(umask 077 && : >"$pwf" && : >"$rsc") || die "could not create files in $sec"
head -c 18 /dev/urandom | base64 | tr -d '/+=' >"$pwf"
printf '/user/add name=lab7 group=full comment=lab7-%s password="%s"\n' "$tag" "$(cat "$pwf")" >"$rsc"
for r in "$H" "$P"; do
	# Only a lab7 this run created may be journalled for removal.
	retr "$r" /user
	ok || die "could not read /user on $r"
	jq -e '.data[]? | select(.name=="lab7")' "$out" >/dev/null && die "a user lab7 already exists on $r: not touching it"
	jr "$r cmd /file/remove [find where name=\"lab7user-$tag.rsc\"]"
	# by name and this run's comment, before the import: a lost reply or a
	# failed step after it still leaves the account on record
	jr "$r cmd /user/remove [find where name=\"lab7\" comment=\"lab7-$tag\"]"
	centrs transfer --quickchr "$r" upload "$rsc" "lab7user-$tag.rsc" </dev/null >/dev/null 2>&1 || die "rsc upload to $r failed"
	ros "$r" "/import file-name=lab7user-$tag.rsc"
	ros "$r" "/file/remove lab7user-$tag.rsc"
	ok || die "could not remove lab7user-$tag.rsc on $r"
	retr "$r" /user
	id=$(jq -r '.data[]? | select(.name=="lab7") | .".id"' "$out")
	[ -n "$id" ] || die "lab7 user missing on $r"
	echo "$r: user lab7 is $id"
done
rm -f "$rsc"
# In the container the password goes into a new directory only node (and
# root) can enter: the upload itself lands 0666.
pwd7=/tmp/lab7pw-$tag
jr "$H ctrrm node $tag $pwd7"
ctr mkdir-pw "$tag" "$pwd7" || die "could not create $pwd7"
centrs transfer --quickchr "$H" upload "$pwf" "$DROP/lab7pw-$tag/pw" </dev/null >/dev/null 2>&1 || die "password upload failed"
rm -f "$pwf"

say "RouterOS setup (peer unless named)"
setting "$P" /snmp 'enabled=yes'
setting "$P" /ip/dns 'allow-remote-requests=yes'
add "$P" /ip/dns/static "name=peer7.lab7 address=$P_IP comment=lab7"
setting "$P" /tool/bandwidth-server 'authenticate=no'
add "$P" /system/logging/action "name=lab7x$tag target=remote remote=$C_IP remote-port=5514"
add "$P" /system/logging "topics=info action=lab7x$tag"
setting "$P" /ip/traffic-flow 'enabled=yes interfaces=ether2 active-flow-timeout=10s inactive-flow-timeout=10s'
add "$P" /ip/traffic-flow/target "dst-address=$C_IP port=9995 version=9"
retr "$P" /tool/sniffer
[ "$(jq -r .data.running "$out")" = false ] || die "the sniffer on $P is in use (running is not false): not taking it over"
setting "$P" /tool/sniffer "streaming-enabled=yes streaming-server=$C_IP:37008 filter-interface=ether2 filter-ip-protocol=icmp"
setting "$P" /user-manager 'enabled=yes'
add "$P" /user-manager/router "name=lab7-$tag address=$H_LINK shared-secret=lab7secret"
add "$P" /user-manager/user 'name=alice password=alicepw'
setting "$P" /radius/incoming 'accept=yes'
add "$P" /radius "address=$H_LINK secret=lab7secret service=login comment=lab7"
add "$P" /ip/route 'dst-address=10.77.77.0/24 blackhole comment=lab7-bgp'
add "$P" /ip/firewall/address-list 'list=lab7-bgp address=10.77.77.0/24 comment=lab7'
add "$P" /routing/bgp/instance "name=i7-$tag as=65002 router-id=$P_IP"
add "$H" /routing/bgp/instance "name=i16-$tag as=65016 router-id=$H_IP"

say "container listeners"
jr "$H ctrlab $tag" # stop acts only on a /tmp/lab whose .owner is this tag
ctr start "$tag" "$P_IP" "$H_IP" "$C_IP"
case $? in
0) ;;
3) die "the container has a /tmp/lab this run did not make" ;;
*) die "container start failed" ;;
esac
ctr broker

say "BGP: both routers dial BIRD (as node) on 1179; only the peer advertises a prefix back"
add "$P" /routing/bgp/connection "name=c7 instance=i7-$tag local.role=ebgp remote.address=$C_IP remote.port=1179 remote.as=65001 multihop=yes output.network=lab7-bgp comment=lab7"
add "$H" /routing/bgp/connection "name=h16 instance=i16-$tag local.role=ebgp remote.address=$C_IP remote.port=1179 remote.as=65001 comment=lab7"

say "container as client: SNMP, DNS, ping, HTTP"
ctr snmp-dns "$P_IP"
say "container as client: RADIUS"
ctr radius "$P_IP"
say "container as client: btest"
ctr btest-client "$P_IP"
say "container as client: centrs (MNDP, API, REST, SSH, MAC-Telnet)"
ctr discover
ctr api "$H_IP" "$pwd7/pw" native-api rest-api ssh
ctr api "mndp:$H_IP" "$pwd7/pw" mac-telnet
ctr api "$P_IP" "$pwd7/pw" native-api rest-api

say "RouterOS as btest client, the container as server ('receive' = the container sends)"
for r in "$P" "$H"; do
	for t in "tcp receive 1" "tcp transmit 1" "tcp receive 2" "tcp receive 20" "tcp receive -" \
		"udp receive 1" "udp transmit 1"; do
		set -- $t
		c=" connection-count=$3"
		[ "$3" = - ] && c="" # RouterOS's default
		ros_last "$r" "/tool/bandwidth-test address=$C_IP protocol=$1 direction=$2$c duration=3s"
	done
done

say "RouterOS as sender: syslog, TZSP, NetFlow (from traffic on the link), MQTT, fetch"
ros "$P" "/log/info \"lab7-syslog-1-$tag\""
retr "$P" /tool/sniffer
[ "$(jq -r .data.running "$out")" = false ] || die "the sniffer on $P started meanwhile: not taking it over"
jr "$P cmd /tool/sniffer/stop" # idle a moment ago, so a stop can only end ours
ros "$P" '/tool/sniffer/start'
ros_last "$H" "/ping $P_IP count=4"
ros_last "$P" "/ping $C_IP count=3"
ros "$P" '/tool/sniffer/stop'
add "$P" /iot/mqtt/brokers "name=b7-$tag address=$C_IP port=1883 client-id=peer7"
# A connected broker can't be removed, so teardown disconnects it first, but
# only if it reports connected: a disconnect of a broker that never
# connected, then its removal, hung the iot package (README, finding 8).
jr "$P mqttoff b7-$tag"
ros "$P" "/iot/mqtt/connect broker=b7-$tag"
sleep 3
ros "$P" "/iot/mqtt/publish broker=b7-$tag topic=lab7/up message=hello-from-peer7-$tag"
ros "$P" "/iot/mqtt/subscribe broker=b7-$tag topic=lab7/down"
ctr mqtt-pub "$tag"
sleep 2
get "$P" /iot/mqtt/subscriptions/recv "select(.data | endswith(\"$tag\")) | {topic, data}"
jr "$P cmd /file/remove [find where name=\"lab7-fetch-$tag.txt\"]"
ros_last "$P" "/tool/fetch url=http://$C_IP:8080/fetchme.txt dst-path=lab7-fetch-$tag.txt"
sleep 1
get "$P" /file "select(.name==\"lab7-fetch-$tag.txt\") | {name, contents}"
ros "$P" "/log/info \"lab7-syslog-2-$tag\""

say "SNMP trap: RouterOS sends to UDP 162 (/snmp has no trap port)"
ctr trap-start
jr "$H ctrrm root $tag /tmp/lab7trap-$tag"
ctr root trap-start "$tag" "/tmp/lab7trap-$tag"
[ $? = 3 ] && die "/tmp/lab7trap-$tag exists: not this run's"
setting "$P" /snmp "trap-target=$C_IP trap-version=2 trap-community=public"
ros "$P" '/snmp/send-trap oid=1.3.6.1.4.1.14988.77 type=string value=lab7-trap'
sleep 2
ctr trap-read "/tmp/lab7trap-$tag"

say "BGP state on the routers"
sleep 5
for r in "$P" "$H"; do
	get "$r" /routing/bgp/session '{name, "remote.address", established}'
	get "$r" /ip/route 'select(.bgp=="true") | {"dst-address", gateway, active}'
done

say "collect in the container (NetFlow waits for its 10 s flow timeout)"
sleep 15
ctr collect

say "the app's masquerade and a container-originated flow back to the peer (btest udp receive, peer as client)"
pcap=""
if [ -n "$QC" ]; then
	since=$(date +%s)
	jr "$P capoff ether2"
	pcap=$($QC set "$P" --capture ether2=on 2>&1 | grep -o '/[^ ]*\.pcap' | head -1)
	echo "capturing $P ether2 (the pcap holds every window since $P started: only packets from now are summarised)"
fi
ros_last "$P" "/tool/bandwidth-test address=$C_IP protocol=udp direction=receive connection-count=1 duration=3s"
if [ -n "$pcap" ]; then
	$QC set "$P" --capture ether2=off >/dev/null 2>&1
	echo "tcpdump -nr <pcap> (flows, by count):"
	tcpdump -tt -nr "$pcap" 2>/dev/null | awk -v s="$since" '$1 >= s {print $3, $4, $5, $6}' |
		sort | uniq -c | sort -rn | head -6
	echo "tcpdump -nr <pcap> -v icmp (first):"
	tcpdump -tt -nr "$pcap" -v icmp 2>/dev/null | awk -v s="$since" '/^[0-9]+\.[0-9]+ / { on = ($1 >= s) } on' | head -3
	# Not deleted: QEMU keeps writing this file until the machine restarts
	# (a new start makes a new one), so removing it loses later captures.
	# It holds only what was captured while switched on, and stays local.
fi
add "$H" /ip/firewall/nat "chain=srcnat src-address=$C_IP/32 dst-address=$P_IP/32 action=accept comment=lab7-no-masq place-before=0"
get "$H" /ip/firewall/nat 'select(.chain=="srcnat") | {action, "src-address", "dst-address", "in-interface", dynamic}'
ros_last "$P" "/tool/bandwidth-test address=$C_IP protocol=udp direction=receive connection-count=1 duration=3s"

teardown
exit
