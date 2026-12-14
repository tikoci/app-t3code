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
- namespace sysctls (`ping_group_range`, `ip_unprivileged_port_start`)
- `/dev`, mounts, cgroups, the kernel modules and file systems the host shows
- functional tests that create and delete one object each: link types,
  `tun`, an address, `xfrm`, ping, a tmpfs mount, `nft`, `unshare`
  (including a rootless user+network namespace), `/dev/kvm` and QEMU with
  KVM, and a listener on port 80

[`cgroup-write.sh`](cgroup-write.sh) goes one step further than `test -w`:
it makes real cgroup writes and puts everything back afterwards.

The lab host is the CHR `up016`: RouterOS **7.25.3** x86_64 under KVM on
orca, with nested virtualization (`-cpu host`), p1 license, running app-t3code
`0.1.16-app.253`. The probe runs through `/container/shell` (no `user=` means
the image user, `user=root` or `user=nobody` override it) in three
containers:

| Container | Image | Mode | How it was made |
|---|---|---|---|
| `app-t3code` | `ghcr.io/tikoci/app-t3code:0.1` | unprivileged | the `/app` install from `app/t3code.tikapp.yaml` |
| `lab-alpine` | `alpine:3.22` | unprivileged | plain `/container/add`, own veth on bridge `br-lab` |
| `lab-alpine-priv` | `alpine:3.22` | `privileged=yes` | the same, second veth |

Privileged mode is toggled on plain `/container`s, never on the app: changing
an `/app`'s YAML wipes its volume (AGENTS.md, Gotchas). The Docker rows are
the same probe in Docker 29 on orca (default seccomp and capabilities), for
comparison. Raw output is in [`results/`](results/).

## Results so far (7.25.3 x86 CHR)

| Run | uid | CapEff | `ping_group_range` | `/dev` entries | Tests that pass |
|---|---|---|---|---|---|
| app, `node` | 1000 | `0` | `65534 65534` | 22 | `unshare -U`, rootless veth, rootless tun |
| app, `user=root` | 0 | `3fffffffff` | `65534 65534` | 22 | vxlan, bridge, veth links; `tun`; address add; `xfrm` read; ping; tmpfs mount; `nft list`; `unshare -U`/`-n`; rootless veth/tun; `/dev/kvm`; QEMU with KVM; listen on 80 |
| Alpine, `nobody` | 65534 | `0` | `65534 65534` | 22 | `unshare -U` |
| Alpine, root | 0 | `3fffffffff` | `65534 65534` | 22 | as app root (BusyBox `ip` has no `tuntap`/`xfrm`; no `nft`, no QEMU) |
| Alpine privileged, `nobody` | 65534 | `0` | `1 0` | 414 | `unshare -U` |
| Alpine privileged, root | 0 | `3fffffffff` | `1 0` | 414 | the same as unprivileged root |
| Docker Alpine, `nobody` | 65534 | `0` | `0 2147483647` | 17 | ping, listen on 80 |
| Docker Alpine, root | 0 | `a80425fb` | `0 2147483647` | 17 | ping, listen on 80 |

Everywhere on RouterOS: `CapBnd 3fffffffff`, `Seccomp 2`, kernel `5.6.3-64`,
`ip_unprivileged_port_start` 1024 (Docker: 0), `/dev/net/tun` present with
mode 666 (Docker: absent). cgroup v2 is mounted read-write (`nsdelegate`,
controllers `cpuset cpu io memory pids`), with the container's processes in
its `/init` child (finding 7).

### Findings

1. **Root is the lever, not privileged mode.** Root in a container gets
   the full capability set whether the container is privileged or not, and
   it passes every functional test that the kernel supports. A non-root
   user gets no capabilities in either mode. Privileged mode changes two
   things: `/dev` (22 → 414 entries, e.g. `loop-control`, `mem`, `kmsg`,
   `ttyS0`) and `ping_group_range` (`65534 65534` → `1 0`, which turns
   unprivileged ICMP sockets off). This repeats the
   [2026-11-24 result](https://github.com/tikoci/app-t3code/issues/7#issuecomment-7137563446)
   on 7.25.2, now with the app image's `node` user and functional tests.
2. **Root in a RouterOS container is stronger than Docker's default root.**
   Docker drops to `a80425fb` (no `CAP_NET_ADMIN`, `CAP_SYS_ADMIN`, …) and
   blocks `unshare` in seccomp; RouterOS keeps every capability. On RouterOS,
   `/container/shell user=root` is effectively `docker run --cap-add=ALL`
   with seccomp still on.
3. **The kernel decides which links exist.** RouterOS's kernel answers
   "Unknown device type" for `dummy`, `wireguard`, `gre`, `macvlan` and
   `ipvlan`, for any user. `vxlan`, `bridge`, `veth` and `tun` work as root.
   So kernel WireGuard is impossible in a container. A userspace one
   (`wireguard-go`, boringtun) over `tun` should work as root (untested).
   `/proc/modules` lists RouterOS's own modules (215, e.g. `vxlan2`,
   `bridge2`, `nf_tables`, `xfrm_user`, `tun`). Names with a `2` are
   RouterOS's variants.
4. **Rootless namespaces work.** `node` can `unshare -U -r -n` and build
   `veth` pairs and `tun` devices in its own user and network namespace, with
   no capabilities. These topologies can't reach the container's own
   interface, but they are enough for self-contained protocol labs (two BIRD
   instances over a veth pair, for instance).
5. **`/dev/kvm` is there on a nested-KVM CHR.** It's present without
   privileged mode (mode 600, so root only), and QEMU 10.0.13 from the `labs`
   group starts with `-accel kvm` as root. `node` gets "Permission denied".
   This depends on the host exposing virtualization to the CHR; real RouterOS
   hardware is the arm64/hardware track.
6. **`devices=` is hardware passthrough, not device nodes, and on this CHR
   nothing could be passed.** `/container` and `/app` `devices=` list the
   router's PCI and SCSI hardware (`0000:00:0d.0` is the virtio NIC,
   `1:0:0:0` the DVD drive, which "provides `/dev/sr0`"), not Docker-style
   `--device /dev/...`, so it can't grant `/dev/ppp` or `/dev/net/tun`.
   `/dev/net/tun` is already present (mode 666) in every mode, and
   `/dev/ppp` is absent in every mode. On 7.25.3 the value parser splits at
   `:`. Every PCI address, quoted or not, over the CLI or REST, is refused
   as "ambiguous value of device". `1:0:0:0` is accepted but stored as
   `1:0:0:0:0:0:0`, and the container then fails every start with `could
   not acquire devices: could not find dev sr0 (6)`. Setting `devices=` on
   a running container kills and restarts it. Real hardware (a USB or PCI
   device the router doesn't own) is the next place to try it.
   [Evidence](results/7.25.3-x86-chr-devices.txt).
7. **Root can manage cgroups below the container, not the container's
   own.** The container's cgroup root holds its processes in `/init`. As root
   ([`cgroup-write.sh`](cgroup-write.sh)), a child cgroup can be made, the
   `memory` and `pids` controllers enabled, `memory.max`/`pids.max` set, and
   a process moved in. Writing the container's own `memory.max` fails
   (`Operation not permitted`), which is the `nsdelegate` boundary: RouterOS's
   `memory-max` and `cpu-list` stay the operator's. Non-root users can't
   write anything there. So root could fence a lab VM or a runaway agent
   inside the app's budget, without changing the budget.
   [Output](results/7.25.3-x86-chr-cgroup-write.txt).
8. **`/app/set devices=` keeps the app's volumes.** Unlike `yaml=`, it
   behaves like `environment=`. With an offline backup taken, a 4 KiB
   random sentinel planted in `/data` and a `home-manifest.ts` run, the app
   got `devices=1:0:0:0` while disabled. RouterOS copies the value to the
   container only when the app is enabled. The container then fails to start
   as in 6, and RouterOS retries about every 10 s. After `devices=""` and a
   start, the sentinel's hash matched and the manifest comparison showed
   only start noise (one more pairing link, 6 MB more used on the disk).

### What this means for app-t3code's tools (first pass)

- As `node` (the app's default), the README's "needs `CAP_NET_RAW`/
  `CAP_NET_ADMIN`" rows stay refused on RouterOS, as they are under Docker.
  `ping` as `node` fails too: iputils asks for a raw socket because gid 1000
  is outside `65534 65534`.
- The same tools work from `/container/shell app-t3code user=root`: `nft`,
  `ip` changes, `tun` (OpenVPN, ZeroTier, and likely userspace WireGuard),
  live capture, low ports. Whether T3's agents should ever get that is a
  design question for #71 and SECURITY.md, not a lab result.
- `node` can't listen below port 1024 (`ip_unprivileged_port_start` is
  1024 on RouterOS, 0 under Docker), so BGP on 179 needs root there.
- Rootless namespaces open a no-privilege lab path for `routing` (BIRD) and
  the like, inside the container.

## Still to do (#7 plan)

- **Phase 1 is done.** Dropped: the app image as `node` in a privileged
  container. `/app` has no `privileged` property, so it would be a separate
  `/container` with a second 3 GB extraction. Findings 1 and 7 already show
  that a non-root uid gets no capabilities and no cgroup writes in either
  mode, whatever the image.
- **`devices=` on real hardware** (finding 6), whenever a router with a
  spare USB or PCI device is in the lab.
- **Phase 2: health checks.** 7.25.3's `/container` has `healthcheck-cmd`,
  `-interval`, `-timeout`, `-retries`, `-start-period`, `-start-interval`,
  `stop-on-unhealthy` and `restart-policy`. Check how `/app` YAML exposes
  them, what RouterOS runs and logs, and whether a `t3app` check fits.
- **Phase 3: protocols** against a peer CHR, tier by tier, producing the
  tools ↔ RouterOS commands/protocols map.
