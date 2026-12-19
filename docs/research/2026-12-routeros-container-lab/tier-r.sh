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
# Run it only on throwaway lab routers and an app home you don't mind trusting
# to root: root in the container runs (and, for the file-capability test,
# copies) payload tools from /data, which node owns, so whatever node left
# there runs as root (README, tier R finding 3). The DHCP and PPPoE servers it
# adds answer on the host's whole app bridge ($BR) while they exist; the run
# stops first if that bridge already has a DHCP server, a DHCP network for
# 172.18.0.0/24 or a PPPoE server, if either router has an OSPF instance, or
# if the container already runs a BIRD or has proto bird routes (root's
# ospf-stop flushes those). One run or teardown at a time per host ($H.lock),
# and no fresh run while another peer's journal for the host is left.
#
# Clean-up follows tier-u.sh: `run` records every RouterOS item before it
# adds it, by a name, comment or service name that carries the run's tag
# (teardown removes exactly the items with that value and checks none is
# left), and every directory it makes in the container, in $STATE (in a
# private directory), and undoes exactly those at the end, also on an error
# or an interrupt. Container directories are published with the run's tag
# in .owner (built as <dir>.new, then renamed) and removed only if it
# matches; a container call whose reply was lost is waited out (75 s) before
# teardown starts, and a path a step still works on stays pending. BIRD is
# stopped and checked by its exact argv. Teardown keeps the entries it
# could not undo in $STATE (and fails); `teardown` replays them, and refuses
# if CTR or DROP differ from what the journal recorded, or if it records
# none. What it can't undo: the host's /ip/neighbor rows for the container's announcements,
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
STATE=$SD/$H,$P.state # ",": quickchr names don't use it, so "$H," keys one host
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
# add <router> <menu> <key> <args>: journal the item by <key>'s value in
# <args> (it must carry the run's tag), then add it; stop on failure. Teardown
# removes exactly the items whose <key> has that value, and checks none is left.
add() {
	v=$(printf '%s\n' "$4" | tr ' ' '\n' | sed -n "s/^$3=//p")
	case "$v" in *"$tag"*) ;; *) die "add $2: $3 has no run tag" ;; esac
	jr "$1 rmby $2 $3 $v"
	printf '%s> %s/add %s\n' "$1" "$2" "$4"
	ex "$1" "$2/add $4"
	show
	ok || die "$2/add failed on $1"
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
	inflight
	centrs execute --quickchr "$H" --yes --timeout 65s \
		"/container/shell $CTR$u cmd=\"$run /tmp/tier-r-$tag/tier-r-ctr.sh b64 $*\"" --json </dev/null >"$out.b64" 2>&1
	landed "$out.b64" || die "could not record the reply's fate in $SD"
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
# inflight / landed <reply>: a container command is in flight ($SD/...cur)
# from its dispatch until a successful reply lands. A call without one (a
# timeout, an error that may be RouterOS's own timeout, an interrupt) moves
# its time to ...lost, which only teardown's quiesce clears, after waiting:
# every step is sized well under RouterOS's 60 s reply limit, so 75 s after
# the latest lost call nothing of it can still run. A later successful call
# doesn't clear an earlier loss.
inflight() { date +%s >"$SD/$H,$P.cur" || die "could not write the in-flight mark"; }
landed() {
	# a failure here stops dispatching (callers die): the next call would
	# overwrite .cur, the only record of this one
	if [ "$(jq -r .ok "$1" 2>/dev/null)" = true ]; then
		rm -f "$SD/$H,$P.cur"
	else
		mv -f "$SD/$H,$P.cur" "$SD/$H,$P.lost"
	fi
}
quiesce() {
	# a .cur left by an interrupt counts as lost too; take the latest time
	t0=$(cat "$SD/$H,$P.cur" "$SD/$H,$P.lost" 2>/dev/null | sort -n | tail -1)
	[ -n "$t0" ] || return 0
	now=$(date +%s)
	case "$t0" in *[!0-9]*) t0=$now ;; esac
	w=$((t0 + 75 - now))
	if [ "$w" -gt 0 ]; then
		echo "a container command's reply was lost: waiting ${w} s for it to finish"
		sleep "$w"
	fi
	rm -f "$SD/$H,$P.cur" "$SD/$H,$P.lost"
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
	# built in $hd.new (tag, then the copy), renamed into place: $hd never
	# exists without its tag, and rm-owned sweeps a $hd.new left halfway
	inflight
	centrs execute --quickchr "$H" --yes --timeout 65s \
		"/container/shell $CTR user=root cmd=\"umask 022; /usr/bin/test -f $up && /usr/bin/mkdir -m 755 $hd.new && echo $tag > $hd.new/.owner && /usr/bin/cp -P $up $hd.new/tier-r-ctr.sh && /usr/bin/test ! -L $hd.new/tier-r-ctr.sh && /usr/bin/mv -T --update=none-fail $hd.new $hd && /usr/bin/sha256sum $hd/tier-r-ctr.sh; /usr/bin/rm -f $up\"" \
		--json </dev/null >"$out" 2>&1
	landed "$out" || die "could not record the reply's fate in $SD"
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
	ctrospf) # rest: <user> <tag> <dir>
		helper || return 1
		if [ "${3%% *}" = root ]; then ctr root ospf-stop ${3#* }; else ctr ospf-stop ${3#* }; fi ;;
	ctrrm) # rest: <user> <tag> <path>...
		helper || return 1
		if [ "${3%% *}" = root ]; then ctr root rm-owned ${3#* }; else ctr rm-owned ${3#* }; fi ;;
	rmby) # rest: <menu> <key> <value>: remove the items whose <key> is <value>, then check
		set -- "$1" $3
		ros "$1" "$2/remove [find where $3=\"$4\"]"
		ok || return 1
		n=$(count "$1" "$2" ".\"$3\"==\"$4\"") || return 1
		[ "$n" = 0 ] || {
			echo "$1: $n item(s) in $2 with $3=$4 left"
			return 1
		} ;;
	cmd)
		ros "$1" "$3"
		ok ;;
	target) # rest: <container> <drop path>: checked before the replay, re-added at the end while anything is left
		return 0 ;;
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
	# the journal is bound to the container and drop path it was recorded
	# for; an empty one (interrupted before the record) has nothing to send
	tl=$(grep -m1 '^[^ ]* target ' "$STATE")
	case $? in 0 | 1) ;; *)
		echo "teardown FAILED: could not read $STATE; nothing undone"
		return 1 ;;
	esac
	if [ -s "$STATE" ] && [ -z "$tl" ]; then
		echo "teardown REFUSED: $STATE has entries but no target record; check which container it is for and add the line '$H target <container> <drop path>' at its top"
		return 1
	fi
	if [ -n "$tl" ] && [ "${tl#* target }" != "$CTR $DROP" ]; then
		echo "teardown REFUSED: $STATE is for container and drop path ${tl#* target }, not $CTR $DROP; rerun with CTR and DROP set to match"
		return 1
	fi
	say "teardown (undo $STATE, last first)"
	quiesce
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
	# keep the binding while anything is left (written last, so first again)
	if [ -s "$left" ] && [ -n "$tl" ]; then echo "$tl" >>"$left" || bad=1; fi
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
	case $H$P in *[,/]* | "") die "H and P must be set, without ',' or '/'" ;; esac
	# files of an older tier-r.sh ("$H-$P.*", any peer): finished only by the
	# version that wrote them (356a47d or earlier), never migrated by this one
	for s in "$SD/$H"-*.state "$SD/$H"-*.cur "$SD/$H"-*.lost; do
		[ -e "$s" ] || continue
		case ${s##*/} in *,*) continue ;; esac
		die "$s is from an older tier-r.sh: run its teardown with the tier-r.sh of 356a47d or earlier; this one leaves it alone"
	done
	exec 9>"$SD/$H.lock" || die "could not open the lock"
	flock -n 9 || die "another run or teardown on $H is going on"
}
# count <router> <menu> <jq filter>: how many items match; fails unless the
# reply is a list (an empty menu is []), so a failed read never counts as 0
count() {
	retr "$1" "$2"
	ok || return 1
	jq -e "if (.data | type) == \"array\" then [.data[] | select($3)] | length else error(\"not a list\") end" "$out" 2>/dev/null
}
# none <router> <menu> <jq filter>: stop unless the menu is read and nothing matches
none() {
	n=$(count "$1" "$2" "$3") || die "could not read $2 on $1"
	[ "$n" = 0 ] || die "$2 on $1 already has $n item(s) matching $3: not touching it"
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
	sed -n '2,40p' "$0"
	exit 2
	;;
esac

private_state
for s in "$SD/$H",*.state; do
	[ ! -e "$s" ] || [ "$s" = "$STATE" ] || die "$s exists: another run on $H did not clean up; run its teardown first"
done
(set -C && : >"$STATE") 2>/dev/null || die "$STATE exists: a previous run did not clean up; run 'sh tier-r.sh teardown' first"
trap teardown EXIT
jr "$H target $CTR $DROP"
trap 'exit 130' INT TERM

say "tier R on $H (host) and $P (peer), $(date -u +%Y-%m-%dT%H:%MZ)"
for r in "$H" "$P"; do get "$r" /system/resource '{version, "architecture-name", "board-name"}'; done
get "$H" /container "select(.name==\"$CTR\") | {name, \"image-id\": .\"image-id\"[0:12], interface}"
get "$H" /ip/neighbor/discovery-settings '{"discover-interface-list", "discover-interval", protocol, mode}'
retr "$H" /ipv6/address
H_LL=$(jq -r --arg b "$BR" '.data[]? | select(.interface==$b and (.address | startswith("fe80"))) | .address | sub("/.*"; "")' "$out" | head -1)
[ -n "$H_LL" ] || die "no link-local address on $BR"
echo "$H: $BR link-local $H_LL"
# The host's OSPF, DHCP and PPPoE must be this run's alone.
for r in "$H" "$P"; do none "$r" /routing/ospf/instance 'true'; done
none "$H" /ip/dhcp-server "(.interface==\"$BR\")"
none "$H" /ip/dhcp-server/network '(.address=="172.18.0.0/24")'
none "$H" /interface/pppoe-server/server "(.interface==\"$BR\")"

upload_ctr "$STATE" || die "tier-r-ctr.sh: upload or check failed"
ctr root clean || die "the container's BIRD routes must be this run's alone"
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
add "$H" /ip/pool comment "name=lab7p-$tag ranges=172.18.0.200-172.18.0.210 comment=lab7-$tag"
add "$H" /ip/dhcp-server comment "name=lab7d-$tag interface=$BR address-pool=lab7p-$tag lease-time=10m comment=lab7-$tag"
add "$H" /ip/dhcp-server/network comment "address=172.18.0.0/24 gateway=$H_IP comment=lab7-$tag"
both dhcp

say "PPPoE discovery against a server on $BR"
add "$H" /interface/pppoe-server/server service-name "interface=$BR service-name=lab7-$tag disabled=no"
both pppoe

say "OSPF: BIRD in the container, the host on $BR and ether2, the peer on ether2"
# The peer's fixture prefix sits on a loopback bridge, a passive interface
# in the area: OSPF carries it without redistributing any other route.
add "$P" /interface/bridge name "name=lab7lo-$tag protocol-mode=none comment=lab7-$tag"
add "$P" /ip/address comment "address=10.77.77.1/24 interface=lab7lo-$tag comment=lab7-$tag"
add "$H" /routing/ospf/instance name "name=o16-$tag version=2 router-id=$H_IP comment=lab7-$tag"
add "$H" /routing/ospf/area name "name=a16-$tag instance=o16-$tag area-id=0.0.0.0 comment=lab7-$tag"
add "$H" /routing/ospf/interface-template comment "area=a16-$tag interfaces=$BR,ether2 type=broadcast comment=lab7-$tag"
add "$P" /routing/ospf/instance name "name=o7-$tag version=2 router-id=$P_IP comment=lab7-$tag"
add "$P" /routing/ospf/area name "name=a7-$tag instance=o7-$tag area-id=0.0.0.0 comment=lab7-$tag"
add "$P" /routing/ospf/interface-template comment "area=a7-$tag interfaces=ether2 type=broadcast comment=lab7-$tag"
add "$P" /routing/ospf/interface-template comment "area=a7-$tag interfaces=lab7lo-$tag passive comment=lab7-$tag-lo"
# BIRD's stop is journalled after its directory, so teardown stops it first;
# rm-owned refuses a directory whose BIRD (found in /proc) is still running
jr "$H ctrrm node $tag /tmp/lab7ospf-n-$tag"
jr "$H ctrospf node $tag /tmp/lab7ospf-n-$tag"
ctr ospf-node "$tag" "/tmp/lab7ospf-n-$tag"
jr "$H ctrrm root $tag /tmp/lab7ospf-$tag"
jr "$H ctrospf root $tag /tmp/lab7ospf-$tag"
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
ctr root ospf-stop "$tag" "/tmp/lab7ospf-$tag" || echo "BIRD (root) not confirmed stopped: teardown tries again"

say "file capabilities: root grants copies once, node uses them"
jr "$H ctrrm root $tag /opt/lab7caps-$tag /data/lab7caps-$tag"
ctr root caps-grant "$tag" "/opt/lab7caps-$tag" "/data/lab7caps-$tag"
[ $? = 3 ] && die "a lab7caps-$tag directory exists: not this run's"
ctr caps-use "/opt/lab7caps-$tag" "/data/lab7caps-$tag" "$H_IP" "$H_LL"

teardown
exit
