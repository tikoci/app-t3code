#!/bin/sh
# Change a stopped UTM VM's network adapters from the Mac. Works for both of
# UTM's backends; the VM sees the change at its next start.
#   ./utm.sh nics                 Mac interfaces a VM can bridge to
#   ./utm.sh add <vm> <en5>       add an adapter bridged to that interface
#   ./utm.sh macs <vm>            give every adapter a new random MAC address
#                                 (two copies of one download share theirs)
# Run macs after you switch an adapter to another network mode in UTM too: the VM
# trusts the NAT adapter by its address prefix. UTM's own Random button gives an
# address without one, which the VM treats as a LAN.
set -eu
mac() { od -An -N5 -tx1 /dev/urandom | awk 'NR==1 {printf "06:%s:%s:%s:%s:%s", $1,$2,$3,$4,$5}'; }
case ${1:-} in
nics) exec networksetup -listallhardwareports ;;
add) [ $# = 3 ] || { sed -n '2,11p' "$0"; exit 2; }
	ifconfig "$3" >/dev/null
	osascript - "$2" "$3" "$(mac)" <<'X' ;;
on run argv
	tell application "UTM"
		set vm to virtual machine named (item 1 of argv)
		set config to configuration of vm
		set nets to network interfaces of config
		copy {mode:bridged, address:(item 3 of argv), host interface:(item 2 of argv)} to end of nets
		set network interfaces of config to nets
		update configuration of vm with config
		return "" & (count of nets) & " adapters"
	end tell
end run
X
macs) [ $# = 2 ] || { sed -n '2,11p' "$0"; exit 2; }
	vm=$2
	n=$(osascript - "$vm" <<'X'
on run argv
	tell application "UTM"
		set config to configuration of virtual machine named (item 1 of argv)
		set nets to network interfaces of config
		return count of nets
	end tell
end run
X
	)
	set -- "$vm"
	while [ "$n" -gt 0 ]; do set -- "$@" "$(mac)"; n=$((n - 1)); done
	osascript - "$@" <<'X' ;;
on run argv
	tell application "UTM"
		set vm to virtual machine named (item 1 of argv)
		set config to configuration of vm
		set nets to network interfaces of config
		repeat with i from 1 to count of nets
			-- the prefix tells the VM what the adapter is, see bundle.sh
			set m to mode of item i of nets
			set p to "02:54:a0"
			if m is shared then set p to "02:54:a1"
			if m is emulated then set p to "02:54:a2"
			set new to p & (text 9 thru 17 of (item (i + 1) of argv))
			set address of item i of nets to new
		end repeat
		set network interfaces of config to nets
		update configuration of vm with config
		return "" & (count of nets) & " new MAC addresses"
	end tell
end run
X
*) sed -n '2,11p' "$0"; exit 2 ;;
esac
