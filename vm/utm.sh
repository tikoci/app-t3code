#!/bin/sh
# Change a stopped UTM VM's network adapters from the Mac. Works for both of
# UTM's backends; the VM sees the change at its next start.
#   ./utm.sh nics                 Mac interfaces a VM can bridge to
#   ./utm.sh add <vm> <en5>       add an adapter bridged to that interface
#   ./utm.sh macs <vm>            give every adapter a new random MAC address
#                                 (two copies of one download share theirs)
set -eu
mac() { od -An -N5 -tx1 /dev/urandom | awk 'NR==1 {printf "02:%s:%s:%s:%s:%s", $1,$2,$3,$4,$5}'; }
case ${1:-} in
nics) exec networksetup -listallhardwareports ;;
add) [ $# = 3 ] || { sed -n '2,8p' "$0"; exit 2; }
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
		return "" & (count of network interfaces of configuration of vm) & " adapters"
	end tell
end run
X
macs) [ $# = 2 ] || { sed -n '2,8p' "$0"; exit 2; }
	osascript - "$2" "$(mac)" "$(mac)" "$(mac)" "$(mac)" "$(mac)" "$(mac)" "$(mac)" "$(mac)" <<'X' ;;
on run argv
	tell application "UTM"
		set vm to virtual machine named (item 1 of argv)
		set config to configuration of vm
		set nets to network interfaces of config
		repeat with i from 1 to count of nets
			set address of item i of nets to item (i + 1) of argv
		end repeat
		set network interfaces of config to nets
		update configuration of vm with config
		return "" & (count of nets) & " new MAC addresses"
	end tell
end run
X
*) sed -n '2,8p' "$0"; exit 2 ;;
esac
