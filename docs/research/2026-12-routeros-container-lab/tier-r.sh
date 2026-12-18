#!/bin/sh
# Host side of #7 phase 3, tier R: raw-socket protocols between app-t3code on
# a RouterOS host and two RouterOS peers, the host itself (on the app bridge,
# L2-adjacent) and a second CHR beyond it. Runs on the lab machine with
# centrs and jq; prints a transcript (RouterOS commands and outputs,
# container outputs) to stdout. Each container step runs as node, then as
# root where root is the question.
#
#   sh tier-r.sh [run|teardown]
#
# Prerequisites: the tier U lab (README, "Phase 3"): two quickchr CHRs on one
# socket:: link, the host running the app, link addresses and the peer's
# route back to the app network.
#
# Clean-up is tier-u.sh's: `run` records every item it adds (by RouterOS id
# or by a name or comment it chose), every setting it changes (with its value
# before) and every directory it makes in the container, in $STATE (in a
# private directory), and undoes exactly those at the end, also on an error
# or an interrupt. Container directories carry the run's tag in a .owner
# file and are removed only if it matches. Teardown keeps the entries it
# could not undo in $STATE (and fails); `teardown` replays them. What it
# can't undo: the host's /ip/neighbor rows for the container's announcements,
# which age out by themselves (LLDP TTL 120 s), and the DHCP server's offer,
# which makes no lease.
set -u
H=${H:-up016}            # quickchr name of the app host
P=${P:-peer7}            # quickchr name of the peer CHR
CTR=${CTR:-app-t3code}   # the app's container
BR=${BR:-internal}       # the app's bridge on the host
DROP=${DROP:-pcie1/apps/t3code/t3code_root/tmp} # host path of the container's /tmp
P_IP=${P_IP:-172.31.77.2}  # peer, on the link
H_IP=${H_IP:-172.18.0.1}   # host, on the app bridge
C_IP=${C_IP:-172.18.0.2}   # container
SD=${XDG_STATE_HOME:-$HOME/.local/state}/tier-r
STATE=$SD/$H-$P.state
here=$(cd "$(dirname "$0")" && pwd)
tag=$(date +%s)$(od -An -N2 -tu2 /dev/urandom | tr -dc 0-9)
out=$(mktemp)

say() { printf '\n## %s\n' "$*"; }
die() {
	printf '\nABORT: %s\n' "$*"
	exit 1
}
ex() { centrs execute --quickchr "$1" --yes --timeout 60s "$2" --json </dev/null >"$out" 2>&1; }
retr() { centrs retrieve --quickchr "$1" "$2" --format json </dev/null >"$out" 2>&1; }
show() { jq -c 'if .ok then (.data | if type=="object" and has("ret") then .ret else . end) else {error: .error.summary} end' "$out"; }
ok() { [ "$(jq -r .ok "$out" 2>/dev/null)" = true ]; }
jr() { echo "$*" >>"$STATE" || die "could not write $STATE"; }
ros() {
	printf '%s> %s\n' "$1" "$2"
	ex "$1" "$2"
	show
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
# ctr [root] <subcommand> [args]: tier-r-ctr.sh in the container (tier-u.sh's
# ctr: base64 reply, status as the last line; 254 = undecodable, 255 = no reply)
ctr() {
	u="" run="sh -l"
	if [ "$1" = root ]; then
		u=" user=root" run="/usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root /bin/sh"
		shift
	fi
	printf '%s%s$ tier-r-ctr.sh %s\n' "$CTR" "$u" "$*"
	centrs execute --quickchr "$H" --yes --timeout 65s \
		"/container/shell $CTR$u cmd=\"$run /tmp/tier-r-$tag/tier-r-ctr.sh b64 $*\"" --json </dev/null >"$out.b64" 2>&1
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
both() { # both <subcommand> [args]: as node, then as root
	ctr "$@"
	ctr root "$@"
}
# upload_ctr <journal>: tier-u.sh's: root copies the 0666 upload into a
# directory it makes now and the host checks the copy's SHA-256
upload_ctr() {
	up=/tmp/tier-r-up-$tag.sh hd=/tmp/tier-r-$tag
	want=$(sha256sum <"$here/tier-r-ctr.sh") || return 1
	want=${want%% *}
	echo "$H ctrrm root $tag $up $hd" >>"$1" || return 1
	centrs transfer --quickchr "$H" upload "$here/tier-r-ctr.sh" "$DROP/${up#/tmp/}" </dev/null >/dev/null 2>&1 || return 1
	centrs execute --quickchr "$H" --yes --timeout 65s \
		"/container/shell $CTR user=root cmd=\"umask 022; /usr/bin/test -f $up && /usr/bin/mkdir -m 755 $hd && (echo $tag > $hd/.owner || /usr/bin/rmdir $hd) && /usr/bin/test -f $hd/.owner && /usr/bin/cp -P $up $hd/tier-r-ctr.sh && /usr/bin/test ! -L $hd/tier-r-ctr.sh && /usr/bin/sha256sum $hd/tier-r-ctr.sh; /usr/bin/rm -f $up\"" \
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
		echo "$hd/tier-r-ctr.sh: sha256 '$got', expected $want: not running it"
		return 1
	}
}
undo() {
	case "$2" in
	ctrospf) # rest: <tag> <dir>
		helper && ctr root ospf-stop $3 ;;
	ctrrm) # rest: <user> <tag> <path>...
		helper || return 1
		if [ "${3%% *}" = root ]; then ctr root rm-owned ${3#* }; else ctr rm-owned ${3#* }; fi ;;
	rm) # rest: <menu> <id>; an item already gone counts as removed
		ros "$1" "${3% *}/remove ${3##* }"
		ok || jq -e '.error.summary // "" | test("no such item")' "$out" >/dev/null ;;
	cmd)
		ros "$1" "$3"
		ok ;;
	*)
		echo "unknown journal entry: $*"
		return 1 ;;
	esac
}
helper() {
	case "$helper" in
	up) return 0 ;;
	failed) return 1 ;;
	esac
	tag=$tag-td
	tdentry="$H ctrrm root $tag /tmp/tier-r-up-$tag.sh /tmp/tier-r-$tag"
	if upload_ctr "$STATE"; then helper=up; else
		helper=failed
		return 1
	fi
}
teardown() {
	trap - EXIT INT TERM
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
	if [ -n "$helper" ] && grep -qxF "$tdentry" "$STATE"; then
		[ "$helper" = up ] && ctr root rm-owned "$tag" "/tmp/tier-r-up-$tag.sh" "/tmp/tier-r-$tag" ||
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
			echo "teardown INCOMPLETE: $(wc -l <"$STATE") entries kept in $STATE; fix the cause and run 'sh tier-r.sh teardown'"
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
private_state() {
	mkdir -p -m 700 "$SD" || die "could not create $SD"
	[ -d "$SD" ] && [ ! -L "$SD" ] && [ -O "$SD" ] && [ "$(stat -c %a "$SD")" = 700 ] ||
		die "$SD must be a directory of mine with mode 0700"
	[ ! -e "$STATE" ] || { [ -f "$STATE" ] && [ ! -L "$STATE" ] && [ -O "$STATE" ]; } ||
		die "$STATE is not a plain file of mine"
	exec 9>"$SD/$H-$P.lock" || die "could not open the lock"
	flock -n 9 || die "another run or teardown for $H and $P is going on"
}
# none <router> <menu> <jq filter>: stop if a matching item already exists
none() {
	retr "$1" "$2"
	ok || die "could not read $2 on $1"
	jq -e ".data[]? | select($3)" "$out" >/dev/null && die "$2 on $1 already has an item matching $3: not touching it"
	return 0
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
(set -C && : >"$STATE") 2>/dev/null || die "$STATE exists: a previous run did not clean up; run 'sh tier-r.sh teardown' first"
trap teardown EXIT
trap 'exit 130' INT TERM

say "tier R on $H (host) and $P (peer), $(date -u +%Y-%m-%dT%H:%MZ)"
for r in "$H" "$P"; do get "$r" /system/resource '{version, "architecture-name", "board-name"}'; done
get "$H" /container "select(.name==\"$CTR\") | {name, \"image-id\": .\"image-id\"[0:12], interface}"
get "$H" /ip/neighbor/discovery-settings '{"discover-interface-list", protocol, mode}'
retr "$H" /ipv6/address
H_LL=$(jq -r --arg b "$BR" '.data[]? | select(.interface==$b and (.address | startswith("fe80"))) | .address | sub("/.*"; "")' "$out" | head -1)
[ -n "$H_LL" ] || die "no link-local address on $BR"
echo "$H: $BR link-local $H_LL"
# The host's OSPF, DHCP and PPPoE must be this run's alone.
for r in "$H" "$P"; do none "$r" /routing/ospf/instance 'true'; done
none "$H" /ip/dhcp-server "(.interface==\"$BR\")"
none "$H" /interface/pppoe-server/server "(.interface==\"$BR\")"

upload_ctr "$STATE" || die "tier-r-ctr.sh: upload or check failed"
ctr info
ctr root info

say "ICMP: ping, traceroute, mtr"
both icmp "$P_IP" "$H_IP"

say "ARP and IPv6 ND toward the host"
both l2 "$H_IP" "$H_LL"

say "nmap SYN scan of the host and the peer"
both syn "$H_IP" "$P_IP"

say "live capture of what the host announces on $BR (as root; as node first, refused)"
jr "$H ctrrm node $tag /tmp/lab7cap-n-$tag"
ctr capture "$tag" "/tmp/lab7cap-n-$tag"
jr "$H ctrrm root $tag /tmp/lab7cap-$tag"
ctr root capture "$tag" "/tmp/lab7cap-$tag"
[ $? = 3 ] && die "/tmp/lab7cap-$tag exists: not this run's"

say "the container announces itself: MNDP (UDP) as node, LLDP (raw) as node and as root"
ctr announce mndp "lab7-mndp-$tag"
ctr announce lldp "lab7-lldp-node-$tag"
ctr root announce lldp "lab7-lldp-root-$tag"
sleep 2
get "$H" /ip/neighbor "select(.address==\"$C_IP\") | {interface, identity, platform, \"system-description\", \"discovered-by\"}"

say "DHCP discover against a server on $BR (discover only: no lease is made)"
add "$H" /ip/pool "name=lab7p-$tag ranges=172.18.0.200-172.18.0.210 comment=lab7-$tag"
add "$H" /ip/dhcp-server "name=lab7d-$tag interface=$BR address-pool=lab7p-$tag lease-time=10m comment=lab7-$tag"
add "$H" /ip/dhcp-server/network "address=172.18.0.0/24 gateway=$H_IP comment=lab7-$tag"
both dhcp

say "PPPoE discovery against a server on $BR"
add "$H" /interface/pppoe-server/server "interface=$BR service-name=lab7-$tag disabled=no"
both pppoe

say "OSPF: BIRD in the container, the host on $BR and ether2, the peer on ether2"
add "$P" /ip/route "dst-address=10.77.77.0/24 blackhole comment=lab7-$tag"
add "$H" /routing/ospf/instance "name=o16-$tag version=2 router-id=$H_IP comment=lab7-$tag"
add "$H" /routing/ospf/area "name=a16-$tag instance=o16-$tag area-id=0.0.0.0 comment=lab7-$tag"
add "$H" /routing/ospf/interface-template "area=a16-$tag interfaces=$BR,ether2 type=broadcast comment=lab7-$tag"
add "$P" /routing/ospf/instance "name=o7-$tag version=2 router-id=$P_IP redistribute=static comment=lab7-$tag"
add "$P" /routing/ospf/area "name=a7-$tag instance=o7-$tag area-id=0.0.0.0 comment=lab7-$tag"
add "$P" /routing/ospf/interface-template "area=a7-$tag interfaces=ether2 type=broadcast comment=lab7-$tag"
jr "$H ctrrm node $tag /tmp/lab7ospf-n-$tag"
ctr ospf-node "$tag" "/tmp/lab7ospf-n-$tag"
jr "$H ctrrm root $tag /tmp/lab7ospf-$tag"
jr "$H ctrospf $tag /tmp/lab7ospf-$tag"
ctr root ospf-start "$tag" "/tmp/lab7ospf-$tag" "$C_IP"
case $? in
0) ;;
3) die "/tmp/lab7ospf-$tag exists: not this run's" ;;
*) die "BIRD (root) did not start" ;;
esac
echo "waiting 55 s for the adjacencies (broadcast wait time 40 s)"
sleep 55
ctr root ospf-show "/tmp/lab7ospf-$tag"
for r in "$H" "$P"; do
	get "$r" /routing/ospf/neighbor '{address, "router-id", state}'
	get "$r" /ip/route 'select(.ospf=="true") | {"dst-address", gateway, active}'
done
ctr root ospf-stop "$tag" "/tmp/lab7ospf-$tag"

say "file capabilities: root grants copies once, node uses them"
jr "$H ctrrm root $tag /opt/lab7caps-$tag /data/lab7caps-$tag"
ctr root caps-grant "$tag" "/opt/lab7caps-$tag" "/data/lab7caps-$tag"
[ $? = 3 ] && die "a lab7caps-$tag directory exists: not this run's"
ctr caps-use "/opt/lab7caps-$tag" "/data/lab7caps-$tag" "$H_IP" "$H_LL"

teardown
exit
