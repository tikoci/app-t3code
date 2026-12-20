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
(capabilities), phase 2 (health checks) and phase 3's tiers U (user-space
protocols), R (raw sockets) and A (interfaces and tunnels) against RouterOS
peers are below.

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
  1024 on RouterOS, 0 under Docker), so a BGP speaker that must *listen*
  on local TCP 179 needs root there. Dialing a router's 179 is not
  affected, and RouterOS can dial another port (phase 3, finding 3).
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
**U** user space, **R** raw sockets, **A** interface and tunnel admin, each
below.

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
# start up016, enable the app; then, through centrs execute:
#   peer7: /system/identity/set name=peer7
#   peer7: /ip/address/add address=172.31.77.2/24 interface=ether2
#   peer7: /ip/route/add dst-address=172.18.0.0/24 gateway=172.31.77.1
#   up016: /ip/address/add address=172.31.77.1/24 interface=ether2
```

`capture=off` gives `peer7`'s link NIC a capture filter that
`quickchr set peer7 --capture ether2=on|off` switches, which writes a pcap of
the link on the lab host. The p1 trial license wasn't applied to `peer7`:
quickchr 0.10 no longer reads credentials from the keychain, and orca has
none saved. So the throughput numbers below say nothing about speed. They
show only that data flowed.

[`tier-u.sh`](tier-u.sh) runs on the lab host with centrs and jq. It
uploads [`tier-u-ctr.sh`](tier-u-ctr.sh) into the container and runs it
there one subcommand at a time (listeners, clients, collection). Each call
is sized to stay well under RouterOS's 60 s reply limit. How it keeps the
lab clean:

- It records in a state file what it adds and changes, before or as it
  makes each one: each RouterOS item by id, each setting with the value
  before, each file it uploads to a router, and each directory it makes
  in the container. At the end it undoes exactly those, last first, and
  it does the same on an error or an interrupt. An entry it can't undo
  stays in the state file, and teardown fails; `sh tier-u.sh teardown`
  replays what is left. The state file lives in a private directory
  (`~/.local/state/tier-u`, mode 0700), is created only if absent, and a
  lock lets one run or teardown at a time use it. Setup steps the tests
  depend on stop the run.
- Items it can name in advance are recorded before it makes them: the lab
  user (by name and a comment with the run's tag), the uploaded `.rsc`
  files, the fetched file, the sniffer stop, the container directories.
  Other RouterOS items are recorded by the id the add returns, so a reply
  lost after RouterOS made the item would leave that one item behind.
- It claims only what it made. It stops if a user `lab7` already exists
  on either router, if the container already has a `/tmp/lab`, or if the
  peer's sniffer is running. Every container directory it makes holds a
  `.owner` file with the run's tag (a timestamp plus random digits), and
  teardown stops or removes a directory only if that tag matches, so an
  unclear reply can't hand it someone else's. The exploratory file shows
  the refusals, a teardown that stops short, a run cut off by a host
  reboot and then undone from its state file, and a stale `/tmp/lab`
  from before a kernel restart (block 8).
- In the container, every listener runs as `node` in its own process group
  under `/tmp/lab`, and `stop`, also as `node`, signals only those groups
  and checks BIRD has exited. If the container's kernel restarted since
  `start` (its boot id differs), it signals nothing: those processes are
  gone and their numbers may be someone else's. Root runs only what needs it, on paths the
  host names, with a clean environment and a system `PATH` (the image's
  `PATH` puts directories `node` can write first): copying in the helper
  script, the SNMP trap listener (in a new root directory, and it exits
  after 30 s; `node` decodes what it received) and removing root's
  directories.
- The helper script runs partly as root, and an upload lands world-writable
  (finding 7). So after each upload, root copies it into a directory it
  makes then, removes the upload, and the host compares the copy's SHA-256
  with the local file before anything runs it.
- The lab user's password is random. It reaches each router as an
  uploaded `.rsc` file that is imported and deleted, so it never appears in
  a command line or the transcript. On the lab host it stays in a private
  temporary directory that teardown removes. In the container it goes into
  a new directory with mode 0700 owned by `node`, so the upload's 0666
  doesn't expose it, and is removed at the end. The RADIUS user and secret
  (`alice`, `lab7secret`) are fixed test values in the script, for a
  throwaway User Manager on the lab peer.
- One thing stays: the MQTT message the peer received, in
  `/iot/mqtt/subscriptions/recv`. RouterOS can only `clear` that whole
  list (finding 8), which could take rows that aren't the probe's, so the
  probe leaves it.
- The container's output comes back base64-encoded, because some
  `/container/shell` replies arrived with line breaks missing (finding 9).

With `QC` set to the quickchr command, the NAT test also captures
`peer7`'s link NIC. The evidence:

- [`results/7.25.3-x86-chr-tier-u.txt`](results/7.25.3-x86-chr-tier-u.txt):
  the transcript of a clean run
- [`results/7.25.3-x86-chr-tier-u-exploratory.txt`](results/7.25.3-x86-chr-tier-u-exploratory.txt):
  observations from the interactive steps and an earlier version of the
  script that the probe doesn't repeat, each labelled with where it came
  from

### Tier U results (7.25.3 x86, as `node`)

Every row ran as `node` (uid 1000, CapEff 0) in the unprivileged app
container unless it says otherwise, and comes from the transcript unless it
says *exploratory*. "Host" is `up016` on the app bridge; "peer" is `peer7`
beyond it. "Opened by" is the side that starts the exchange.

| RouterOS side | Protocol / port | Tool in the image (group) | Opened by | Result |
|---|---|---|---|---|
| `/snmp` | SNMP v2c, UDP 161 | `snmpwalk`, `snmpget` (core) | container, to peer | `system` walked, `sysName.0` read |
| `/snmp/send-trap`, `trap-target` | SNMP trap, UDP **162** | `socat` listener, `tshark` decode (core, `capture`) | peer, to container | as `node`, binding 162 fails (`Permission denied`). As `user=root` the trap arrived, and `node` decoded it (finding 3) |
| `/ip/dns` `allow-remote-requests` | DNS, UDP 53 | `dig` (core) | container, to peer | static name resolved |
| `/user-manager` | RADIUS auth, UDP 1812 | `radtest` (core, `freeradius-utils`) | container, to peer | Access-Accept for the right password, Access-Reject (`Username or Password wrong.`) for a wrong one |
| `/radius/incoming` | RADIUS Disconnect, UDP 3799 | `radclient` (core) | container, to peer | right secret: Disconnect-NAK, `Error-Cause = Unsupported-Extension`. Wrong secret: no reply. So the peer checks the secret and answers; a disconnect of a live session and CoA are untested |
| `/tool/bandwidth-server` | btest, TCP 2000 + UDP | `centrs btest client` (core) | container, to peer | TCP and UDP, receive and transmit |
| `/tool/bandwidth-test` | btest, TCP 2000 + UDP | `centrs btest server` on 2000 (core) | host and peer, to container | TCP with `connection-count=1` both ways. 2, 20 and the default (20) get `test unsupported` ([centrs#653](https://github.com/tikoci/centrs/issues/653)). UDP both ways from the host. From the peer, UDP `receive` (the container sends the data) got nothing (finding 2) |
| `/routing/bgp` | BGP, TCP 179 | BIRD (`routing`), listening on 1179 | host and peer, to container (`remote.port=1179`) | both sessions established and both routers learned the container's `10.88.88.0/24`. Only the peer advertised a prefix back (`10.77.77.0/24`), which BIRD imported but marked unreachable: with no kernel protocol it has no route to the next hop |
| `/routing/bgp` | BGP, TCP 179 | BIRD (`routing`) | container, to peer's 179 | *exploratory*: established with BIRD listening on 1179; the peer named the host's address (finding 2) and learned `10.88.88.0/24` |
| `/system/logging/action` `target=remote` | syslog, UDP (port set: 5514) | `socat` (core) | peer, to container | both messages arrived; `od` shows no line end after a message, so in one file they run together |
| `/ip/traffic-flow` | NetFlow v9, UDP (port set: 9995) | `nfcapd`, `nfdump` (`capture`) | peer, to container | flows recorded, including traffic to and from the peer itself |
| `/tool/sniffer` streaming | TZSP, UDP (port set: 37008) | `tshark -i udpdump` (`capture`) | peer, to container | decoded live as `tzsp:eth:ip:icmp` with no capability (finding 4) |
| `/iot/mqtt` (`iot` package) | MQTT, TCP 1883 | broker `uvx --from amqtt amqtt`; `mosquitto_pub`/`_sub` (core) | peer, to the container's broker | each direction carried a message tagged with the run: the container's subscriber got the peer's, and the peer's `recv` list got the container's. The image has no broker (finding 6) |
| `/tool/fetch` | HTTP (port set: 8080) | `python3 -m http.server` (core) | peer, to container | file fetched, contents match |
| WebFig | HTTP, TCP 80 | `curl` (core) | container, to peer | `200` |
| MNDP | UDP 5678 broadcast | `centrs discover` (core) | host's announcements | the host found on `internal/veth-app-t3code`; nothing else (finding 5) |
| MAC-Telnet | UDP 20561, L2 | `centrs execute <mac> --via mac-telnet` (core) | container, to host | works. Not tried toward the peer |
| API, REST | TCP 8728, 80 | `centrs execute --via native-api\|rest-api` (core) | container, to host and peer | works |
| SSH | TCP 22 | `centrs execute --via ssh` (core) | container, to host | `auth/failed`: centrs SSH uses keys only, and only a password was given. Key login untested |
| ICMP echo | — | `ping` (iputils, core) | container, to peer | refused as `node`: gid 1000 is outside `ping_group_range` `65534 65534` (phase 1). Tier R |

### Findings (tier U)

1. **What tier U needed.** Every row above that works did so as `node` in
   the unprivileged app container, without `privileged` or `devices=`.
   Two rows need more: SNMP traps need root (finding 3), and `ping` is tier
   R. SSH with a key is untested.
2. **The app's masquerade changes what a router beyond the host sees.**
   `/app` adds a dynamic rule, `chain=srcnat action=masquerade
   in-interface=internal`, so flows the container opens leave with the
   host's address (`172.31.77.1` here). In this lab:
   - So the peer was configured with the **host's** address where it
     checks the sender: User Manager's `/user-manager/router`, `/radius`
     for incoming requests, and the BGP `remote.address` when BIRD dialled
     out (exploratory). All three worked that way. A control with the
     container's address there wasn't run.
   - A side effect of that `/radius` entry (`service=login`): the peer's
     NetFlow shows it sending its own RADIUS accounting to
     `172.31.77.1:1813` (for the lab user's API logins). `/radius`
     entries serve the router as a client too, not only incoming
     requests.
   - Exchanges the peer opened toward the container (`172.18.0.2`, with a
     route on the peer) kept the container's address, replies included.
     No `dst-nat` was needed for syslog, NetFlow, TZSP, MQTT, fetch, BGP
     to 1179 or btest's control connection.
   - One case broke: btest UDP `receive` with the peer as client. The
     container's UDP data is a new flow, so it left as
     `172.31.77.1:<port>`. The peer sent ICMP *port unreachable* replies
     quoting those datagrams (295 ICMP packets against 84,113 UDP ones in
     the capture) and counted nothing. A static `srcnat
     action=accept` for container → peer, placed above the dynamic rule,
     bypassed the masquerade, and the same test then received data
     (`rx-total-average` 0 → 288906000 bit/s). Other protocols where the
     container opens a separate flow back to a peer would likely hit the
     same, but only this one was tested. Whether the accept rule stays above
     the dynamic one after the app is re-enabled is untested.
   - Traffic between the container and the host itself is not
     source-NATed (the rule applies to forwarded traffic). btest UDP both
     ways, BGP and MNDP worked with the host.
3. **Ports below 1024.** `node` can't bind below 1024
   (`ip_unprivileged_port_start` is 1024, phase 1). That mattered only where
   RouterOS can't be pointed at another port. BGP can: RouterOS dials any
   `remote.port`, and a client dialling the router's 179 binds no low port.
   Syslog, NetFlow, TZSP, MQTT and fetch take a port too. SNMP traps don't:
   `/snmp` has `trap-target` but no trap port, so the receiver needs 162,
   which takes root here (or a `dst-nat` on the host, untested). As root,
   `socat` on 162 received the trap, and `tshark` decoded community
   `public`, the OID and `lab7-trap`.
4. **Live TZSP works without capture privileges.** Wireshark's `udpdump`
   extcap listens on a UDP port and hands the payload to the TZSP
   dissector, so `tshark -i udpdump -o extcap.udpdump.port:37008 -o
   extcap.udpdump.payload:tzsp` decoded RouterOS's sniffer stream live as
   `node`. Start it through the `tshark` wrapper: run directly, `udpdump`
   fails with `libwsutil.so.16: cannot open shared object file` (it lives
   in the `capture` payload). The wrapper's `LD_LIBRARY_PATH` reaches it as
   a child process.
5. **MikroTik's L2 protocols, in this topology.** The container is on the
   host's `internal` bridge. MNDP discovery saw the host there and nothing
   else, and MAC-Telnet to the host worked; it wasn't tried toward the peer,
   which is past an L3 hop. Reaching a router on the host's LAN at L2 would
   take the container's interface bridged there, which `/app` doesn't set
   up.
6. **No MQTT broker or RADIUS server in the image.** `uvx --from amqtt
   amqtt` ran a broker as `node` (the first run fetched 24 packages; later
   runs used the uv cache under `/data`). A RADIUS server for RouterOS as
   client wasn't tried: the image has only the FreeRADIUS clients.
7. **Files uploaded into the container are world-writable.** A file put in
   the container's root through RouterOS `/file` (`centrs transfer … upload
   …/t3code_root/tmp/x`) lands as `root:root` with mode `0666`. Anyone in
   the container can read or change it, and `node` can't remove it from the
   sticky `/tmp` (`1777`, exploratory file). Two ways around it, both in
   the probe: upload into a directory the user created with mode 0700
   (the upload works there, and only that user and root can reach the
   file), or, for a script root will run, copy it as root into a
   directory root makes then and check the copy's hash (a `chmod` on the
   upload itself would leave a writer that already has it open able to
   change it).
8. **Smaller things met on the way** (7.25.3), all from the exploratory
   file (earlier runs of the probe and interactive steps):
   - `/system/logging/action` names take letters and digits only.
   - A connected `/iot/mqtt` broker can't be removed until it's
     disconnected (`Broker is connected`).
   - `/iot/mqtt/subscriptions/recv` rows stay after their broker is
     removed, and the menu has no `remove` (`clear`, `find`, `get`,
     `print`), so a row can't be removed on its own.
   - `/iot/mqtt/disconnect` of a broker that never connected logs `Client
     not found`, and removing that broker next timed out. Afterwards REST
     stopped answering, and the native API timed out on `/iot/mqtt`, until
     a restart. After the restart, removing the same broker worked at once.
     Seen once.
   - `/routing/bgp/connection` needs `instance=`, and `router-id` belongs
     to the instance.
   - `/ip/traffic-flow/target` takes no `comment`.
   - `tcpdump` as root in the image fails with `Couldn't find user
     'tcpdump'`, because there's no such user to drop privileges to; `-Z
     root` should avoid that (tier R).
9. **`/container/shell` replies lost line breaks.** Through `centrs
   execute` (native API), some multi-line outputs came back with lines run
   together, e.g. `…/usr/bin/mosquitto_subuvx …` (exploratory file).
   Whether RouterOS or centrs drops them is untested. The probe base64s its
   output instead.

### Tier R: raw sockets (7.25.3 x86)

Same lab and peers as tier U. **Run [`tier-r.sh`](tier-r.sh) only on
throwaway lab routers, with an app home you are willing to trust to root.**
Root in the container runs payload tools from `/data`, and copies them for
the file-capability test. `node` owns `/data`, so whatever `node` left
there runs as root (finding 3). While the run lasts, the DHCP and PPPoE
servers it adds answer on the host's whole app bridge.

The probe stops before it changes anything if either router already has an
OSPF instance, or if the app bridge already has a DHCP server, a DHCP
network for `172.18.0.0/24` or a PPPoE server. It also stops, right after
the helper upload, if the container already runs a BIRD or has a
`proto bird` route. A failed read stops it too. Only one run or teardown
goes on per host at a time, and a fresh run refuses while another peer's
journal for the same host is left. The journal records the container and
its drop path, and keeps that record while anything is left. Teardown
refuses to replay against a different container or path, and refuses a
journal that has entries but no such record. Teardown clears an empty
journal left by an interrupt before the target record was written. Journals and in-flight marks
from an older `tier-r.sh` (named `<host>-<peer>`, any peer) stop both
`run` and `teardown`; the version that wrote them finishes them.
The peer's OSPF prefix, `10.77.77.0/24`, sits on a loopback bridge that is
a passive interface in the area, so nothing else on the peer is
redistributed.

Clean-up follows tier U, with a stricter journal:

- Every RouterOS item is journalled *before* it is added, by a name,
  comment or service name that carries the run's tag. Teardown removes
  exactly the items with that value, then checks that none is left.
- Container directories are built under a `.new` name and get their
  `.owner` tag. Only then are they moved into place, with a move that
  refuses an existing destination. So a directory is published with its
  tag. Removal deletes the contents first and `.owner` last, so an
  interrupted removal stays recognisable. An empty directory whose name
  carries the tag, which is what such a removal leaves last, is removed
  too, and `ospf-stop` still checks routes for it.
- Teardown sweeps a `.new` left halfway in two cases: its `.owner` is a
  regular file with this run's tag and it holds nothing else but the
  helper, or it is empty and its name carries the tag. Any other `.new`,
  such as one that died after writing an untagged file, stays, and
  teardown names it.
- The helper's hash is checked before it runs.
- The host marks each container call as in flight until a successful
  reply lands. A call without one is recorded as lost, and a later
  success doesn't clear that. Teardown then first waits until 75 s after
  the latest lost call, longer than any step takes. A path stays pending,
  and keeps its journal entry, while a helper step for it still runs.
- `ospf-stop` succeeds only once BIRD's kernel routes are gone too, even
  when BIRD has already exited. Root flushes any that are left, selected by
  `proto bird` alone. They are this run's only because the run started with
  none and no other BIRD, and nothing else acts in the container.
- BIRD is stopped and checked by its exact argv in `/proc`, compared byte
  for byte with `-c <dir>/b.conf -s <dir>/ctl`. The match covers either
  the wrapper or the payload binary, both as recorded when BIRD was
  launched. The wrapper is resolved once and launched by that path,
  because the background installer can activate a newer payload at any
  time. BIRD's pid file isn't used: it is empty while BIRD starts. A stop
  counts only once no such process is left, and a directory whose BIRD
  still runs is never removed.

Known limits: the clean-up assumes the probe is the only thing acting in
the container while it runs, which is the trusted lab setup above. Another
process running as `node` or root could still defeat it. It could change a
directory's `.owner` or a payload file mid-run, start a process with
BIRD's exact argv, or add `proto bird` routes of its own, which root's
flush would then remove.

Two things teardown can't undo: the host's `/ip/neighbor` rows for the
container's announcements, which age out by themselves, and the DHCP
server's offer, which creates no lease.

[`tier-r-ctr.sh`](tier-r-ctr.sh) runs in the container, each step as `node`
and then, where root is the question, as `user=root`. Root gets a clean
environment and calls the payload tools by their full path. The evidence:

- [`results/7.25.3-x86-chr-tier-r.txt`](results/7.25.3-x86-chr-tier-r.txt):
  the transcript of a clean run
- [`results/7.25.3-x86-chr-tier-r-exploratory.txt`](results/7.25.3-x86-chr-tier-r-exploratory.txt):
  interactive steps the probe doesn't repeat (a container restart, `ldd`
  of the payload tools, the centrs CLI, RA)

Every row ran in the unprivileged app container, first as `node` (uid 1000,
CapEff 0) and then as root (full capability set). It comes from the
transcript unless it says *exploratory*. "Host" is `up016`, `172.18.0.1` on
the app bridge `internal`. "Peer" is `peer7`, `172.31.77.2` beyond it.

| RouterOS side | Protocol | Tool in the image (group) | As `node` | As root |
|---|---|---|---|---|
| host, peer | ICMP echo | `ping` (core) | refused: gid 1000 is outside `ping_group_range` | both answered |
| peer | ICMP and TCP SYN probes | `traceroute -I`, `-T -p 80` (core) | refused | two hops, the host then the peer |
| peer | ICMP probes | `mtr` (core) | **works**: `mtr-packet` has `cap_net_raw=ep` (finding 2) | works |
| host, peer | TCP SYN | `nmap -sS` (`routing`) | refused (`requires root privileges`) | 22, 80, 8728 open, 179 closed on both |
| host | ARP | `arping`, `arp-scan` on `172.18.0.0/29` (`routing`) | refused | the host's MAC; the sweep found only the host |
| host | IPv6 ND | `ndisc6` (`routing`) | refused | the host's MAC from its link-local address |
| host | IPv6 RA | `rdisc6` (`routing`) | refused (*exploratory*) | no answer (*exploratory*) |
| `/ip/neighbor` on the host | MNDP, LLDP, CDP from the host | live: `tcpdump -i` (`capture`) | refused | one of each in 32 s |
| | | offline: `tshark -r` on that file (`capture`) | — | decoded (identity `up016`, platform `MikroTik`) |
| `/ip/neighbor` on the host | MNDP to the host (UDP 5678 broadcast) | `python3`, stdlib (core) | **works** | — |
| `/ip/neighbor` on the host | LLDP to the host | `python3` raw `AF_PACKET`, stdlib (core) | refused | the host lists the container (`discovered-by: lldp,mndp`) |
| `/ip/dhcp-server` | DHCP discover | `nmap --script broadcast-dhcp-discover` (`routing`) | script skipped (`lack of privileges`) | `DHCPOFFER` from the host |
| `/interface/pppoe-server` | PPPoE discovery | `python3` PADI, stdlib (core) | refused | PADO from `up016` with the service name |
| `/interface/pppoe-server` | PPPoE discovery | `nmap --script broadcast-pppoe-discover` (`routing`) | script skipped | the script fails with an error (finding 5) |
| `/routing/ospf` | OSPFv2 (IP protocol 89) | BIRD (`routing`) | BIRD starts, but declares the interface a stub (`Socket error: socket: Operation not permitted`) | Full with the host (DR). Routes both ways, the peer's through the host. The kernel export installed them in the container (finding 6) |

### Findings (tier R)

1. **Root covered tier R; `node` got only `mtr`.** As `user=root` in the
   unprivileged app container, every raw socket this probe opened worked:
   no `privileged`, no `devices=`. Two rows still fell short, for reasons
   other than privilege. `rdisc6` got no answer, and nmap's PPPoE script
   failed on RouterOS's reply. As `node`, every raw row was refused except
   `mtr`. Privileged mode probably wouldn't help `node`. Phase 1 measured
   it on Alpine's `nobody`, not on the app image: no added capability,
   and ICMP echo sockets turned off.
2. **File capabilities on the root filesystem gave `node` raw sockets.**
   `node`'s bounding set is full and `NoNewPrivs` is 0. So a binary that
   root marks with `setcap` runs with that capability when `node` runs it.
   The image's `mtr-packet`, which got its capability from its Debian
   package, already shows this. Root copied `ping` (with `CAP_NET_RAW`) and
   `tcpdump`, `arp-scan`, `ndisc6` and `arping` (with `CAP_NET_RAW` and
   `CAP_NET_ADMIN`) to `/opt`. Then, as `node`:
   - `ping` got an answer.
   - `arp-scan` found the host, and `ndisc6` got its MAC.
   - `tcpdump` opened the interface without a permission error (it saw no
     ARP in its 5 s window).

   After a container restart, all three copies tried then (`ping`,
   `tcpdump`, `arping`) still showed their capabilities, and `ping`, the
   only one re-run, still worked (*exploratory*). Limits:
   - **Not on `/data`.** The home is mounted `nosuid`, which also turns off
     file capabilities. A `ping` copy there kept its attribute (`getcap`)
     and ran, but without the capability, so its socket was refused. The
     copy has to be on the root filesystem: the image's layers or the
     container's own upper layer. Whether `/app/update` keeps the upper
     layer is untested.
   - **Only tools whose libraries are all in the image.** When an
     unprivileged user gains a capability at exec, the exec runs in secure
     mode, and the loader then ignores `LD_LIBRARY_PATH`. That variable is
     how the payload wrappers find their libraries. `arping` failed on
     `libnet.so.1`. An `ldd` survey (*exploratory*) found every library in
     the image for `tcpdump`, `arp-scan`, `ndisc6`, `rdisc6` and `nping`,
     but not for `dumpcap`, `tshark`, `arping`, `bird` and `nmap`. Only
     the first three were run this way.
   - **The grant trusts the file it marks.** Payload binaries live under
     `/data`, which `node` owns, so root's copy carries whatever was there
     when root copied it. Afterwards `node` can't change the copy: it's
     root's, and writing to a file clears its capabilities anyway. The
     image's own binaries don't have this problem. Either way, the
     capability works only inside the container's network namespace.

   For the image, this suggests a candidate change: give `ping` a file
   capability in the Dockerfile, as `mtr-packet` has, so that `ping` works
   as `node` on RouterOS, where `ping_group_range` excludes it. The
   copied `ping` and the packaged `mtr-packet` support trying it. Two
   things still need checking: that the capability reaches the published
   image and a RouterOS install intact, and how such a `ping` behaves in a
   container whose bounding set lacks `CAP_NET_RAW`. The kernel can refuse
   to run a file whose capabilities it can't grant
   ([capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html),
   "safety checking for capability-dumb binaries"). Tools with payload
   libraries would need those libraries on the loader's default path, or
   an operator step run as root.
3. **Root running payload tools trusts `node` too.** The same applies with
   no capability involved: `user=root` running a tool from `/data` runs
   whatever `node`, or an agent working as `node`, left there. In this lab
   `node` is the probe itself. For a user, "run it as root" means trusting
   the agent with root in the container.
4. **Layer 2 is the host's app bridge.** ARP, ND, LLDP/CDP/MNDP, DHCP,
   PPPoE discovery and OSPF hellos stay on the link. In this topology the
   host was the only neighbour seen there: the `/29` ARP sweep found only
   it, and the 32 s capture saw only its announcements. Beyond L2, OSPF
   made the container a member of the routing domain. Through the host, it
   learned the peer's `10.77.77.0/24` and `172.31.77.0/24` (intra-area),
   and the peer learned the container's `10.88.88.0/24`. To probe DHCP,
   PPPoE or LLDP on another router, that router (or a bridge port to it)
   would have to be on `internal`, which `/app` doesn't set up (tier U,
   finding 5).
5. **Discovery, both ways.**
   - **The host to the container.** The host's discovery covers the app
     bridge (`discover-interface-list=static`, `discover-interval=30s`),
     and the 32 s capture caught one MNDP, one LLDP and one CDP frame from
     it.
   - **The container to the host.** The container's own announcements put
     it in the host's `/ip/neighbor`, on `veth-app-t3code,internal`. MNDP
     is a UDP broadcast, so `node` can send it (strictly a tier U row);
     LLDP needs a raw socket. The row showed the identity from the LLDP
     frame, which was sent last.
   - **Nothing in the image sends LLDP.** `lldpd` is a lab-guest tool: it
     needs a `_lldpd` user. A stdlib Python frame (chassis MAC, port, TTL,
     system name, description and management address TLVs) was enough for
     RouterOS to list the container.
   - **PPPoE gave two separate results.** A stdlib Python PADI got a PADO
     with two Service-Name tags, an empty one and `lab7-<tag>`, and the AC
     name `up016`. nmap 7.95's `broadcast-pppoe-discover`, run against the
     same server, failed with `pppoe.lua:489: bad argument #2 to 'unpack'
     (data string too short)`. That the empty tag causes the failure is a
     guess, not tested.
6. **BIRD as root can install routes in the container.** The OSPF routes
   went into the container's kernel table: three `proto bird` routes,
   metric 32. After the stop none was left (`kernel routes left: 0`). The
   transcript doesn't show whether BIRD removed them or the probe's
   fallback flush did. This is
   `CAP_NET_ADMIN` on the container's own namespace, as in phase 1.
7. **Corrections to earlier notes** (*exploratory*).
   - The image's centrs CLI (`0.2.0-next.33`) doesn't list RoMON anywhere
     in its help. `execute --via` offers `native-api`, `rest-api`, `ssh` and
     `mac-telnet`. So the protocol map's RoMON entry (centrs 0.1.10) is
     out of date.
   - `rdisc6 -1 -r1 -w1000 veth-app-t3code` as root sent one solicitation
     and got no Router Advertisement within 1 s, although the host's
     `/ipv6/nd` covers `all` interfaces. Why wasn't looked into.

### Tier A: interfaces and tunnels (7.25.3 x86)

Same lab and peers as tiers U and R, measured on 2026-12-19. **Run
[`tier-a.sh`](tier-a.sh) only on throwaway lab routers, with an app home you
are willing to trust to root**, as for tier R: root in the container runs
`openvpn`, `charon` and `nft` from the `vpn` and `routing` payloads under
`/data`. While the run lasts:

- the container runs an OpenVPN server on TCP 1194 that accepts any user
  and password, for at most 50 s
- the host has a `srcnat action=accept` rule above the app's masquerade, for
  traffic from the container to the peer
- the host loses its conntrack entries for that VXLAN flow (UDP 4789).
  The removal isn't immediate: the probe counts them until none is left
  (1 s in the transcript) before the second attempt, and calls the
  comparison inconclusive if they don't go

The probe stops before it changes anything if the peer already has an
OpenVPN server on 1194, an IPsec peer for the host's link address or an
address in `10.77.77.0/24`, if either router already uses VXLAN 42 or 43, or
if the container already has one of the run's link names, an `ipsec0`, a
`charon` or `openvpn` running, or the `nft` table, `xfrm` policy or ESP
state or root qdisc the run would make. It also stops if it can't read one
of those lists: a failed read is never taken as "none there".

Clean-up follows tier R's journal. Every RouterOS item is journalled before
it is added, by a name or comment that carries the run's tag, and so is
every directory in the container (published with the tag in `.owner`).
New in tier A:

- **Kernel objects.** The helper's own objects are removed by one `net-rm`
  journal entry, written once `clean` has found none of them:
  - links named `l7<sid>…`, from the tag's last six digits (link names have
    15 characters), with the alias `lab7-<tag>` set right after the add. A
    link with that name and no alias is the run's too (an add interrupted
    before its alias), since `clean` found none at the start.
  - an `nft` table made with `create` (which refuses an existing one) and
    the comment `lab7-<tag>`, removed only with that comment
  - an `xfrm` policy, an ESP state and a root qdisc, keyed by a mark, an
    SPI and a handle derived from the same digits; the qdisc is added,
    never replaced. 7.25.3 refuses the ESP state; on a kernel that takes
    it, `net-rm` covers an interrupt before the step's own delete.

  Devices a daemon makes (`tun0`, `ipsec0`) go with the daemon. `net-rm`
  checks afterwards that nothing of the run is left. If a list can't be
  read, before or after, it fails, and the journal keeps the entry.
- **Processes.** Every process a step starts in the background runs under
  `timeout -k 5`, at most 50 s, so it can't outlive a lost reply by more
  than the 75 s teardown already waits. At launch the helper records each
  argv the process can show (the `timeout` supervisor, the payload wrapper
  and the ELF it execs) in its directory, and for `charon`, whose argv is
  only its path, also the `STRONGSWAN_CONF` it must have in its
  environment. Only processes that match exactly are signalled: by the
  step itself, by `ovsrv-stop` for the OpenVPN server, which spans host
  steps, and by `rm-owned` before it removes the directory.
- **Secrets.** The OpenVPN password and the IPsec PSK are random. Each
  reaches the peer as an uploaded `.rsc` that is imported and deleted
  (tier U). It reaches the container as an upload into a 0700 directory of
  `node`'s (tier U finding 7). On the lab host the secrets live in a 0700
  directory under the journal's, which teardown removes. RouterOS as the
  OpenVPN client sends `lab7`/`lab7`, a fixed value the container's server
  ignores.

Teardown removes the accept rule first and, only once it has checked the
rule is gone, the conntrack entries for the flow again (one journal entry),
so nothing made under the bypass stays unmasqueraded. It can't
undo the conntrack entries the run removed, or the routers' log lines. A
container call whose reply was lost or unreadable is a missing measurement:
the run goes on, and after teardown it names the steps and exits 1.

[`tier-a-ctr.sh`](tier-a-ctr.sh) runs in the container, each step as `node`
and then, where root is the question, as `user=root`. The evidence:

- [`results/7.25.3-x86-chr-tier-a.txt`](results/7.25.3-x86-chr-tier-a.txt):
  the transcript of a clean run
- [`results/7.25.3-x86-chr-tier-a-exploratory.txt`](results/7.25.3-x86-chr-tier-a-exploratory.txt):
  interactive steps the probe doesn't repeat: WireGuard through a
  `wireguard-go` built on the lab host, ZeroTier, `/dev/ppp` in a
  privileged container, and how the VXLAN NAT problem was found

Every row ran in the unprivileged app container, as `node` (uid 1000,
CapEff 0) and as root (full capability set), except where a cell says
"—" or "not tried". It comes from the transcript unless it says
*exploratory*. "Host" is `up016`, `172.18.0.1` on the app bridge. "Peer" is
`peer7`, `172.31.77.2` beyond it, reached through the app's masquerade
unless the row says otherwise.

| RouterOS side | Tunnel | Tool in the image (group) | Opened by | As `node` | As root |
|---|---|---|---|---|---|
| `/interface/ovpn-server/server` on the peer | OpenVPN, UDP 1194 | `openvpn` (`vpn`) | container | TLS and auth pass, then `TUNSETIFF` refused | connected; ping over `tun0` |
| the same | OpenVPN, UDP 1194 | `openvpn` on a tun root made for `node` (`vpn`) | container | **works**: HTTP 200 through the tunnel (finding 3) | root makes the tun once |
| `/interface/ovpn-client` on the host | OpenVPN, TCP 1194 | `openvpn` as server (`vpn`) | host | — | connected; the host pinged the container's end |
| `/ip/ipsec` on the peer | IPsec IKEv2, PSK; NAT-T | `charon` with kernel-libipsec, `swanctl` (`vpn`) | container | `charon` aborts: netlink refused, no kernel-ipsec backend loads | established, `TUNNEL-in-UDP`; ping over `ipsec0` (finding 4) |
| `/interface/vxlan` on the host | VXLAN, UDP 4789 | `ip link` (core) | either | refused | ping over it |
| `/interface/vxlan` on the peer | VXLAN, UDP 4789 | `ip link` (core) | either | — | through the masquerade: no replies. With an accept rule and stale conntrack removed: ping over it (finding 5) |
| `/interface/wireguard` on the peer | WireGuard | kernel: `ip link add type wireguard`; user space: `wireguard-go` (**not in the image**) | container, **past** the masquerade (the accept rule of finding 5 was in place) | kernel: refused. `wireguard-go`: fails setting the MTU (*exploratory*) | kernel: `Unknown device type`. `wireguard-go`: handshake and ping (*exploratory*) |
| `/zerotier` | ZeroTier | `zerotier-one` (`vpn`) | — | not tried | the daemon came `ONLINE` and made its tap; no RouterOS network tried (*exploratory*) |
| `/interface/gre`, `ipip`, `6to4` | GRE, IPIP, 6to4 | `ip link` (core) | — | refused | `Unknown device type` (gre, gretap, ipip, sit, ip6tnl, vti) |
| `/interface/eoip` | EoIP | none: no Linux driver (protocol map) | — | not tried | not tried |
| `/interface/vlan` toward the container | 802.1Q | `ip link` (core) | — | refused | `Unknown device type` |
| `/interface/l2tp-ether` | L2TPv3 | `ip l2tp` (core) | — | `ip l2tp show` (a read): `Error talking to the kernel` | the same |
| `/interface/sstp-*`, `l2tp-*`, `pppoe-*`, `pptp-*` | PPP sessions | none: no `pppd` in the image | — | no `/dev/ppp`; `mknod` refused | the same (finding 6) |
| (the container's own netns) | nftables, tc | `nft` (`routing`), `tc` (core) | — | refused | `nft` table, chain and rule added; of the root qdiscs tried, only `pfifo` (finding 7) |

### Findings (tier A)

1. **Root covered every tunnel the kernel allows; `node` got one, through
   root.** As `user=root`, with no `privileged` and no `devices=`, OpenVPN
   (both directions), IPsec and VXLAN (to both routers) carried traffic.
   As `node`, every link, tun, xfrm, `nft` and `tc` change was refused.
   The exception was OpenVPN on a tun root made for `node` (finding 3).
2. **The kernel decides which tunnels exist, and leaves TUN.** Of the link
   types tried as root, `vxlan`, `bridge`, `xfrm`, `tun` and `tap` could be
   made (`veth` too, in phase 1). GRE and GRETAP, IPIP, 6to4 (`sit`),
   `ip6tnl`, VTI, kernel WireGuard, VLAN, macvlan, ipvlan, dummy, bond and
   geneve could not, the kernel doesn't answer the L2TP netlink family,
   and `/proc/modules` lists no module for any of them (*exploratory*
   block 1). The
   kernel has the ESP algorithms (`/proc/crypto`), but no `esp4` module is
   loaded, and an ESP state is refused with `Protocol not supported`: no
   kernel IPsec. What works runs its
   data plane in user space over `/dev/net/tun`, which every container has
   with mode 666 (phase 1): OpenVPN, strongSwan's kernel-libipsec,
   `wireguard-go` and ZeroTier. VXLAN is the one kernel tunnel that worked.
   EoIP wasn't tried; the protocol map notes there is no in-kernel Linux
   driver for it.
3. **Root once, `node` runs: a persistent tun.** Root made
   `ip tuntap add … mode tun user node` with an address and brought it up.
   `node`'s `openvpn` attached to it with `dev <name>` and
   `ifconfig-noexec`, which needs no capability. It connected, and curl
   through the tunnel got HTTP 200 (`node` has no raw socket for ping, tier
   R). This only works for tools that leave the device alone: `wireguard-go`
   sets the MTU at start and fails as `node` even on such a tun
   (*exploratory* block 5). The tun belongs to the container's network
   namespace, so it is expected to go with a container restart (not tried).
4. **IPsec works through kernel-libipsec, with two details.** The image's
   `charon` (in the `vpn` payload, without a wrapper) loads no plugin from
   its compiled-in directory. Preloading `libstrongswan`, `libcharon` and
   the plugins, as the `swanctl` wrapper does, works; `plugindir` in
   `strongswan.conf` didn't (*exploratory* block 4). With kernel-libipsec
   ahead of kernel-netlink, `charon` made `ipsec0`. IKEv2 with a PSK came
   up through the app's masquerade, and the peer logged the host's link
   address. `charon` saw the NAT (`local host is behind NAT`) and carried
   ESP in UDP (`TUNNEL-in-UDP`). The peer's IPsec peer named the host's
   link address, and its identity the container's own (`remote-id`).
   The probe turns `charon`'s routes off and adds one to `ipsec0`, so the
   route goes away with the device. As `node`, netlink is refused
   (`unable to bind netlink event socket`, `unable to create IPv4 routing
   table rule`), no kernel-ipsec backend loads (`unmet dependency:
   CUSTOM:kernel-ipsec`), and `charon` aborts.
5. **The masquerade, again (tier U finding 2).** As a client, the container
   reached the peer through the masquerade for OpenVPN over UDP and for
   IPsec (NAT-T). The peer logged both as coming from the host. VXLAN
   didn't work that way:
   - Each side sends to the other's UDP 4789. The peer learns the
     container's MAC at the source address it sees, the host's, and sends
     its replies there. They are new flows to the host's own 4789, not
     replies, so the host keeps them.
   - The fix needs two steps. One is a `srcnat action=accept` for
     container → peer above the dynamic rule. The other is removing the
     container's existing UDP 4789 conntrack entries toward the peer.
     Linux sends each inner flow from a source port hashed from it, so
     the ARP broadcasts left from the same port in every run. Their
     masqueraded entries were refreshed before `udp-timeout` (30 s) could
     expire them (*exploratory* block 2).
   - With both in place, the peer's FDB put the new MAC at `172.18.0.2`
     and ping worked. The MAC learned under the masquerade stayed at the
     host's address.
   - Between the container and the host itself nothing is NATed: VXLAN,
     and OpenVPN with RouterOS as the client, worked directly.
6. **No kernel PPP in the app.** The host's kernel has `ppp_generic`,
   `pppoe` and `pppox`, and registers char device 108. But the
   unprivileged app has no `/dev/ppp`, and root's `mknod` is refused, so
   clients built on kernel PPP (`pppd` and what starts it: `sstpc`,
   `xl2tpd`, `pppoe`, `pptp`) can't run there. A client that does PPP in
   user space over a tun would not need `/dev/ppp`; none is in the image
   and none was tried. A privileged plain container had `/dev/ppp`, and root could open
   it (*exploratory* block 7). Phase 1 saw none on an earlier boot, and
   what makes it appear wasn't established. Making the app privileged
   means new YAML (a volume wipe), so the catalog's answer stands: PPP
   peers belong to the `labs` Linux guest.
7. **`nft` yes, `tc` shaping no.** Root added and removed an `nft` table,
   chain and rule in the container's own namespace (`CAP_NET_ADMIN`). Of
   the root qdiscs tried on the container's interface, only `pfifo` was
   accepted; `htb`, `prio`, `sfq`, `fq_codel`, `tbf`, `netem` and `cake`
   got `Specified qdisc not found`. (Devices made by a daemon showed
   `pfifo_fast`, so that one exists too.) So delay, loss and rate
   emulation with those qdiscs isn't available inside the container.
   Ingress and `clsact` qdiscs, filters and policing weren't measured.
   RouterOS's own queues are the other place to do it.
8. **Smaller things met on the way** (7.25.3):
   - RouterOS's OpenVPN server rejects a client without `cipher`
     (`unknown cipher alg or key size`), even with `data-ciphers` set
     (*exploratory* block 3).
   - 7.25 keeps OpenVPN servers in `/interface/ovpn-server/server`, one item
     per server, with their own port, protocol and certificate.
   - `centrs transfer` caps uploads over REST and the native API at 60 KB;
     larger files need SFTP. The quickchr login on these CHRs has none, so
     `wireguard-go` was fetched from the lab host through QEMU's user
     network instead (*exploratory* block 5).

### What this means for app-t3code (to decide)

These are candidates for issues, not decisions:

- **The `vpn` group's privilege text is Docker-shaped.** It lists "WireGuard
  interfaces (`ip link add type wireguard` + `wg set`; kernel module)". On
  RouterOS, kernel WireGuard isn't available. A userspace implementation
  (`wireguard-go`, boringtun) over TUN would be the way, as root. Neither is
  in the image, and whether Debian packages one wasn't checked.
- **`charon` has no wrapper.** A wrapper would make IPsec through
  kernel-libipsec a documented root operation instead of a recipe
  (finding 4). Its preload list can't be `swanctl`'s: that one holds only
  plugins that load against `libstrongswan` alone, and `charon` also needs
  `libcharon` and the daemon plugins (`kernel-libipsec`, `kernel-netlink`,
  `socket-default`, `vici`). The probe's `ipsec` step has the list that
  worked.
- **README's *Privileges by tool* table** can now carry RouterOS results
  for tunnels: root needed, TUN-based tools only, PPP and GRE out, and the
  masquerade notes for VXLAN.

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
  RADIUS server in the container for RouterOS as client; a disconnect of a
  live session and CoA; SNMPv3; centrs SSH with a key; MAC-Telnet toward a
  router past the host; the container dialling BGP in the scripted run;
  `exabgp` through `uvx`; a `dst-nat` on the host for traps; and whether a
  static NAT accept stays above the app's dynamic masquerade across a
  re-enable.
- **Phase 3, tier R is done** on x86 (above). Still open in tier R:
  whether `/app/update` keeps file capabilities set on the container's
  root filesystem; RA (`rdisc6`); VRRP (no `keepalived` in the image);
  RoMON (the image's centrs CLI doesn't list it); IPv6 OSPF; and an L2
  peer other than the host.
- **Phase 3, tier A is done** on x86 (above). Still open in tier A:
  WireGuard through the masquerade, and RouterOS dialling the container
  for IPsec or WireGuard; OpenVPN in TAP (ethernet) mode with RouterOS; a
  ZeroTier network with RouterOS; whether a tun root made for `node`
  survives a container restart; whether the VXLAN accept rule stays above
  the app's dynamic masquerade across a re-enable; IPv6 tunnels; and
  throughput (the peer has no license).
- **The map is in the README** (2026-12-19): a RouterOS column in
  *Privileges by tool* and a *Tools ↔ RouterOS map* by RouterOS feature,
  both drawn from the tiers above, and the groups' `privileges` text in
  `lib/tool-catalog.ts`.
- **Next:** the general findings into the routeros-skills
  `routeros-container` skill.
