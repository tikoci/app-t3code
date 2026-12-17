# What a container on RouterOS can do: lab results (#7)

**Started 2026-12-14, habitat C** (orca, x86_64, KVM). Issue
[#7](https://github.com/tikoci/app-t3code/issues/7), plan in
[this comment](https://github.com/tikoci/app-t3code/issues/7#issuecomment-7704381453).
The goal is a map from the Linux tools in app-t3code to the RouterOS commands
and protocols they work with, and what each needs when the container runs on
RouterOS. This folder holds the evidence. General findings go to the
[routeros-skills](https://github.com/tikoci/routeros-skills) `routeros-container`
skill. App-specific ones go to README's *Privileges by tool* table.

This is a research topic folder: it grows over several sessions. Phase 1
(capabilities), phase 2 (health checks) and phase 3's tier U (user-space
protocols against RouterOS peers) are below.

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

## Phase 2: health checks (7.25.3 x86 CHR)

Measured on `up016` on 2026-12-14. The checks ran on three containers:

- `lab-alpine` (a plain `/container`)
- `lab-hcimg`, a plain `/container` from an Alpine image with its own
  `HEALTHCHECK`, loaded from a `docker save` tar
- `hclab`, a throwaway `/app` with an Alpine service, added four times with
  different `healthcheck:` and `restart:` YAML

Then one check went on the app's own container. The check script is
[`healthcheck-probe.sh`](healthcheck-probe.sh): it logs who ran it, when and
from where, and exits with a code set from `/container/shell`. Commands and
outputs are in
[`results/7.25.3-x86-chr-healthcheck.txt`](results/7.25.3-x86-chr-healthcheck.txt),
the container log in
[`results/7.25.3-x86-chr-healthcheck-log.txt`](results/7.25.3-x86-chr-healthcheck-log.txt).
Everything was removed afterwards. The app is back on its YAML, with no check.

### Findings

1. **RouterOS runs Docker-style health checks, with its own timing.**
   `/container` has `healthcheck-cmd`, `-interval`, `-timeout`, `-retries`,
   `-start-period` and `-start-interval`, and `default-healthcheck-*` fields
   copied from the image config. The defaults are Docker's: 30 s, 30 s, 3, 0
   and 5 s. The timing measured:
   - checks run every `start-interval` for the whole start period, even
     after the first one passed (healthy at 2 s, checks every 2 s until
     20 s), then every `interval`. Docker switches to `interval` as soon as
     a check passes; RouterOS didn't.
   - failures inside the start period are ignored ("within start period,
     ignore"). Only runs whose checks failed from the start were measured;
     whether an early pass ends that grace, as in Docker, is untested.
   - `retries` failures in a row make the container unhealthy, and one
     passing check makes it healthy again
   - after a timeout, the next check starts `interval` after the timeout

   Every health-check change recorded here restarted the container. Each
   of them changed the command; a change to a timing field alone wasn't
   isolated.
2. **A health check replaces the `running` flag.** A container with a
   check goes `starting-with-healthcheck` → `healthy` or `unhealthy`, and
   `running` is never set. `/container/print where running` doesn't count it,
   and a REST poll for `.running == "true"` never matches. The terse flag is
   `H` instead of `R`. `/app` shows nothing of it: the app's `running` stays
   `true` and its `status` empty, whether healthy or not.
3. **The check runs like `/container/shell`.** It is started from outside
   the container (PPID 0), not as a child of PID 1, so `t3code-init` never
   sees it. It runs as the container's user (`user:` in the YAML; `node`,
   uid 1000, in the app). On a container with `env=` and `workdir=` set, a
   check saw the env (`HCVAR`, `HOME`, the image's `PATH`), the working
   directory and umask `0000` (evidence 7b). Its form decides how it runs:
   - A plain string runs through a shell: `/bin/sh` for Alpine, whose
     `default-shell` is `/bin/sh -c`. Whether RouterOS uses an image's own
     `SHELL` (the app's is `/bin/bash -o pipefail -c`) is untested. Commas
     in a plain string are safe.
   - `CMD,<arg>,<arg>…` runs without a shell, with the arguments split at
     each comma.
   - `CMD-SHELL,<command>` runs `<command>` through the shell, but it is
     also split at commas: `CMD-SHELL,printf '<%s>' a,b x` printed `<a>` and
     passed.
   - `NONE`, or a set empty value, turns the check off, including the
     image's. Unsetting `healthcheck-cmd` brings the image's check back.
4. **A check that times out keeps running.** RouterOS marks the try as
   `timeout` and starts the next one on schedule, but it doesn't kill the
   process. With a 40 s check and a 5 s timeout, three were running at
   once. A check has to bound itself (`curl -m`, `timeout`), or hung checks
   pile up in the container.
5. **What RouterOS reports.** `healthcheck-status` holds the last result
   (`good`, `failed with exit code N, tries 2/2`, `timeout, tries 1/2`) and
   the check's stdout and stderr, cut to about 1 KB (1034 of 2760 characters,
   no marker). The log gets only the transitions, at `container,info`:
   `*** healthy`, `*** unhealty` (RouterOS's spelling) and
   `*** stop on unhealty`. The check's output never reaches the log, even
   with `logging=yes`.
6. **Acting on it.** `stop-on-unhealthy=yes` stops the container when it
   turns unhealthy. With `restart-policy=no`, it stays stopped. With
   `on-failure`, RouterOS restarts it (`*** auto restart #1 in 0s`) until
   `restart-max-count`, then logs `*** max restart count 3 reached` and stays
   stopped. `restart-policy` offers `always`, `no` and `on-failure`.
7. **`/app` YAML sets the check, and nothing else about health.**
   - `healthcheck:` maps `test`, `interval`, `timeout`, `retries`,
     `start_period`, `start_interval` and `disable` onto the container. A
     list `test` is stored comma-joined (`CMD-SHELL,<command>`), so the comma
     split in finding 3 applies. A string `test` is stored as-is. Unset keys
     are written as Docker's defaults. `disable: true` stores an empty
     command (off), and `["NONE"]` stores `NONE`.
   - `restart:` doesn't reach the container. With `always`, `on-failure`,
     `unless-stopped`, `"no"` or no key at all, `restart-policy` stays `no`
     (the shipped `app/t3code.tikapp.yaml` has `unless-stopped`). `/app`
     restarts the service itself instead, whatever `restart:` says: an
     enabled app's container was started again about 10 s after it exited
     with status 1, after a clean exit 0, and after a manual
     `/container/stop`. These were plain `*** start` lines with
     `restart-count` 0, not the policy's `*** auto restart #n`
     ([log](results/7.25.3-x86-chr-app-restart-log.txt)). Only
     `disabled=yes` keeps an app stopped. There is no YAML key for
     `stop-on-unhealthy`, and `/app set` has no health or restart argument.
     `container_name:` is ignored too: with `container_name: zzname` in app
     `cnlab`, the container was `app-cnlab`.
   - Setting a check with `/container/set` on an app's container works until
     the next `/app` enable, which rebuilds the container from the app's YAML.
     A check set on `app-t3code` ran, as uid 1000, and was gone after
     `disabled=yes`, `disabled=no`.

   The [restraml schema](https://tikoci.dev/restraml/routeros-app-yaml-schema.latest.json)
   allows only `test`, `interval`, `timeout`, `retries` and `start_period`,
   with `additionalProperties: false`, so it rejects `start_interval` and
   `disable`, which RouterOS accepts and maps.
8. **The image's own `HEALTHCHECK` runs.** RouterOS copies it into
   `default-healthcheck-*` (`CMD,/bin/sh,-c,…`, 7 s, 4, 2 s, 9 s, 3 s, as
   built) and runs it when `healthcheck-cmd` is unset. That was a plain
   `/container` from a tar. A `/app` with an image from a registry is the
   case still to see. The `/app` without a `healthcheck:` key leaves
   `healthcheck-cmd` unset on its container, as `app-t3code` shows, so an
   image check should apply there too. `docker save` from Docker 29 needs
   `--platform linux/amd64`; the multi-platform archive failed with
   `no config found in manifest`.

### What this means for app-t3code (to decide)

Health is informational on an `/app`: RouterOS can show and log it, but
`/app` can't be told to act on it (finding 7). `/app` already restarts a
container that exits, so a check would add visibility, not recovery. The expected lasting way to
give the app a check without a YAML change (which wipes the volume) is a
`HEALTHCHECK` in the image, delivered by `/app/update`. That route is
inferred (finding 8): before shipping, push a `:sha-` image with a
`HEALTHCHECK` and see `/app/update` bring the check to an installed app.

What one would give operators:

- the `H`/unhealthy flag in `/container` and WebFig
- a transition line in `/log`, which RouterOS scripts and log actions can
  act on
- one status line readable over the API without a shell, e.g. the server
  state plus "groups installing" or "unpaired"

What it would cost or change:

- **The `running` flag goes away** (finding 2). `test/integration/app-install.test.ts`
  and the `chr-app-lab` skill poll `.running == "true"`, and README's
  integration-test steps describe the same poll; all need to accept
  `healthy`. Operators' scripts that use `where running` would miss the app.
- **No lasting opt-out.** Turning it off takes `healthcheck: disable: true`
  in YAML (a wipe) or `/container/set`, which doesn't last. An environment
  switch read by the check can only skip the check's work and pass: RouterOS
  still starts it every interval, and the container still shows
  `healthy` instead of `running`, so it doesn't help scripts that look for
  `running`.
- **A process every interval.** curl to T3's well-known endpoint took 49 ms
  and `t3app status --json` 200 ms as `node` on idle x86 KVM. arm64 is
  unmeasured (`t3app status` takes about 6 s under TCG).
- **The check must bound itself** (finding 4). It must also avoid commas
  in its shell form: Docker stores the Dockerfile's
  `HEALTHCHECK CMD <string>` as `CMD-SHELL`, which RouterOS cuts at commas.

If it ships, the agent-tools review's rule applies: server health and group
readiness are separate
([REVIEW.md](../2026-11-agent-tools/REVIEW.md)). The exit code should mean
"T3 answers on its port", and group or pairing state should only appear in
the output. A `t3app health` verb in exec form (`["t3app", "health"]`)
would fit the CLI conventions. Whether to ship it is a decision for an
issue, not part of this research.

## Phase 3: protocols against RouterOS peers

Phase 3 runs the image's tools against real RouterOS, tier by tier
(the tiers in
[routeros-protocol-map.md](../2026-11-agent-tools/routeros-protocol-map.md)):
**U** user space, **R** raw sockets, **A** interface and tunnel admin. Tier U
is below; R and A follow in their own PRs.

### Lab

Two peers, because an agent in the app meets RouterOS in two places:

- **the host**, `up016`, on the app's own bridge: the container is
  `172.18.0.2` on `internal`, the host `172.18.0.1`. Nothing is routed or
  NATed between them, and the host is the only router the container is
  L2-adjacent to.
- **a router beyond it**, `peer7`: a second quickchr CHR (7.25.3 x86, free
  license, `user-manager` and `iot` packages) on a `socket::lab7` link to a
  new `ether2` on `up016`. The link is `172.31.77.0/24` (`up016` `.1`,
  `peer7` `.2`), and `peer7` has a route to `172.18.0.0/24` via `.1`.

```sh
quickchr add --name peer7 --version 7.25.3 --cpu 1 --mem 1024 \
  --add-network user --add-network socket::lab7,capture=off
quickchr start peer7
quickchr set peer7 --package user-manager --package iot
# up016: disable the app, shut down, then
quickchr set up016 --add-network socket::lab7   # becomes ether2
```

`capture=off` gives `peer7`'s link NIC a capture filter that
`quickchr set peer7 --capture ether2=on|off` switches, which writes a pcap of
the link on the lab host. The p1 trial license wasn't applied to `peer7`:
quickchr 0.10 no longer reads credentials from the keychain, and orca has
none saved. So the throughput numbers below say nothing about speed. They
show only that data flowed.

[`tier-u.sh`](tier-u.sh) runs on the lab host with centrs and jq. It
configures both routers, drives every test and removes what it added
(`teardown` alone repeats the removal). It uploads
[`tier-u-ctr.sh`](tier-u-ctr.sh) into the container and runs it there one
subcommand at a time (listeners, clients, collection), each well under
RouterOS's 60 s reply limit. The container side's output comes back
base64-encoded because some `/container/shell` replies arrived with line
breaks missing (finding 9). The lab user's password is random, uploaded as a
file and never printed. The transcript is
[`results/7.25.3-x86-chr-tier-u.txt`](results/7.25.3-x86-chr-tier-u.txt).

### Tier U results (7.25.3 x86, as `node`)

Every row ran as `node` (uid 1000, CapEff 0) in the unprivileged app
container, unless the last column says otherwise. "Host" is `up016` on the
app bridge; "peer" is `peer7` beyond it.

| RouterOS side | Protocol / port | Tool in the image (group) | Direction | Result |
|---|---|---|---|---|
| `/snmp` | SNMP v2c, UDP 161 | `snmpwalk`, `snmpget` (core) | container → peer | works |
| `/snmp/send-trap`, `trap-target` | SNMP trap, UDP **162** | `socat` listener, `tshark` decode (core, `capture`) | peer → container | `node` can't bind 162 (`Permission denied`); works from `user=root` (finding 3) |
| `/ip/dns` `allow-remote-requests` | DNS, UDP 53 | `dig` (core) | container → peer | works |
| `/user-manager` | RADIUS auth, UDP 1812 | `radtest` (core, `freeradius-utils`) | container → peer | Access-Accept; Access-Reject for a wrong password |
| `/radius/incoming` | RADIUS CoA/Disconnect, UDP 3799 | `radclient` (core) | container → peer | signed Disconnect-NAK (no such session), so the exchange works |
| `/tool/bandwidth-server` | btest, TCP 2000 + UDP | `centrs btest client` (core) | container → peer | TCP and UDP, receive and transmit |
| `/tool/bandwidth-test` | btest, TCP 2000 + UDP | `centrs btest server` on 2000 (core) | host, peer → container | one TCP connection works. RouterOS's default 20 (also 2) gets `test unsupported` ([centrs#653](https://github.com/tikoci/centrs/issues/653)). UDP works from the host; from the peer, UDP receive gets nothing (finding 2) |
| `/routing/bgp` | BGP, TCP 179 | BIRD (`routing`) on port 1179 | host, peer → container | sessions up, prefixes both ways. RouterOS dials `remote.port=1179`, so nobody binds 179 (finding 3) |
| `/routing/bgp` | BGP, TCP 179 | BIRD (`routing`) | container → peer | session up, prefixes both ways (exploratory run, not in `tier-u.sh`). BIRD dials 179 from a high port and listens on 1179 |
| `/system/logging/action` `target=remote` | syslog, UDP (port set: 5514) | `socat` (core) | peer → container | works. RouterOS sends no line end, so the messages run together in a file |
| `/ip/traffic-flow` | NetFlow v9, UDP (port set: 9995) | `nfcapd`, `nfdump` (`capture`) | peer → container | works: flows to, from and through the peer's `ether2` |
| `/tool/sniffer` streaming | TZSP, UDP (port set: 37008) | `tshark -i udpdump` (`capture`) | peer → container | works live without any capability; decodes as `tzsp:eth:ip:icmp` (finding 4) |
| `/iot/mqtt` (`iot` package) | MQTT, TCP 1883 | broker `uvx --from amqtt amqtt`; `mosquitto_pub`/`_sub` (core) | both | the peer publishes to the container's broker and receives what the container publishes. The image has no broker (finding 6) |
| `/tool/fetch` | HTTP (port set: 8080) | `python3 -m http.server` (core) | peer → container | works |
| WebFig, `/ip/service www` | HTTP, TCP 80 | `curl` (core) | container → peer | works |
| MNDP | UDP 5678 broadcast | `centrs discover` (core) | host ↔ container | finds the host on `internal/veth-app-t3code`. The peer is past an L3 hop, so it isn't seen (expected) |
| MAC-Telnet | UDP 20561, L2 | `centrs execute <mac> --via mac-telnet` (core) | container → host | works |
| API, REST | TCP 8728, 80 | `centrs execute --via native-api\|rest-api` (core) | container → host, peer | works |
| SSH | TCP 22 | `centrs execute --via ssh` (core) | container → host | reached; `auth/failed` because centrs SSH takes keys only, and only a password was given. Key login untested |
| ICMP echo | — | `ping` (iputils, core) | container → peer | **refused** as `node`: gid 1000 is outside `ping_group_range` `65534 65534` (phase 1). Tier R |

### Findings (tier U)

1. **Tier U needs no privilege on RouterOS.** Every user-space protocol
   above worked as `node` in the unprivileged app container except SNMP
   traps, which need a port below 1024. None needed `privileged`,
   `devices=` or root.
2. **The app's masquerade changes what a peer beyond the host sees.**
   `/app` adds a dynamic rule, `chain=srcnat action=masquerade
   in-interface=internal`. Every new flow the container opens is rewritten
   to the host's egress address (`172.31.77.1` here), so:
   - The peer must name the **host's** address wherever it checks the
     sender: User Manager's `/user-manager/router`, `/radius` for incoming
     CoA, and the BGP `remote.address` when BIRD dials out. NetFlow shows
     the RADIUS flows as `172.31.77.1 → 172.31.77.2:1812`.
   - Flows the peer opens toward the container (`172.18.0.2`, with a route
     on the peer) keep their addresses, and so do their replies. No
     `dst-nat` is needed. Syslog, NetFlow, TZSP, MQTT, fetch, BGP to 1179
     and btest's control connection all worked that way.
   - A **new flow from the container in answer to the peer** breaks. btest
     UDP receive with the peer as client got nothing: the container's UDP
     data left as `172.31.77.1:2017` and the peer answered with ICMP
     ([capture](results/7.25.3-x86-chr-tier-u-nat-capture.txt)). A static
     `srcnat action=accept` for the peer, placed above the dynamic rule,
     fixed it (0 → 181 Mbps in the transcript). Whether that rule stays
     above the dynamic one after the app is re-enabled is untested.
   - The host itself is unaffected: traffic to the router is not
     source-NATed. btest UDP receive from the host worked, as did BGP and
     MNDP.
3. **Ports below 1024 decide the rest of tier U.** `node` can't bind below
   1024 (`ip_unprivileged_port_start` is 1024, phase 1). That matters only
   where RouterOS can't be told another port. BGP can: RouterOS dials any
   `remote.port`, and BIRD dials 179 from a high port. Syslog, NetFlow,
   TZSP, MQTT and fetch can too. SNMP traps can't: `/snmp` has a
   `trap-target` but no trap port, so a receiver needs 162 and root, or a
   `dst-nat` on the host. As root, `socat` on 162 received the trap and
   `tshark` decoded it (community `public`, the OID and `lab7-trap`).
4. **Live TZSP works without capture privileges.** Wireshark's `udpdump`
   extcap listens on a UDP port and hands the payload to the TZSP dissector,
   so `tshark -i udpdump -o extcap.udpdump.port:37008 -o
   extcap.udpdump.payload:tzsp` decoded RouterOS's sniffer stream live as
   `node`. Run `udpdump` through the `tshark` wrapper, not directly: it lives
   in the `capture` payload, and on its own it can't load `libwsutil.so.16`.
   The wrapper's `LD_LIBRARY_PATH` reaches it as a child process.
5. **MikroTik's L2 protocols reach the host only.** The container is on the
   host's `internal` bridge, so MNDP discovery and MAC-Telnet work with the
   host and with nothing beyond it. A router on the host's LAN would need
   the container bridged there, which `/app` doesn't do.
6. **No MQTT broker or RADIUS server in the image.** `uvx --from amqtt
   amqtt` started a broker as `node` (24 packages fetched on first use, from
   the uv cache after that). A RADIUS server for RouterOS-as-client (`/radius`
   pointing at the container) wasn't tried: the image has only the
   FreeRADIUS clients.
7. **btest:** `centrs btest client` worked both ways over TCP and UDP
   through the masquerade (UDP receive opens the NAT with a first datagram).
   `centrs btest server` served one TCP connection, and UDP except as in
   finding 2. RouterOS's default TCP test opens 20 connections, and that
   gets `test unsupported` (centrs#653, open).
8. **RouterOS details met on the way** (7.25.3): `/routing/bgp/connection`
   needs `instance=` (`missing =instance=`), and `router-id` belongs to the
   instance. `/ip/traffic-flow/target` takes no `comment`.
   `/iot/mqtt/subscriptions/recv` keeps messages after their broker is
   removed (the transcript lists three from three runs). `tcpdump` as root
   in the image needs `-Z root`, because there is no `tcpdump` user to drop
   to (`Couldn't find user 'tcpdump'`). That one is tier R.
9. **`/container/shell` output lost line breaks.** Through `centrs execute`
   (native API), some replies came back with lines run together, at what
   look like chunk boundaries, e.g. `…/usr/bin/mosquitto_subuvx …`. Whether
   RouterOS or centrs drops them is untested. `tier-u.sh` sidesteps it by
   base64-encoding the container's output.

## Still to do (#7 plan)

- **Phase 2 (health checks) is done** on x86. Still open: an image
  `HEALTHCHECK` delivered to an `/app` from a registry by `/app/update`,
  whether the check uses an image's own `SHELL`, whether an early pass ends
  the start-period grace, a timing-only change restarting the container, and
  the cost of a check on arm64.
- **Phase 1 is done.** One combination is not measured: a non-root user in
  a privileged container *of the app image*, on capabilities and on cgroup
  writes. Getting there takes either new YAML on the app (which wipes its
  volume) or a separate `/container` from the app image (a second 3 GB
  extraction). The privileged Alpine `nobody` runs are the stand-in: no
  capabilities, no cgroup child.
- **`devices=` on real hardware** (finding 6), whenever a router with a
  spare USB or PCI device is in the lab.
- **Phase 3, tier U is done** on x86 (above). Still open in tier U: a
  RADIUS server in the container for RouterOS as client, SNMPv3, centrs SSH
  with a key, `exabgp` through `uvx`, and whether a static NAT accept
  stays above the app's dynamic masquerade across a re-enable.
- **Phase 3, tiers R and A**: raw sockets (ping, ARP, OSPF, LLDP, PPPoE
  discovery, live capture) and tunnels (WireGuard, IPsec, OpenVPN, SSTP,
  L2TP, GRE/VXLAN), against the same two peers and in the same shape. Then
  feed the map into README's *Privileges by tool* table, which today
  records Docker results only.
