#!/bin/sh
# cgroup-write.sh: real cgroup v2 writes from inside a container (#7).
# Works only in a child cgroup it creates itself (probe-<pid>); if that
# mkdir fails, it writes nothing below the container's cgroup root. In the
# child it enables memory+pids for a grandchild (off until then), sets
# limits there and moves one short-lived process in. At the container's
# own root it rewrites memory.max with its current value, which tests the
# permission without changing the limit. The trap removes what it made.
# Run once as root and once as a non-root user.
set -u
cd /sys/fs/cgroup || exit 1
c=probe-$$
made=
cleanup() {
	[ -n "$made" ] || return 0
	rmdir "$c/leaf" 2>/dev/null
	rmdir "$c" 2>/dev/null && echo "cleanup: removed $c" || echo "cleanup: $c NOT removed"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
echo "uid=$(id -u) ctrl=$(cat cgroup.controllers) sub=$(cat cgroup.subtree_control) self=$(cat /proc/self/cgroup)"
if mkdir "$c" 2>&1; then made=1; echo "mkdir $c ok"; else echo "mkdir $c failed: no child writes"; fi
if [ -n "$made" ]; then
	echo "child subtree before: [$(cat "$c/cgroup.subtree_control")]"
	if echo '+memory +pids' >"$c/cgroup.subtree_control"; then echo "child subtree after: [$(cat "$c/cgroup.subtree_control")]"; else echo "enable failed"; fi
	if mkdir "$c/leaf"; then
		echo 64M >"$c/leaf/memory.max" && echo "leaf memory.max=$(cat "$c/leaf/memory.max")" || echo "leaf memory.max failed"
		echo 10 >"$c/leaf/pids.max" && echo "leaf pids.max=$(cat "$c/leaf/pids.max")" || echo "leaf pids.max failed"
		sh -c 'echo $$ >"$1/cgroup.procs" && echo "moved: $(cat /proc/self/cgroup)"' sh "$c/leaf" || echo "move failed"
	fi
fi
own=$(cat memory.max)
if echo "$own" >memory.max; then echo "own memory.max rewrite ok (unchanged: $own)"; else echo "own memory.max rewrite failed (value stays $own)"; fi
