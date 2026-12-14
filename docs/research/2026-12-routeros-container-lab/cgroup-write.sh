#!/bin/sh
# cgroup-write.sh: try real cgroup v2 writes from inside a container (#7).
# Creates /sys/fs/cgroup/probe, enables memory+pids for children, sets limits,
# moves one process in, tries to change the container's own limit, then puts
# everything back. Run once as root and once as a non-root user.
cd /sys/fs/cgroup || exit 1
orig=$(cat cgroup.subtree_control)
echo "uid=$(id -u) ctrl=$(cat cgroup.controllers) sub=$orig type=$(cat cgroup.type) self=$(cat /proc/self/cgroup)"
mkdir probe && echo "mkdir ok" || echo "mkdir rc=$?"
echo '+memory +pids' > cgroup.subtree_control && echo "subtree ok: $(cat cgroup.subtree_control)" || echo "subtree rc=$?"
echo 64M > probe/memory.max && echo "child memory.max=$(cat probe/memory.max)" || echo "child memory.max rc=$?"
echo 10 > probe/pids.max && echo "child pids.max=$(cat probe/pids.max)" || echo "child pids.max rc=$?"
sh -c 'echo $$ > /sys/fs/cgroup/probe/cgroup.procs && echo "moved: $(cat /proc/self/cgroup)"' || echo "move rc=$?"
echo 512M > memory.max && echo "own memory.max=$(cat memory.max)" || echo "own memory.max rc=$?"
rmdir probe && echo "rmdir ok" || echo "rmdir rc=$?"
for c in memory pids; do
  case " $orig " in *" $c "*) ;; *) echo "-$c" > cgroup.subtree_control 2>/dev/null ;; esac
done
echo "end sub=$(cat cgroup.subtree_control)"
