#!/bin/sh
# Host side of #7 phase 3, tier A: interface and tunnel admin between
# app-t3code on a RouterOS host and two RouterOS peers, the host itself (on
# the app bridge) and a second CHR beyond it. Runs on the lab machine with
# centrs and jq; prints a transcript (RouterOS commands and outputs,
# container outputs) to stdout. Each container step runs as node, then as
# root where root is the question.
#
#   sh tier-a.sh [run|teardown]
#
# Prerequisites: the tier U lab (README, "Phase 3"): two quickchr CHRs on one
# socket:: link, the host running the app, link addresses and the peer's
# route back to the app network.
#
# Run it only on throwaway lab routers and an app home you don't mind trusting
# to root: root in the container runs payload tools (openvpn, charon, nft)
# from /data, which node owns (README, tier R finding 3). While the run lasts
# the container runs an OpenVPN server on TCP 1194 that accepts any user and
# password (at most 50 s), and the host bypasses the app's masquerade for
# traffic from the container to the peer (one srcnat accept rule) and drops
# its conntrack entries for that VXLAN flow (UDP 4789). The run stops first
# if the peer already has an OpenVPN server on 1194 or an IPsec peer for the
# host's link address, if either router already uses VXLAN 42 or 43, if the
# peer already has an address in 10.77.77.0/24, or if the container already
# has links named l7<sid>*, an ipsec0, a charon or openvpn running, or the
# nft table, xfrm policy or ESP state or root qdisc the run would make, or
# if it cannot read one of those lists.
#
# Clean-up follows tier-r.sh: `run` journals every RouterOS item before it
# adds it, by a name or comment that carries the run's tag (teardown removes
# exactly the items with that value and checks none is left); every
# directory it makes in the container (published with the tag in .owner,
# removed only if it matches, after the processes launched from it, matched
# by their exact recorded argv, are stopped); the kernel objects the helper
# makes (links named l7<sid>... with alias lab7-<tag>, an nft table with the
# run's comment, an xfrm policy, ESP state and root qdisc keyed on <sid>:
# one net-rm entry, journalled once `clean` found none of them, before the
# first is made); the NAT bypass rule and its conntrack entries (one
# natbypass entry); the OpenVPN server; and the
# private secrets directory on this machine ($SD/*.sec). Secrets (the OpenVPN password, the IPsec PSK)
# reach a router as an uploaded .rsc that is imported and deleted, and the
# container as uploads into a 0700 directory of node's. Container calls
# whose reply was lost are waited out (75 s) before teardown starts; every
# background process in the container runs under `timeout -k 5` (at most 50 s).
# Teardown keeps what it could not undo in $STATE and fails; `teardown`
# replays it. Teardown also drops the host's conntrack entries for that
# VXLAN flow once the accept rule is gone, so no flow stays unmasqueraded.
# Not undone: the conntrack entries the run removed and the host's and
# peer's log lines.
#
# A container call whose reply was lost or unreadable (ctr status 254 or
# 255) is a missing measurement, not a result: the run goes on, but after
# teardown it says so and exits 1.
set -u
H=${H:-up016}            # quickchr name of the app host
P=${P:-peer7}            # quickchr name of the peer CHR
CTR=${CTR:-app-t3code}   # the app's container
DROP=${DROP:-pcie1/apps/t3code/t3code_root/tmp} # host path of the container's /tmp
P_IP=${P_IP:-172.31.77.2}  # peer, on the link
H_LINK=${H_LINK:-172.31.77.1} # host, on the link (what the masquerade shows the peer)
H_IP=${H_IP:-172.18.0.1}   # host, on the app bridge
C_IP=${C_IP:-172.18.0.2}   # container
SD=${XDG_STATE_HOME:-$HOME/.local/state}/tier-a
STATE=$SD/$H,$P.state # ",": quickchr names don't use it, so "$H," keys one host
here=$(cd "$(dirname "$0")" && pwd)
tag=$(date +%s)$(od -An -N2 -tu2 /dev/urandom | tr -dc 0-9)
out=$(mktemp)
lost="" # the container calls whose reply was lost or unreadable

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
# ctr [root] <subcommand> [args]: tier-a-ctr.sh in the container (tier-u.sh's
# ctr: base64 reply, status as the last line; 254 = undecodable, 255 = no reply)
ctr() {
	u="" run="sh -l"
	if [ "$1" = root ]; then
		u=" user=root" run="/usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root /bin/sh"
		shift
	fi
	printf '%s%s$ tier-a-ctr.sh %s\n' "$CTR" "$u" "$*"
	inflight
	centrs execute --quickchr "$H" --yes --timeout 65s \
		"/container/shell $CTR$u cmd=\"$run /tmp/tier-a-$tag/tier-a-ctr.sh b64 $*\"" --json </dev/null >"$out.b64" 2>&1
	landed "$out.b64" || die "could not record the reply's fate in $SD"
	if [ "$(jq -r .ok "$out.b64" 2>/dev/null)" != true ]; then
		jq -r '"ERROR: " + (.error.summary // "no JSON reply")' "$out.b64" 2>/dev/null || cat "$out.b64"
		lost="$lost $*"
		return 255
	fi
	jq -r .data.ret "$out.b64" | tr -d '\r\n ' | base64 -d >"$out.txt" 2>/dev/null || {
		cat "$out.txt"
		echo "ERROR: the reply is not valid base64"
		lost="$lost $*"
		return 254
	}
	rc=$(sed -n '$s/^rc=\([0-9]\{1,3\}\)$/\1/p' "$out.txt")
	if [ -z "$rc" ] || [ "$rc" -gt 255 ]; then
		cat "$out.txt"
		echo "ERROR: the reply has no exit status"
		lost="$lost $*"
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
# upload_ctr <journal>: tier-u.sh's: root copies the 0666 upload into a
# directory it makes now and the host checks the copy's SHA-256
upload_ctr() {
	up=/tmp/tier-a-up-$tag.sh hd=/tmp/tier-a-$tag
	want=$(sha256sum <"$here/tier-a-ctr.sh") || return 1
	want=${want%% *}
	echo "$H ctrrm root $tag $up $hd" >>"$1" || return 1
	centrs transfer --quickchr "$H" upload "$here/tier-a-ctr.sh" "$DROP/${up#/tmp/}" </dev/null >/dev/null 2>&1 || return 1
	# built in $hd.new (tag, then the copy), renamed into place: $hd never
	# exists without its tag, and rm-owned sweeps a $hd.new left halfway
	inflight
	centrs execute --quickchr "$H" --yes --timeout 65s \
		"/container/shell $CTR user=root cmd=\"umask 022; /usr/bin/test -f $up && /usr/bin/mkdir -m 755 $hd.new && echo $tag > $hd.new/.owner && /usr/bin/cp -P $up $hd.new/tier-a-ctr.sh && /usr/bin/test ! -L $hd.new/tier-a-ctr.sh && /usr/bin/mv -T --update=none-fail $hd.new $hd && /usr/bin/sha256sum $hd/tier-a-ctr.sh; /usr/bin/rm -f $up\"" \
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
		echo "$hd/tier-a-ctr.sh: sha256 '$got', expected $want: not running it"
		return 1
	}
}
undo() {
	case "$2" in
	ctrovs) # rest: <tag> <dir>: the OpenVPN server (root)
		helper || return 1
		ctr root ovsrv-stop $3 ;;
	ctrnet) # rest: <tag> <sid>: the run's links, nft table, xfrm policy, qdisc (root)
		helper || return 1
		ctr root net-rm $3 ;;
	localrm) # rest: <dir>: a private directory on this machine (secrets)
		case "$3" in "$SD"/*.sec) rm -rf -- "$3" ;; *) echo "not a secrets directory of this probe: $3"; false ;; esac ;;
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
	natbypass) # rest: <comment> <conntrack filter>: the accept rule, then the flow's conntrack
		# one entry, so the flush waits until the rule is confirmed gone: a
		# flush while the rule stays lets traffic remake unmasqueraded entries
		c=${3%% *} f=${3#* }
		ros "$1" "/ip/firewall/nat/remove [find where comment=\"$c\"]"
		ok || return 1
		n=$(count "$1" /ip/firewall/nat ".comment==\"$c\"") || return 1
		[ "$n" = 0 ] || {
			echo "$1: $n NAT rule(s) with comment $c left"
			return 1
		}
		ros "$1" "/ip/firewall/connection/remove [find where $f]"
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
	tdentry="$H ctrrm root $tag /tmp/tier-a-up-$tag.sh /tmp/tier-a-$tag"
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
		[ "$helper" = up ] && ctr root rm-owned "$tag" "/tmp/tier-a-up-$tag.sh" "/tmp/tier-a-$tag" ||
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
			echo "teardown INCOMPLETE: $(wc -l <"$STATE") entries kept in $STATE; fix the cause and run 'sh tier-a.sh teardown'"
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
	sed -n '2,53p' "$0"
	exit 2
	;;
esac

private_state
for s in "$SD/$H",*.state; do
	[ ! -e "$s" ] || [ "$s" = "$STATE" ] || die "$s exists: another run on $H did not clean up; run its teardown first"
done
(set -C && : >"$STATE") 2>/dev/null || die "$STATE exists: a previous run did not clean up; run 'sh tier-a.sh teardown' first"
trap teardown EXIT
jr "$H target $CTR $DROP"
trap 'exit 130' INT TERM

# sid: the tag's last six digits, for container link names (15 characters)
sid=$(printf '%s' "$tag" | tail -c 6)
sec=$SD/$H,$P.$tag.sec
jr "$H localrm $sec"
(umask 077 && mkdir "$sec") || die "could not create $sec"
# rnd <bytes>: hex; fails unless all of it arrived (no pipefail in sh)
rnd() { h=$(od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n') && [ "${#h}" = $(($1 * 2)) ] && printf '%s' "$h"; }
{ rnd 9 >"$sec/ovpn.pw" && rnd 16 >"$sec/psk"; } || die "could not write secrets"

# rsc <router> <name> <file>: journal, upload, import and delete a .rsc
# (how a secret reaches a router without a command line or the transcript)
rsc() {
	jr "$1 rmby /file name $2.rsc"
	centrs transfer --quickchr "$1" upload "$3" "$2.rsc" </dev/null >/dev/null 2>&1 || die "upload of $2.rsc to $1 failed"
	printf '%s> /import %s.rsc  (contents not shown: it holds a secret)\n' "$1" "$2"
	ex "$1" "/import $2.rsc"
	ok || {
		show
		die "/import $2.rsc failed on $1"
	}
	ros "$1" "/file/remove [find name=$2.rsc]"
}
# put <local> <container path>: upload into the container (lands 0666, here
# inside a 0700 directory of node's)
put() {
	centrs transfer --quickchr "$H" upload "$1" "$DROP/${2#/tmp/}" </dev/null >/dev/null 2>&1 || die "upload to $2 failed"
	echo "uploaded ${1##*/} to $2"
}

say "tier A on $H (host) and $P (peer), $(date -u +%Y-%m-%dT%H:%MZ)"
for r in "$H" "$P"; do get "$r" /system/resource '{version, "architecture-name", "board-name"}'; done
get "$H" /container "select(.name==\"$CTR\") | {name, \"image-id\": .\"image-id\"[0:12], interface, privileged}"
get "$H" /ip/firewall/nat 'select(.chain=="srcnat") | {action, "in-interface", "src-address", dynamic}'
none "$P" /interface/ovpn-server/server '(.port=="1194")'
none "$P" /ip/ipsec/peer "(.address==\"$H_LINK/32\")"
for r in "$H" "$P"; do none "$r" /interface/vxlan '(.vni=="42" or .vni=="43")'; done
none "$P" /ip/address '(.address | startswith("10.77.77."))'

upload_ctr "$STATE" || die "tier-a-ctr.sh: upload or check failed"
ctr root clean "$sid" || die "the container's tunnels must be this run's alone"
# journalled only now: net-rm would otherwise remove an object that clean
# found already there (a qdisc handle or xfrm mark can collide)
jr "$H ctrnet $tag $sid"
ctr info
ctr root info

say "what the kernel lets the container make: links, xfrm, /dev/ppp, nftables, tc"
jr "$H ctrrm node $tag /tmp/lab7m-n-$tag"
ctr links "$tag" "$sid" "/tmp/lab7m-n-$tag"
jr "$H ctrrm root $tag /tmp/lab7m-$tag"
ctr root links "$tag" "$sid" "/tmp/lab7m-$tag"

say "secrets for the container: a 0700 directory of node's"
SECD=/tmp/lab7a-$tag
jr "$H ctrrm node $tag $SECD"
ctr secrets "$tag" "$SECD" || die "could not make $SECD"

say "OpenVPN, the container as client: UDP to $P's ovpn-server, through the app's masquerade"
add "$P" /certificate name "name=lab7ca-$tag common-name=lab7ca-$tag key-usage=key-cert-sign,crl-sign days-valid=2"
ros "$P" "/certificate/sign lab7ca-$tag"
add "$P" /certificate name "name=lab7srv-$tag common-name=$P key-usage=digital-signature,key-encipherment,tls-server days-valid=2"
ros "$P" "/certificate/sign lab7srv-$tag ca=lab7ca-$tag"
add "$P" /ppp/profile name "name=lab7ovpn-$tag local-address=10.44.0.1 comment=lab7-$tag"
jr "$P rmby /ppp/secret name lab7-$tag"
printf '/ppp/secret/add name=lab7-%s password=%s service=ovpn profile=lab7ovpn-%s remote-address=10.44.0.50 comment=lab7-%s\n' \
	"$tag" "$(cat "$sec/ovpn.pw")" "$tag" "$tag" >"$sec/ovpn.rsc"
rsc "$P" "lab7ovpn-$tag" "$sec/ovpn.rsc"
add "$P" /interface/ovpn-server/server name "name=lab7ou-$tag port=1194 protocol=udp mode=ip certificate=lab7srv-$tag require-client-certificate=no auth=sha256 cipher=aes256-gcm default-profile=lab7ovpn-$tag comment=lab7-$tag disabled=no"
jr "$P rmby /file name lab7ca-$tag.crt"
ros "$P" "/certificate/export-certificate lab7ca-$tag file-name=lab7ca-$tag"
centrs transfer --quickchr "$P" download "lab7ca-$tag.crt" "$sec/ca.crt" </dev/null >/dev/null 2>&1 || die "could not fetch the CA"
printf 'lab7-%s\n%s\n' "$tag" "$(cat "$sec/ovpn.pw")" >"$sec/ovpn.auth"
put "$sec/ca.crt" "$SECD/ca.crt"
put "$sec/ovpn.auth" "$SECD/ovpn.auth"
jr "$H ctrrm node $tag /tmp/lab7oc-n-$tag"
ctr ovpn-client "$tag" "$SECD" "/tmp/lab7oc-n-$tag" "$P_IP" 10.44.0.1
jr "$H ctrrm root $tag /tmp/lab7oc-$tag"
ctr root ovpn-client "$tag" "$SECD" "/tmp/lab7oc-$tag" "$P_IP" 10.44.0.1
say "OpenVPN as node, on a tun root made for node (root runs once, node runs the tunnel)"
ctr root tun-make "$tag" "$sid" 10.44.0.50/24 || die "tun-make failed"
jr "$H ctrrm node $tag /tmp/lab7oc-t-$tag"
ctr ovpn-client "$tag" "$SECD" "/tmp/lab7oc-t-$tag" "$P_IP" 10.44.0.1 "l7${sid}t"
ctr root net-rm "$tag" "$sid"
printf '%s> /log/print where topics~"ovpn"\n' "$P"
centrs retrieve --quickchr "$P" /log --format json </dev/null 2>&1 |
	jq -r --arg t "$tag" '.data[]? | select((.topics | test("ovpn")) and (.message | test("lab7-" + $t))) | .message' | tail -8

say "OpenVPN, $H as client: TCP to an OpenVPN server in the container"
jr "$H ctrrm root $tag /tmp/lab7os-$tag"
jr "$H ctrovs $tag /tmp/lab7os-$tag"
if ctr root ovsrv-start "$tag" "/tmp/lab7os-$tag"; then
	# the container's server accepts any user and password
	add "$H" /interface/ovpn-client name "name=lab7oc-$tag connect-to=$C_IP port=1194 protocol=tcp mode=ip user=lab7 password=lab7 cipher=aes256-gcm auth=sha256 verify-server-certificate=no add-default-route=no comment=lab7-$tag"
	sleep 8
	ros "$H" "/interface/ovpn-client/monitor lab7oc-$tag once"
	ros "$H" "/ping 10.46.0.1 count=3"
	ros "$H" "/interface/ovpn-client/remove [find name=lab7oc-$tag]"
	ctr root ovsrv-stop "$tag" "/tmp/lab7os-$tag"
else
	echo "the OpenVPN server did not start"
fi

say "IPsec IKEv2 (PSK), the container as initiator to $P, through the app's masquerade"
add "$P" /interface/bridge name "name=lab7lo-$tag protocol-mode=none comment=lab7-$tag"
add "$P" /ip/address comment "address=10.77.77.1/24 interface=lab7lo-$tag comment=lab7-$tag"
add "$P" /ip/ipsec/profile name "name=lab7-$tag hash-algorithm=sha256 enc-algorithm=aes-256 dh-group=modp2048"
add "$P" /ip/ipsec/proposal name "name=lab7-$tag auth-algorithms=sha256 enc-algorithms=aes-256-cbc pfs-group=none"
# the app's masquerade: the peer sees the host's link address
add "$P" /ip/ipsec/peer name "name=lab7-$tag address=$H_LINK/32 exchange-mode=ike2 profile=lab7-$tag passive=yes comment=lab7-$tag"
jr "$P rmby /ip/ipsec/identity comment lab7-$tag"
printf '/ip/ipsec/identity/add peer=lab7-%s auth-method=pre-shared-key secret=%s remote-id=address:%s comment=lab7-%s\n' \
	"$tag" "$(cat "$sec/psk")" "$C_IP" "$tag" >"$sec/ipsec.rsc"
rsc "$P" "lab7ipsec-$tag" "$sec/ipsec.rsc"
add "$P" /ip/ipsec/policy comment "src-address=10.77.77.0/24 dst-address=$C_IP/32 tunnel=yes peer=lab7-$tag proposal=lab7-$tag comment=lab7-$tag"
put "$sec/psk" "$SECD/psk"
jr "$H ctrrm node $tag /tmp/lab7ip-n-$tag"
ctr ipsec "$tag" "$SECD" "/tmp/lab7ip-n-$tag" "$P_IP" "$C_IP" 10.77.77.0/24 10.77.77.1
jr "$H ctrrm root $tag /tmp/lab7ip-$tag"
ctr root ipsec "$tag" "$SECD" "/tmp/lab7ip-$tag" "$P_IP" "$C_IP" 10.77.77.0/24 10.77.77.1
printf '%s> /log/print where topics~"ipsec"\n' "$P"
centrs retrieve --quickchr "$P" /log --format json </dev/null 2>&1 |
	jq -r --arg t "$tag" '.data[]? | select((.topics | test("ipsec")) and (.message | test("lab7-" + $t))) | .message' | tail -6

say "VXLAN to $H (on the app bridge)"
add "$H" /interface/vxlan name "name=lab7vx-$tag vni=42 port=4789 comment=lab7-$tag"
add "$H" /interface/vxlan/vteps comment "interface=lab7vx-$tag remote-ip=$C_IP comment=lab7-$tag"
add "$H" /ip/address comment "address=10.42.0.1/30 interface=lab7vx-$tag comment=lab7-$tag"
ctr vxlan "$tag" "$sid" h 42 "$H_IP" 10.42.0.2/30 10.42.0.1
ctr root vxlan "$tag" "$sid" h 42 "$H_IP" 10.42.0.2/30 10.42.0.1

say "VXLAN to $P (beyond $H): first through the app's masquerade, then past it"
add "$P" /interface/vxlan name "name=lab7vx-$tag vni=43 port=4789 comment=lab7-$tag"
add "$P" /interface/vxlan/vteps comment "interface=lab7vx-$tag remote-ip=$C_IP comment=lab7-$tag"
add "$P" /ip/address comment "address=10.43.0.1/30 interface=lab7vx-$tag comment=lab7-$tag"
ctr root vxlan "$tag" "$sid" p 43 "$P_IP" 10.43.0.2/30 10.43.0.1
get "$P" /interface/vxlan/fdb "select(.interface==\"lab7vx-$tag\") | {\"remote-ip\", \"mac-address\"}"
# the masquerade's conntrack entries outlive the rule change: VXLAN keeps
# each inner flow on one source port, so they never go idle long enough
# (src-address and dst-address hold no port here: exact comparisons)
ctf="protocol=udp and src-address=$C_IP and dst-address=$P_IP and dst-port=4789"
# one journal entry for the rule and the flow's conntrack: teardown flushes
# only once the rule is confirmed gone, so nothing made under the bypass
# stays unmasqueraded
jr "$H natbypass lab7-$tag $ctf"
nat="chain=srcnat action=accept src-address=$C_IP dst-address=$P_IP place-before=0 comment=lab7-$tag"
printf '%s> /ip/firewall/nat/add %s\n' "$H" "$nat"
ex "$H" "/ip/firewall/nat/add $nat"
show
ok || die "/ip/firewall/nat/add failed on $H"
ros "$H" "/ip/firewall/connection/remove [find where $ctf]"
# the removal isn't immediate: count until none is left (at most 10 s)
ctn() { ex "$H" ":put [:len [/ip/firewall/connection/find where $ctf]]" && ok && n=$(jq -r '.data.ret // .data' "$out" | tr -d '\r\n ') && [ "$n" = 0 ]; }
i=0 n=""
if ok; then
	until ctn || [ "$i" -ge 10 ]; do
		sleep 1
		i=$((i + 1))
	done
fi
if [ "$n" = 0 ]; then
	echo "conntrack entries for the flow: 0 (after ${i} s)"
	ctr root vxlan "$tag" "$sid" p 43 "$P_IP" 10.43.0.2/30 10.43.0.1
	get "$P" /interface/vxlan/fdb "select(.interface==\"lab7vx-$tag\") | {\"remote-ip\", \"mac-address\"}"
	get "$H" /ip/firewall/nat "select(.comment==\"lab7-$tag\") | {action, packets, bytes}"
else
	echo "INCONCLUSIVE: the flow's conntrack entries are not gone (last count: ${n:-none}); second VXLAN attempt skipped"
	lost="$lost (conntrack reset)"
fi

teardown
td=$?
if [ -n "$lost" ]; then
	printf '\nINCOMPLETE RUN: no result for:%s\n' "$lost"
	exit 1
fi
exit "$td"
