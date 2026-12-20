#!/bin/sh
# Container side of #7 phase 3, tier A (interface and tunnel admin). Runs
# inside app-t3code through /container/shell; tier-a.sh uploads it and calls
# one subcommand at a time, each well under RouterOS's ~60 s reply limit,
# as node and, where root is the question, again as root.
#
# Root gets a clean environment and a system PATH from tier-a.sh, so it
# names the payload tools by their full path ($T). Those tools live under
# /data, which node owns: root running them trusts node, which in this lab
# is the probe itself (README, tier R finding 3). Every directory a step
# writes is published with the run's tag in .owner (newdir) and removed
# only if the tag matches (rm-owned).
#
# Kernel objects this script makes itself, and net-rm removes (tier-a.sh
# journals it once `clean` has found none of them, before the first is
# made, so teardown always runs it and never removes an older object):
#   links      named l7<sid>..., given the alias lab7-<tag> right after the
#              add; a link named l7<sid>... with no alias is the run's too,
#              because `clean` found none at the start (an add interrupted
#              before its alias)
#   nft        table inet lab7<sid>, made with `create` and the comment
#              lab7-<tag>; removed only with that comment
#   xfrm       one policy with a selector and mark derived from <sid>, and
#              one ESP state with an SPI derived from <sid> (7.25.3 refuses
#              the state; on a kernel that takes it, the step deletes it
#              inline and net-rm covers an interrupt)
#   qdisc      a root qdisc on the container's interface with the handle
#              derived from <sid> (`add`, never `replace`: an existing one
#              makes it fail)
# Devices a daemon makes (tun0, ipsec0) go with the daemon. clean and
# net-rm read each kind as a whole list first: a list that fails is
# "can't tell" (clean refuses, net-rm fails and stays journalled), never
# "none there".
#
# Every process a step starts in the background runs under
# `/usr/bin/timeout -k 5 <s>` (s at most 50), so nothing it starts
# outlives a lost reply by more than tier-a.sh's 75 s wait. Launching
# records the exact argv of the supervisor, the wrapper and the ELF in
# <dir>/argv; stop_procs signals only processes whose whole argv matches
# one of those lines (and, for charon, whose environment names <dir>'s
# strongswan.conf). rm-owned stops them before it removes <dir>.
#
#   tier-a-ctr.sh clean <sid>  (as root: exit 1 if links l7<sid>*, ipsec0, a charon or openvpn, or the run's nft table, xfrm policy or ESP state, or qdisc exist, or a list can't be read)
#   tier-a-ctr.sh info
#   tier-a-ctr.sh links <tag> <sid> <dir>  (link types, l2tp read, xfrm, /dev/ppp mknod in a new <dir>, nft, tc)
#   tier-a-ctr.sh secrets <tag> <dir>      (as node: a new 0700 <dir> for the host's uploads)
#   tier-a-ctr.sh ovpn-client <tag> <secdir> <dir> <server> <ping-ip> [<tun>]
#   tier-a-ctr.sh tun-make <tag> <sid> <addr/len>  (as root: persistent tun l7<sid>t owned by node)
#   tier-a-ctr.sh ovsrv-start <tag> <dir>  (as root: OpenVPN TCP server, left running at most 50 s)
#   tier-a-ctr.sh ovsrv-stop <tag> <dir>
#   tier-a-ctr.sh ipsec <tag> <secdir> <dir> <peer-ip> <local-ip> <remote-ts> <ping-ip>
#   tier-a-ctr.sh vxlan <tag> <sid> <sfx> <vni> <remote> <addr/len> <ping-ip>
#   tier-a-ctr.sh net-rm <tag> <sid>  (as root: the run's links, nft table, xfrm policy and ESP state, and qdisc; then checks)
#   tier-a-ctr.sh rm-owned <tag> <path>...
#   tier-a-ctr.sh b64 <any of the above>  (output base64-encoded, then a last line rc=<exit status>)
T=${T:-/data/.local/share/t3code-tools/bin} # overridable for local fixtures; root runs with env -i
IF=veth-app-t3code
step() { printf '\n--- %s\n' "$*"; }
# newdir <tag> <dir> [mode]: publish <dir> with the run's tag already in
# .owner: built as <dir>.new, then renamed into place, so <dir> never exists
# without its tag. Exit 3 if <dir> or <dir>.new exists.
newdir() {
	if [ -e "$2" ] || [ -L "$2" ] || ! mkdir -m "${3:-755}" "$2.new" 2>/dev/null; then
		echo "$2 or $2.new exists: not this run's, left alone"
		exit 3
	fi
	if ! { echo "$1" >"$2.new/.owner" && mv -T --update=none-fail "$2.new" "$2" && tagged "$1" "$2"; }; then
		# <dir>.new is this call's own mkdir (gone already if the rename ran)
		rm -rf -- "$2.new"
		echo "could not publish $2"
		exit 1
	fi
}
# tagged <tag> <dir>: <dir> is a directory (not a link) whose .owner is a
# regular file holding <tag>
tagged() { [ -d "$2" ] && [ ! -L "$2" ] && [ -f "$2/.owner" ] && [ ! -L "$2/.owner" ] && [ "$(cat "$2/.owner")" = "$1" ]; }
# rm_tagged <dir>: contents first, .owner last, then the directory
rm_tagged() {
	find "$1" -mindepth 1 ! -path "$1/.owner" -delete && rm -f "$1/.owner" && rmdir "$1"
}
# empty_tagname <tag> <dir>: an empty directory whose name carries the tag
# (what an interrupted rm_tagged leaves last)
empty_tagname() {
	[ -d "$2" ] && [ ! -L "$2" ] && case ${2##*/} in *"$1"*) true ;; *) false ;; esac && [ -z "$(ls -A "$2")" ]
}
# argv_has <pid> <word>: /proc/<pid>/cmdline has <word> as one whole argument
argv_has() { { tr '\0' '\n' <"/proc/$1/cmdline"; } 2>/dev/null | grep -qxF -- "$2"; }
# env_has <pid> <VAR=value>: the process environment has that exact entry
env_has() { { tr '\0' '\n' <"/proc/$1/environ"; } 2>/dev/null | grep -qxF -- "$2"; }
# hexargv <word>...: an argv as one hex string (what /proc/<pid>/cmdline holds)
hexargv() { printf '%s\0' "$@" | od -An -tx1 -v | tr -d ' \n'; }
# ancestors: " <pid> <pid> ... " of this shell, never signalled or matched
ancestors() {
	ap=$(awk '$1 == "PPid:" {print $2}' /proc/self/status)
	a_=" "
	while [ -n "$ap" ] && [ "$ap" -gt 1 ]; do
		a_="$a_$ap "
		ap=$(awk '$1 == "PPid:" {print $2}' "/proc/$ap/status" 2>/dev/null)
	done
	echo "$a_"
}
# launch <dir> <secs> <exe> <args...>: start <exe> under timeout -k 5 in the
# background, output to <dir>/log, after recording in <dir>/argv every argv
# the run can show: the supervisor, and either the wrapper (run by /bin/sh)
# and the ELF it execs, or the ELF alone. <exe> must be resolved already.
launch() {
	d_=$1 s_=$2 x_=$3
	shift 3
	{
		hexargv /usr/bin/timeout -k 5 "$s_" "$x_" "$@"
		echo
		if [ "$(head -c 9 "$x_")" = '#!/bin/sh' ]; then
			e_=$(wrapper_elf "$x_") || return 1
			hexargv /bin/sh "$x_" "$@"
			echo
			hexargv "$e_" "$@"
		else
			hexargv "$x_" "$@"
		fi
		echo
	} >"$d_/argv" || return 1
	# LMATCH: an environment entry the process must also have (charon's argv
	# is only its path, the same for any charon)
	if [ -n "${LMATCH:-}" ]; then printf '%s\n' "$LMATCH" >"$d_/envmatch" || return 1; fi
	# LENV: VAR=value words for the process only (env execs timeout at once)
	# shellcheck disable=SC2086 # LENV is a word list
	env ${LENV:-} /usr/bin/timeout -k 5 "$s_" "$x_" "$@" >"$d_/log" 2>&1 &
}
# procs <dir> [VAR=value]: pids (not this shell or its ancestors) whose whole
# argv is one recorded in <dir>/argv, and whose environment has VAR=value
# (given, or recorded in <dir>/envmatch by launch). <dir>/argv must be a
# regular file in a directory of the run.
procs() {
	{ [ -f "$1/argv" ] && [ ! -L "$1/argv" ]; } || return 0
	em=${2:-}
	[ -n "$em" ] || { [ -f "$1/envmatch" ] && [ ! -L "$1/envmatch" ] && em=$(cat "$1/envmatch"); }
	anc=$(ancestors)
	for pd in /proc/[0-9]*; do
		p=${pd#/proc/}
		case "$anc" in *" $p "*) continue ;; esac
		x=$({ od -An -tx1 -v "$pd/cmdline"; } 2>/dev/null | tr -d ' \n')
		{ [ -n "$x" ] && grep -qxF -- "$x" "$1/argv"; } || continue
		[ -z "$em" ] || env_has "$p" "$em" || continue
		echo "$p"
	done
}
# helper_busy <tag> <path>: a step of this script for <path> still runs
# (another invocation with <tag> and <path> as arguments). Only keeps an
# entry pending; never signalled.
helper_busy() {
	anc=$(ancestors)
	for pd in /proc/[0-9]*; do
		p=${pd#/proc/}
		case "$anc" in *" $p "*) continue ;; esac
		argv_has "$p" "$2" && argv_has "$p" "$1" &&
			{ tr '\0' '\n' <"$pd/cmdline"; } 2>/dev/null | grep -q '/tier-a-ctr\.sh$' && return 0
	done
	return 1
}
# stop_procs <dir> <what> [VAR=value]: TERM, then KILL, what procs finds;
# fail if anything is left
stop_procs() {
	ps_=$(procs "$1" "${3:-}")
	[ -n "$ps_" ] || return 0
	echo "stopping $2: $(echo "$ps_" | wc -l) process(es) with a recorded argv"
	# shellcheck disable=SC2086 # one pid per word
	kill -TERM $ps_ 2>/dev/null
	i=0
	while [ -n "$(procs "$1" "${3:-}")" ] && [ "$i" -lt 6 ]; do
		sleep 1
		i=$((i + 1))
	done
	ps_=$(procs "$1" "${3:-}")
	# shellcheck disable=SC2086
	[ -z "$ps_" ] || kill -KILL $ps_ 2>/dev/null
	sleep 1
	ps_=$(procs "$1" "${3:-}")
	[ -z "$ps_" ] || {
		echo "STILL RUNNING: $2 ($(echo "$ps_" | tr '\n' ' '))"
		return 1
	}
}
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
# Per-run identifiers derived from <sid> (six digits), shared by links and net-rm
ids() {
	nt=lab7$1                                     # nft table
	xm=0x7$1                                      # xfrm policy mark
	spi=0x7$1                                     # xfrm ESP state SPI
	sel="src 10.99.$((1$1 % 250)).0/24 dst 10.98.0.0/24 dir out"
	qh=$(printf '%x' $((1$1 % 65000 + 1)))        # qdisc handle (major, hex)
}
# Inventories for clean and net-rm. inv_links prints every link name and
# fails if the list can't be read; the has_* checks return 0 (there),
# 1 (not there) or 2 (the list couldn't be read). Run ids first.
inv_links() {
	o_=$(ip -o link show) || return 1
	printf '%s\n' "$o_" | awk -F': ' '{print $2}' | sed 's/@.*//'
}
has_nft() {
	o_=$("$T/nft" list tables inet) || return 2
	printf '%s\n' "$o_" | grep -qxF "table inet $nt"
}
has_xp() {
	o_=$(ip xfrm policy list) || return 2
	printf '%s\n' "$o_" | grep -qE "^[[:space:]]*mark $xm/0xffffffff[[:space:]]*$"
}
has_xs() {
	# iproute2 prints the SPI as 0x%08x
	o_=$(ip xfrm state list) || return 2
	printf '%s\n' "$o_" | grep -qE "^[[:space:]]*proto esp spi 0x0*${spi#0x}( |$)"
}
has_qd() {
	o_=$(tc qdisc show dev "$IF" root) || return 2
	printf '%s\n' "$o_" | grep -q "^qdisc [a-z_]* $qh: "
}
# lname <sid> <sfx>: a link name of this run (IFNAMSIZ: 15 characters)
lname() { echo "l7$1$2"; }
# mklink <tag> <name> <ip link add args...>: add the link and give it the
# run's alias at once; net-rm keys on both (or on the name alone, alias unset)
mklink() {
	t=$1 n=$2
	shift 2
	ip link add "$n" "$@" || return 1
	ip link set dev "$n" alias "lab7-$t" || {
		ip link del "$n"
		return 1
	}
}
# wait_log <file> <seconds> <pattern>: wait until <pattern> appears in <file>
wait_log() {
	i=0
	while [ "$i" -lt "$2" ]; do
		grep -qE "$3" "$1" 2>/dev/null && return 0
		sleep 1
		i=$((i + 1))
	done
	return 1
}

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
clean)
	bad=0
	if lk=$(inv_links); then
		l=$(printf '%s\n' "$lk" | grep -E "^(l7$2|ipsec0$)")
		[ -z "$l" ] || {
			echo "links already present: $l"
			bad=1
		}
	else
		echo "could not list links"
		bad=1
	fi
	for c in /proc/[0-9]*/comm; do
		case "$(cat "$c" 2>/dev/null)" in charon | openvpn | wireguard-go) ;; *) continue ;; esac
		p=${c%/comm}
		echo "already running: $(cat "$c") (pid ${p#/proc/})"
		bad=1
	done
	ids "$2"
	for k in "nft:nft table inet $nt" "xp:xfrm policy with mark $xm" "xs:xfrm ESP state with SPI $spi" "qd:root qdisc $qh:"; do
		"has_${k%%:*}"
		case $? in
		0) echo "${k#*:} exists"; bad=1 ;;
		1) ;;
		*) echo "could not tell whether a ${k#*:} exists (the list failed)"; bad=1 ;;
		esac
	done
	[ "$bad" = 0 ] && echo "no l7$2* link, ipsec0, charon or openvpn; no lab7$2 nft table, xfrm policy or ESP state, or qdisc $qh:"
	exit "$bad"
	;;
info)
	step "who and what"
	id
	grep -E '^(CapEff|CapBnd|NoNewPrivs)' /proc/self/status | tr '\t' ' '
	ls -l /dev/net/tun /dev/ppp 2>&1
	step "tunnel tools (vpn group payload, core)"
	for b in openvpn swanctl pki wg wg-quick zerotier-one zerotier-cli nft; do
		printf '%-13s %s\n' "$b" "$([ -x "$T/$b" ] && echo "$T/$b" || echo MISSING)"
	done
	printf '%-13s %s\n' charon "$(e=$(payload_elf swanctl) && c=${e%/usr/sbin/swanctl}/usr/lib/ipsec/charon && [ -x "$c" ] && echo "<vpn payload>/root/usr/lib/ipsec/charon" || echo MISSING)"
	for b in ip tc openssl curl pppd xl2tpd sstpc wireguard-go boringtun; do
		printf '%-13s %s\n' "$b" "$(command -v "$b" || echo MISSING)"
	done
	"$T/openvpn" --version 2>&1 | head -1
	"$T/wg" --version 2>&1 | head -1
	step "kernel modules the host has loaded (tunnel-related; /proc/modules)"
	awk '{print $1}' /proc/modules | grep -E '^(tun|vxlan|gre|ip_gre|ipip|sit|ip6_tunnel|ip_vti|wireguard|l2tp|ppp|pppoe|pppox|xfrm|esp|ah4|af_key|8021q|macvlan|ipvlan|geneve|nft_tunnel|udp_tunnel|ip6_udp_tunnel)' | sort | tr '\n' ' '
	echo
	grep -E '^ *[0-9]+ ppp$' /proc/devices || echo "no ppp char device registered"
	;;
links)
	# links <tag> <sid> <dir>: create and delete one object of each kind
	tag=$2 sid=$3 d=$4
	step "link types (as $(id -un)): ip link add, then del"
	for spec in "vx:type vxlan id 4242 remote 172.18.0.1 dstport 4789 dev $IF" \
		"gr:type gre remote 172.18.0.1 local 172.18.0.2" "gt:type gretap remote 172.18.0.1 local 172.18.0.2" \
		"ii:type ipip remote 172.18.0.1 local 172.18.0.2" "si:type sit remote 172.18.0.1 local 172.18.0.2" \
		"i6:type ip6tnl remote fd00::1 local fd00::2" "vt:type vti remote 172.18.0.1 local 172.18.0.2" \
		"xf:type xfrm if_id 7" "vl:link $IF type vlan id 7" "mv:link $IF type macvlan" "iv:link $IF type ipvlan" \
		"ge:type geneve id 7 remote 172.18.0.1" "wg:type wireguard" "du:type dummy" "bo:type bond" "br:type bridge"; do
		sfx=${spec%%:*} args=${spec#*:}
		n=$(lname "$sid" "$sfx") ty=$(echo "$args" | sed 's/.*type \([a-z0-9]*\).*/\1/')
		# shellcheck disable=SC2086 # args is a word list
		if o=$(mklink "$tag" "$n" $args 2>&1); then
			echo "OK    $ty"
			ip link del "$n"
		else
			printf 'FAIL  %-9s %s\n' "$ty" "$(echo "$o" | tail -1)"
		fi
	done
	for m in tun tap; do
		n=$(lname "$sid" "$m")
		if o=$(ip tuntap add dev "$n" mode "$m" 2>&1) && ip link set dev "$n" alias "lab7-$tag"; then
			echo "OK    $m (ip tuntap)"
			ip link del "$n"
		else
			echo "FAIL  $m (ip tuntap): $(echo "$o" | tail -1)"
		fi
	done
	ids "$sid"
	step "L2TPv3: does the kernel answer the l2tp netlink family? (ip l2tp show, a read)"
	o=$(ip l2tp show tunnel 2>&1) && echo "OK    l2tp answers${o:+: $o}" || echo "FAIL  $(echo "$o" | tail -1)"
	step "xfrm: an ESP state (kernel IPsec SA) and a policy"
	ip xfrm state add src 172.18.0.2 dst 172.18.0.1 proto esp spi "$spi" mode tunnel \
		enc 'cbc(aes)' 0x00112233445566778899aabbccddeeff \
		auth 'hmac(sha256)' 0x00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff 2>&1 &&
		echo "OK    esp state" && ip xfrm state del src 172.18.0.2 dst 172.18.0.1 proto esp spi "$spi"
	# shellcheck disable=SC2086 # sel is a word list
	ip xfrm policy add $sel mark "$xm" mask 0xffffffff tmpl src 172.18.0.2 dst 172.18.0.1 proto esp mode tunnel 2>&1 &&
		echo "OK    policy" && ip xfrm policy del $sel mark "$xm" mask 0xffffffff
	step "/dev/ppp: mknod (char 108,0) in a new directory"
	newdir "$tag" "$d"
	mknod "$d/ppp" c 108 0 2>&1 && ls -l "$d/ppp"
	step "nftables: a new table (create, with the run's comment), a chain and a counter rule, then delete"
	if "$T/nft" create table inet "$nt" "{ comment \"lab7-$tag\"; }" 2>&1; then
		"$T/nft" add chain inet "$nt" c '{ type filter hook output priority 0; }' &&
			"$T/nft" add rule inet "$nt" c counter && echo "OK    nft table, chain, rule"
		"$T/nft" delete table inet "$nt"
	fi
	step "tc: root qdiscs on $IF (handle $qh:; add, never replace)"
	for q in pfifo htb prio sfq fq_codel tbf netem cake; do
		case $q in tbf) a="rate 1mbit burst 32k latency 50ms" ;; netem) a="delay 1ms" ;; *) a="" ;; esac
		# shellcheck disable=SC2086
		if o=$(tc qdisc add dev "$IF" root handle "$qh:" $q $a 2>&1); then
			printf 'OK %s  ' "$q"
			tc qdisc del dev "$IF" root handle "$qh:"
		else
			printf 'no %s (%s)  ' "$q" "$(echo "$o" | head -1 | sed 's/^Error: //; s/\.$//')"
		fi
	done
	echo
	;;
secrets)
	newdir "$2" "$3" 700
	ls -lnd "$3"
	;;
ovpn-client)
	# ovpn-client <tag> <secdir> <dir> <server> <ping-ip> [<tun>]: UDP client
	# with the CA and the user/password the host uploaded into <secdir>.
	# With <tun> (a persistent tun root made for node), openvpn attaches to
	# it and configures nothing (--ifconfig-noexec).
	tag=$2 sd=$3 d=$4 srv=$5 pip=$6 tun=${7:-}
	newdir "$tag" "$d"
	if [ -n "$tun" ]; then dev="dev $tun
ifconfig-noexec"; else dev="dev tun"; fi
	cat >"$d/c.conf" <<EOF
client
$dev
dev-type tun
proto udp
remote $srv 1194
nobind
ca $sd/ca.crt
auth-user-pass $sd/ovpn.auth
auth-nocache
data-ciphers AES-256-GCM
cipher AES-256-GCM
auth SHA256
route-noexec
script-security 0
connect-retry-max 1
verb 3
EOF
	step "openvpn client to $srv:1194/udp (as $(id -un)${tun:+, on $tun})"
	w=$(readlink -f "$T/openvpn") && launch "$d" 25 "$w" --config "$d/c.conf" || exit 1
	wait_log "$d/log" 15 'Initialization Sequence Completed|ERROR|Exiting' || echo "(no result in 15 s)"
	grep -E 'Peer Connection Initiated|TUNSETIFF|TUN/TAP device|net_addr_v4_add|Data Channel: cipher|Initialization Sequence|ERROR|Exiting' "$d/log" |
		cut -c21- | head -8
	if grep -q 'Initialization Sequence Completed' "$d/log"; then
		ip -4 -br addr show dev "${tun:-tun0}" 2>&1
		if [ -z "$tun" ]; then
			ping -c3 -W2 "$pip" 2>&1 | tail -2
		else
			echo "HTTP through the tunnel (curl, no raw socket): $(curl -s -o /dev/null -w '%{http_code}' -m 5 "http://$pip/")"
		fi
	fi
	stop_procs "$d" openvpn
	;;
tun-make)
	# as root: a persistent tun that node may attach to, with its address
	n=$(lname "$3" t)
	ip tuntap add dev "$n" mode tun user node && ip link set dev "$n" alias "lab7-$2" &&
		ip addr add "$4" dev "$n" && ip link set "$n" up || exit 1
	echo "$n: $(ip -d link show "$n" | grep -o 'tun type tun.*persist on user [a-z0-9]*' | sed 's/ pi off vnet_hdr off//')"
	;;
ovsrv-start)
	# as root: an OpenVPN TCP server on 1194 with a throwaway self-signed
	# certificate. It accepts any user and password (auth-user-pass-verify
	# /bin/true): RouterOS's client always sends both. It exits by itself
	# after 50 s (timeout, KILL 5 s later); ovsrv-stop ends it earlier.
	tag=$2 d=$3
	newdir "$tag" "$d" 700
	openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout "$d/key.pem" \
		-out "$d/cert.pem" -days 1 -subj /CN=lab7-ctr >/dev/null 2>&1 || {
		echo "openssl: could not make the certificate"
		exit 1
	}
	cat >"$d/s.conf" <<EOF
mode server
tls-server
proto tcp-server
port 1194
dev tun
topology subnet
ifconfig 10.46.0.1 255.255.255.0
ifconfig-pool 10.46.0.2 10.46.0.9
push "topology subnet"
route-gateway 10.46.0.1
ca $d/cert.pem
cert $d/cert.pem
key $d/key.pem
dh none
verify-client-cert none
username-as-common-name
auth-user-pass-verify /bin/true via-env
script-security 2
data-ciphers AES-256-GCM
cipher AES-256-GCM
auth SHA256
verb 3
EOF
	step "openvpn server, TCP 1194 (as $(id -un))"
	w=$(readlink -f "$T/openvpn") && launch "$d" 50 "$w" --config "$d/s.conf" || exit 1
	wait_log "$d/log" 10 'Initialization Sequence Completed|ERROR|Exiting'
	grep -E 'TCPv4_SERVER link local|TUN/TAP device|net_addr_v4_add|Initialization Sequence|ERROR|Exiting' "$d/log" | cut -c21-
	grep -q 'Initialization Sequence Completed' "$d/log"
	;;
ovsrv-stop)
	tag=$2 d=$3
	if helper_busy "$tag" "$d"; then
		echo "a step for $d is still running: kept for a later teardown"
		exit 1
	fi
	if [ -e "$d" ] && ! tagged "$tag" "$d" && ! empty_tagname "$tag" "$d"; then
		echo "$d is not this run's ($tag): left alone"
		exit 0
	fi
	[ -f "$d/log" ] && grep -E 'authentication succeeded|Peer Connection Initiated|primary virtual IP|Data Channel: cipher' "$d/log" | cut -c21- | head -5
	stop_procs "$d" "openvpn server" || exit 1
	echo "openvpn server from $d: not running"
	;;
ipsec)
	# ipsec <tag> <secdir> <dir> <peer-ip> <local-ip> <remote-ts> <ping-ip>:
	# IKEv2 with a PSK (from <secdir>/psk) through charon with
	# kernel-libipsec (ESP in user space over a TUN device, ipsec0), because
	# the kernel refuses ESP states. charon loads its plugins by LD_PRELOAD
	# (their directory is compiled in, as for the swanctl wrapper), installs
	# no routes (one route to ipsec0, added here, goes with the device), and
	# is stopped before the step ends; timeout bounds it anyway.
	tag=$2 sd=$3 d=$4 peer=$5 lip=$6 rts=$7 pip=$8
	newdir "$tag" "$d" 700
	e=$(payload_elf swanctl) || {
		echo "no vpn payload (swanctl)"
		exit 1
	}
	R=${e%/usr/sbin/swanctl}
	psk=$(cat "$sd/psk") || exit 1
	cat >"$d/strongswan.conf" <<EOF
charon {
  load_modular = no
  install_routes = no
  install_virtual_ip = no
  filelog { log { path = $d/charon.log
    default = 1
    ike = 1 } }
  plugins { vici { socket = unix://$d/charon.vici } }
}
EOF
	cat >"$d/swanctl.conf" <<EOF
connections {
  lab7 {
    version = 2
    remote_addrs = $peer
    local_addrs = $lip
    proposals = aes256-sha256-modp2048
    local {
      auth = psk
      id = $lip
    }
    remote {
      auth = psk
      id = $peer
    }
    children {
      lab7 {
        local_ts = $lip/32
        remote_ts = $rts
        esp_proposals = aes256-sha256
      }
    }
  }
}
secrets {
  ike-lab7 {
    secret = $psk
  }
}
EOF
	pl=libstrongswan.so.0:libcharon.so.0
	for p in random nonce openssl pem pkcs1 x509 pubkey revocation constraints kernel-libipsec kernel-netlink socket-default vici; do
		pl=$pl:libstrongswan-$p.so
	done
	step "charon with kernel-libipsec (as $(id -un))"
	sc=STRONGSWAN_CONF=$d/strongswan.conf
	LENV="LD_LIBRARY_PATH=$R/usr/lib/ipsec:$R/usr/lib/ipsec/plugins:$R/usr/lib/x86_64-linux-gnu LD_PRELOAD=$pl $sc" \
		LMATCH=$sc launch "$d" 40 "$R/usr/lib/ipsec/charon" || exit 1
	wait_log "$d/charon.log" 8 'loaded plugins|initialization failed' || sleep 1
	grep -h -E 'TUN|loaded plugins|critical|unmet|initialization failed|unable to|not permitted' "$d/charon.log" "$d/log" 2>/dev/null |
		grep -v "failed to load - " | sed 's/^[A-Z][a-z]* [0-9: ]*//' | sort -u | head -8
	# swanctl's own plugin list names plugins the payload lacks; it says so
	# on every call (and about absent credential directories), so drop that
	sw() {
		SWANCTL_DIR=$d STRONGSWAN_CONF=$d/strongswan.conf "$T/swanctl" "$@" --uri "unix://$d/charon.vici" 2>&1 |
			grep -v -E "failed to load - |^opening directory '$d/"
	}
	if [ -S "$d/charon.vici" ] && [ -n "$(procs "$d" "$sc")" ]; then
		sw --load-all | grep -E 'loaded connection|successfully|fail'
		step "swanctl --initiate (IKEv2 to $peer)"
		sw --initiate --child lab7 --timeout 15 | grep -E 'NAT|established|selected proposal|initiate|fail' | sed 's/^\[[A-Z]*\] //'
		if ip link show ipsec0 >/dev/null 2>&1; then
			ip route add "$rts" dev ipsec0 src "$lip" 2>&1
			ping -c3 -W2 "$pip" 2>&1 | tail -2
			sw --list-sas | grep -E 'ESTABLISHED|INSTALLED|in  |out ' | sed 's/^ *//; s/\(in\|out\)  *[0-9a-f]*,/\1 <spi>,/' | head -4
			sw --terminate --ike lab7 --timeout 5 >/dev/null 2>&1
		fi
	else
		echo "charon is not running with a control socket"
	fi
	stop_procs "$d" charon "$sc" || exit 1
	echo "charon stopped; ipsec0: $(ip link show ipsec0 >/dev/null 2>&1 && echo present || echo gone);" \
		"xfrm states: $(ip xfrm state 2>/dev/null | grep -c '^src'), policies: $(ip xfrm policy 2>/dev/null | grep -c '^src')"
	;;
vxlan)
	# vxlan <tag> <sid> <sfx> <vni> <remote> <addr/len> <ping-ip>
	tag=$2 n=$(lname "$3" "$4") vni=$5 rem=$6 a=$7 pip=$8
	step "VXLAN $vni to $rem:4789 (as $(id -un))"
	mklink "$tag" "$n" type vxlan id "$vni" remote "$rem" local 172.18.0.2 dstport 4789 dev "$IF" || exit 0
	ip addr add "$a" dev "$n" && ip link set "$n" up
	ping -c3 -W2 "$pip" 2>&1 | tail -2
	ip neigh show dev "$n" | grep -v FAILED
	ip -s link show "$n" | awk 'f {print p, $1, "bytes", $2, "packets"; f=0} /RX:|TX:/ {p=$1; f=1}'
	ip link del "$n"
	;;
net-rm)
	# net-rm <tag> <sid>: remove what this script made in the kernel (see the
	# header), then check nothing of it is left. A list that can't be read
	# fails the call, so the journal keeps the entry.
	tag=$2 sid=$3 bad=0
	ids "$sid"
	# run_links: the run's links (named l7<sid>..., alias lab7-<tag> or
	# none); fails if the link list can't be read
	run_links() {
		lk=$(inv_links) || return 1
		for x in $(printf '%s\n' "$lk" | grep -E "^l7$sid"); do
			al=$(cat "/sys/class/net/$x/ifalias" 2>/dev/null)
			if [ "$al" = "lab7-$tag" ] || [ -z "$al" ]; then echo "$x"; else echo "link $x has the alias $al: left alone" >&2; fi
		done
	}
	if l=$(run_links); then
		for x in $l; do ip link del "$x" && echo "deleted link $x" || bad=1; done
	else
		echo "could not list links"
		bad=1
	fi
	has_nft
	case $? in
	0)
		# the table's own read must succeed too: partial output is no answer
		if ! o=$("$T/nft" list table inet "$nt"); then
			echo "could not read nft table inet $nt"
			bad=1
		elif printf '%s\n' "$o" | grep -qxF "	comment \"lab7-$tag\""; then
			"$T/nft" delete table inet "$nt" && echo "deleted nft table inet $nt" || bad=1
		else
			echo "nft table inet $nt has no comment lab7-$tag: left alone"
		fi ;;
	1) ;;
	*) echo "could not list nft tables"; bad=1 ;;
	esac
	has_xp
	# shellcheck disable=SC2086 # sel is a word list
	case $? in
	0) ip xfrm policy del $sel mark "$xm" mask 0xffffffff && echo "deleted the xfrm policy (mark $xm)" || bad=1 ;;
	1) ;;
	*) echo "could not list xfrm policies"; bad=1 ;;
	esac
	has_xs
	case $? in
	0) ip xfrm state del src 172.18.0.2 dst 172.18.0.1 proto esp spi "$spi" && echo "deleted the ESP state (SPI $spi)" || bad=1 ;;
	1) ;;
	*) echo "could not list xfrm states"; bad=1 ;;
	esac
	has_qd
	case $? in
	0) tc qdisc del dev "$IF" root handle "$qh:" && echo "deleted root qdisc $qh:" || bad=1 ;;
	1) ;;
	*) echo "could not list root qdiscs"; bad=1 ;;
	esac
	# check: each list read again, and nothing of the run in it
	if l=$(run_links 2>/dev/null); then
		[ -z "$l" ] || { echo "left: links $l"; bad=1; }
	else
		echo "could not list links to check"
		bad=1
	fi
	has_nft
	case $? in
	0)
		if ! o=$("$T/nft" list table inet "$nt" 2>/dev/null); then
			echo "could not read nft table inet $nt to check"
			bad=1
		elif printf '%s\n' "$o" | grep -qxF "	comment \"lab7-$tag\""; then
			echo "left: nft table $nt"
			bad=1
		fi ;;
	1) ;;
	*) echo "could not list nft tables to check"; bad=1 ;;
	esac
	for k in "xp:xfrm policy" "xs:ESP state" "qd:qdisc $qh:"; do
		"has_${k%%:*}"
		case $? in
		0) echo "left: ${k#*:}"; bad=1 ;;
		1) ;;
		*) echo "could not list to check: ${k#*:}"; bad=1 ;;
		esac
	done
	[ "$bad" = 0 ] && echo "nothing of this run left in the kernel"
	exit "$bad"
	;;
rm-owned)
	# rm-owned <tag> <path>...: a directory goes if its .owner is <tag> (or
	# it is empty and its name carries <tag>); a staging <path>.new of this
	# run too, and the staged upload /tmp/tier-a-up-<tag>.sh. Anything else, symlinks included, is left alone. Exit 1 if a
	# removal fails or a step for the path still runs.
	tag=$2
	shift 2
	for f in "$@"; do
		if helper_busy "$tag" "$f"; then
			echo "a step for $f is still running: kept for a later teardown"
			exit 1
		fi
		for g in "$f.new" "$f"; do
			if [ ! -e "$g" ] && [ ! -L "$g" ]; then
				[ "$g" = "$f" ] && echo "absent: $f"
			elif tagged "$tag" "$g"; then
				# processes launched from it (exact argv in $g/argv) go first
				stop_procs "$g" "processes from $g" || exit 1
				rm_tagged "$g" && echo "removed $g" || exit 1
			elif empty_tagname "$tag" "$g"; then
				rmdir "$g" && echo "removed $g (empty)" || exit 1
			elif [ "$g" = "/tmp/tier-a-up-$tag.sh" ] && [ -f "$g" ] && [ ! -L "$g" ]; then
				# tier-a.sh's staged upload (a file, named with the tag); the
				# upload step removes it, unless interrupted
				rm -f -- "$g" && [ ! -e "$g" ] && echo "removed $g" || exit 1
			else
				echo "not this run's ($tag): left alone: $g"
			fi
		done
	done
	;;
*)
	sed -n '2,54p' "$0"
	exit 2
	;;
esac
