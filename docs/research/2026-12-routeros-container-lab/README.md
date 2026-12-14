# What a container on RouterOS can do: lab results (#7)

**Started 2026-12-14, habitat C** (orca, x86_64, KVM). Issue
[#7](https://github.com/tikoci/app-t3code/issues/7), plan in
[this comment](https://github.com/tikoci/app-t3code/issues/7#issuecomment-7704381453).
The goal is a map from the Linux tools in app-t3code to the RouterOS commands
and protocols they work with, and what each needs when the container runs on
RouterOS. This folder holds the evidence. General findings go to the
[routeros-skills](https://github.com/tikoci/routeros-skills) `routeros-container`
skill. App-specific ones go to README's *Privileges by tool* table.

This is a research topic folder: it grows over several sessions.

## Method

[`probe.sh`](probe.sh) is plain POSIX `sh` and prints one JSON object. It
runs in any container, so a bare Alpine and app-t3code can be compared to
separate RouterOS behavior from image behavior. It records:

- the user and the capability sets (this process and PID 1), the seccomp mode
- namespace sysctls (`ping_group_range`, `ip_unprivileged_port_start`,
  `user.max_user_namespaces`)
- `/dev`, mounts, cgroups, the kernel modules and file systems the host shows
- functional tests that create and delete one object each: link types,
  `tun`, an address, an `xfrm` read, ping, a tmpfs mount, an `nft` read,
  `unshare` (including a rootless user+network namespace), `/dev/kvm` and
  QEMU with KVM, and a listener on port 80. The listener counts only if a
  socket on port 80 shows up in LISTEN in `/proc/net/tcp*`; the probe stops
  only its own `nc`.

These are permission and kernel-feature tests: each creates an object and
deletes it. None of them brings up a protocol with a peer; that is phase 3.

[`cgroup-write.sh`](cgroup-write.sh) makes real cgroup v2 writes, but only
in a child cgroup it creates itself (`probe-<pid>`). At the container's own
cgroup root it rewrites `memory.max` with its current value, which tests the
permission without changing the limit. A trap removes what it made.

The lab host is the CHR `up016`: RouterOS **7.25.3** x86_64 under KVM on
orca, with nested virtualization (`-cpu host`), p1 license, running app-t3code
`0.1.16-app.253`. The probes run through `/container/shell` (no `user=` means
the image user; `user=root` or `user=nobody` override it) in three
containers:

| Container | Image | Mode | How it was made |
|---|---|---|---|
| `app-t3code` | `ghcr.io/tikoci/app-t3code:0.1` | unprivileged | the `/app` install from `app/t3code.tikapp.yaml` |
| `lab-alpine` | `alpine:3.22` | unprivileged | plain `/container/add`, own veth on bridge `br-lab` |
| `lab-alpine-priv` | `alpine:3.22` | `privileged=yes` | the same, second veth |

The two Alpine containers differ only in `privileged=yes`. Privileged mode
is tried on plain `/container`s, not on the app, because turning it on for
the app means applying new YAML (`privileged: true` under the service, root
README), and `/app/set yaml=` wipes the app's volume (AGENTS.md, Gotchas).
The Docker rows are the same probe in Docker 29.9 on orca (default seccomp
and capabilities), for comparison. Raw output is in [`results/`](results/),
all from probe version 2, run on 2026-12-14.

## Results so far (7.25.3 x86 CHR)

| Run | uid | CapEff | `ping_group_range` | `/dev` entries | Tests that pass |
|---|---|---|---|---|---|
| app, `node` | 1000 | `0` | `65534 65534` | 22 | `unshare -U`, rootless veth, rootless tun |
| app, `user=root` | 0 | `3fffffffff` | `65534 65534` | 22 | vxlan, bridge, veth links; `tun`; address add; `xfrm` read; ping; tmpfs mount; `nft list`; `unshare -U`/`-n`; rootless veth/tun; `/dev/kvm`; QEMU with KVM; listen on 80 |
| Alpine, `nobody` | 65534 | `0` | `65534 65534` | 22 | `unshare -U` |
| Alpine, root | 0 | `3fffffffff` | `65534 65534` | 22 | vxlan, bridge, veth links; address add; ping; tmpfs mount; `unshare -U`/`-n`; `/dev/kvm` access; listen on 80 |
| Alpine privileged, `nobody` | 65534 | `0` | `1 0` | 414 | `unshare -U` |
| Alpine privileged, root | 0 | `3fffffffff` | `1 0` | 414 | the same as unprivileged Alpine root |
| Docker Alpine, `nobody` | 65534 | `0` | `0 2147483647` | 17 | ping, listen on 80 |
| Docker Alpine, root | 0 | `a80425fb` | `0 2147483647` | 17 | ping, listen on 80 |

The Alpine rows don't cover everything the app rows do. BusyBox `ip` has no
`tuntap` or `xfrm` command (a usage error, not a kernel answer), the
rootless veth/tun tests need iproute2 and are skipped, and Alpine has no
`nft` or QEMU.

Everywhere on RouterOS: `CapBnd 3fffffffff`, `Seccomp 2`, kernel `5.6.3-64`,
`ip_unprivileged_port_start` 1024 (Docker: 0), `/dev/net/tun` present with
mode 666 (Docker: absent). cgroup v2 is mounted read-write (`nsdelegate`,
controllers `cpuset cpu io memory pids`), with the container's processes in
its `/init` child (finding 7).

### Findings

1. **Root is the lever, not privileged mode.** Root in a container gets
   the full capability set whether the container is privileged or not. A
   non-root user gets none in either mode. Between the two otherwise
   identical Alpine containers, three things differed:
   - `/dev` (22 → 414 entries, e.g. `loop-control`, `mem`, `kmsg`, `ttyS0`)
   - `ping_group_range` (`65534 65534` → `1 0`, which turns unprivileged
     ICMP sockets off)
   - `user.max_user_namespaces` (`2147483647` → `7445`)

   The probe reads other settings too, but these are the differences it
   saw, not a full list of what privileged mode does. The capability part
   repeats the
   [2026-11-24 result](https://github.com/tikoci/app-t3code/issues/7#issuecomment-7137563446)
   on 7.25.2, now with the app image's `node` user and functional tests.
2. **Root in a RouterOS container is stronger than Docker's default root.**
   Docker drops to `a80425fb` (no `CAP_NET_ADMIN`, `CAP_SYS_ADMIN`, …) and
   blocks `unshare` in seccomp; RouterOS keeps every capability. On RouterOS,
   `/container/shell user=root` has the capabilities of
   `docker run --cap-add=ALL`, with seccomp still on.
3. **As root, the kernel refuses some link types.** For `dummy`,
   `wireguard`, `gre`, `macvlan` and `ipvlan`, root gets `Unknown device
   type` from iproute2 (app) and `Not supported` from BusyBox (Alpine), in
   both modes. `vxlan`, `bridge`, `veth` and `tun` work as root. Non-root
   users get `Operation not permitted` for every type, so their runs don't
   show which types the kernel has. So kernel WireGuard doesn't work in a
   container on this kernel. A userspace one (`wireguard-go`, boringtun) over
   `tun` is the likely route as root (untested). `/proc/modules` lists 215
   modules, e.g. `vxlan2`, `bridge2`, `nf_tables`, `xfrm_user`, `tun`. The
   `2` names look like RouterOS's own variants; that is a guess from the
   names, not a documented fact.
4. **Rootless namespaces work.** `node` can `unshare -U -r -n` and create a
   `veth` pair and a `tun` device in its own user and network namespace, with
   no capabilities. Each test is a short-lived namespace that only creates
   the object. Such a namespace can't reach the container's own interface.
   Running a protocol inside one (two BIRD instances over a veth pair, say)
   is the proposed use, not yet tested.
5. **`/dev/kvm` is there on a nested-KVM CHR.** It's present without
   privileged mode (mode 600, so root only), and QEMU 10.0.13 from the `labs`
   group starts with `-accel kvm` as root. `node` gets "Permission denied".
   This depends on the host exposing virtualization to the CHR; real RouterOS
   hardware is the arm64/hardware track.
6. **`devices=` is hardware passthrough, not device nodes, and nothing tried
   on this CHR could be passed.** `/container` and `/app` `devices=` list the
   router's PCI and SCSI hardware (`0000:00:0d.0` is the virtio NIC,
   `1:0:0:0` the DVD drive, which "provides `/dev/sr0`"), not Docker-style
   `--device /dev/...`, so it can't grant `/dev/ppp` or `/dev/net/tun`.
   `/dev/net/tun` is already present (mode 666) in every mode, and
   `/dev/ppp` is absent in every mode. Two devices were tried:
   - The unused VGA, `0000:00:02.0`, was refused as "ambiguous value of
     device" in every spelling tried: bare, quoted, over the CLI and REST,
     shortened, and as an array.
   - `1:0:0:0` was accepted but stored as `1:0:0:0:0:0:0`, and the container
     then failed every start with `could not acquire devices: could not find
     dev sr0 (6)`.

   Completion offers `:` as a separator inside the value, so the parser
   probably splits at `:`; that is a hypothesis. Setting `devices=` on a
   running container kills and restarts it. Real hardware (a USB or PCI
   device the router doesn't own) is the next place to try.
   [Evidence](results/7.25.3-x86-chr-devices.txt).
7. **Root can manage cgroups below the container, not the container's
   own.** The container's cgroup root holds its processes in `/init`. As root
   ([`cgroup-write.sh`](cgroup-write.sh)), in both modes and both images:
   - make a child cgroup
   - enable `memory` and `pids` in it (off until then)
   - set `memory.max`/`pids.max` on a grandchild and move a process in

   Rewriting the container's own `memory.max`, even with its current value,
   is refused for every user. BusyBox reports `Operation not permitted`, and
   dash a generic `I/O error` for the same failed write. That matches the
   `nsdelegate` boundary: RouterOS's `memory-max` and `cpu-list` stay the
   operator's. Non-root users can't create a child, in either mode. So root
   could fence a lab VM or a runaway agent inside the app's budget, without
   changing the budget. [Output](results/7.25.3-x86-chr-cgroup-write.txt).
8. **`/app/set devices=` keeps the app's volumes.** Unlike `yaml=`, it
   behaves like `environment=`. The test:
   - an offline backup first, a 4 KiB random sentinel in `/data`, and a
     `home-manifest.ts` run
   - `devices=1:0:0:0` set while the app was disabled. RouterOS copies the
     value to the container only when the app is enabled. The container then
     fails to start as in 6, and RouterOS retries about every 10 s.
   - `devices=""` and a start: the sentinel's hash matched, and the manifest
     comparison showed only start noise (one more pairing link, 6 MB more
     used on the disk)

### What this means for app-t3code's tools (first pass)

These are prerequisites measured, not tools run. Whether a tool or protocol
actually works with a RouterOS peer is phase 3.

- As `node` (the app's default), the README's "needs `CAP_NET_RAW`/
  `CAP_NET_ADMIN`" rows stay refused on RouterOS, as they are under Docker.
  `ping` as `node` fails too: iputils asks for a raw socket because gid 1000
  is outside `65534 65534`.
- From `/container/shell app-t3code user=root`, these prerequisites pass:
  - link, address and `tun` creation, which OpenVPN, ZeroTier and a
    userspace WireGuard would need
  - an `nft` read (rule changes untested)
  - a port-80 listener
  - the full capability set that live capture needs (capture itself
    untested)

  Whether T3's agents should ever get root is a design question for #71 and
  SECURITY.md, not a lab result.
- `node` can't listen below port 1024 (`ip_unprivileged_port_start` is
  1024 on RouterOS, 0 under Docker), so BGP on 179 needs root there.
- Rootless namespaces are a possible no-privilege lab path for `routing`
  (BIRD) and similar tools inside the container, still to be tried.

## Still to do (#7 plan)

- **Phase 1 is done.** One combination is not measured: a non-root user in
  a privileged container *of the app image*, on capabilities and on cgroup
  writes. Getting there takes either new YAML on the app (which wipes its
  volume) or a separate `/container` from the app image (a second 3 GB
  extraction). The privileged Alpine `nobody` runs are the stand-in: no
  capabilities, no cgroup child.
- **`devices=` on real hardware** (finding 6), whenever a router with a
  spare USB or PCI device is in the lab.
- **Phase 2: health checks.** 7.25.3's `/container` has `healthcheck-cmd`,
  `-interval`, `-timeout`, `-retries`, `-start-period`, `-start-interval`,
  `stop-on-unhealthy` and `restart-policy`. Check how `/app` YAML exposes
  them, what RouterOS runs and logs, and whether a `t3app` check fits.
- **Phase 3: protocols** against a peer CHR, tier by tier, producing the
  tools ↔ RouterOS commands/protocols map.
