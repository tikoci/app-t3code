#!/bin/sh
# Health-check probe for #7 phase 2: set as a container's healthcheck-cmd
# (`/hc.sh a b`) to see how RouterOS runs a check. Each run appends who ran
# it, when and from where to /tmp/hc.log, prints one line to stdout and one
# to stderr (RouterOS keeps both in healthcheck-status), then exits with the
# code in /tmp/hc-exit (default 0). A number in /tmp/hc-sleep makes it sleep
# first, to test the timeout. Change the two files from /container/shell.
s=$(cat /tmp/hc-sleep 2>/dev/null || echo 0)
printf '%s uid=%s pid=%s ppid=%s cwd=%s home=%s argv=%s\n' "$(date +%s)" "$(id -u)" "$$" "$PPID" "$(pwd)" "$HOME" "$*" >> /tmp/hc.log
echo "hc stdout line $(date +%s)"
echo "hc stderr line" >&2
[ "$s" != 0 ] && sleep "$s"
exit "$(cat /tmp/hc-exit 2>/dev/null || echo 0)"
