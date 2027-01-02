# Security Policy

## Reporting a vulnerability

Report privately through
[GitHub Security Advisories](https://github.com/tikoci/app-t3code/security/advisories/new).
Do **not** open a public issue for an undisclosed vulnerability.

Include the image tag or `sha-<commit>`, the RouterOS version and
architecture, reproduction steps and the impact. The first response comes
within a few business days, and fixes land on `main` and ship in the next
promoted image (see [Tags](README.md#tags)).

A vulnerability in T3 Code itself belongs upstream at
[pingdotgg/t3code](https://github.com/pingdotgg/t3code). Report one in a
provider CLI (Claude Code, Codex, OpenCode and others) to its vendor. If it
affects this image in a particular way, tell us as well.

## Security model

app-t3code follows **T3 Code's security model** and adds no access-control
layer of its own. T3 decides who can connect and what a paired client can
do; this repo packages T3 for RouterOS `/app` and documents what that
packaging exposes. If T3 logs something, the container logs it too.

The trust boundaries, from the outside in:

- **RouterOS access implies container access.** A RouterOS user with write
  access to `/container` or `/app` can run commands in the container
  (`/container/shell`, as `node` by default and as root with `user=root`),
  mint a pairing token (`t3app pairing`), change its environment, or
  replace its image. Treat router admin accounts as admin
  accounts for T3 and everything in `/data`.
- **Treat a paired T3 client as a full T3 admin.** The startup pairing token
  grants T3's administrative scopes, including terminals, file writes and
  provider management. Anyone paired with a terminal can run any command
  the container user can.
- **Agents run as the container user.** T3, its agents and its terminals run
  as `node` (uid 1000) with no `sudo`. They can read everything in `/data`,
  including provider logins, `gh` tokens and API keys passed in the
  environment. The image removes the setuid and setgid bits from its files.
  `mtr-packet` keeps its `cap_net_raw` file capability, which works only where
  the container is allowed it. The container is not `privileged` by
  default. Which Linux capabilities and devices a RouterOS container gets is
  still being measured ([#7](https://github.com/tikoci/app-t3code/issues/7)).
- **RouterOS containers come with no security guarantee.** MikroTik's
  [container page](https://manual.mikrotik.com/docs/containers/#disclaimer)
  says so, and that an expert "will be able to jailbreak/elevate to root".
  Running agents as `node` limits accidental changes. Run only code you trust
  on the router. On RouterOS 7.25.3, each start makes the container's top
  folder (`/`) writable by every user in it. A root shell in the container
  trusts files that `node` can change
  ([#93](https://github.com/tikoci/app-t3code/issues/93)).
- **The network listener is T3's.** T3 serves HTTP on port 3773, and the
  `/app` YAML maps it through RouterOS. Use `use-https=yes` (RouterOS
  `/ip/cloud` or your own domain) for anything beyond a lab. `use-https=no`
  is for CHR labs, where there is no `/ip/cloud`.
- **Paired clients can reach the container's loopback ports.** Since T3
  0.1.11, the preview tunnel (`/api/preview/tunnel`, on by default) lets a
  paired client with the `terminal:operate` scope open TCP connections to
  loopback ports inside the container (`127.0.0.1`, falling back to `::1`
  when nothing answers there) through T3's own listener. That is
  how T3's in-app browser opens a dev server an agent started. It adds no
  listener and no access a paired terminal lacks, but a service bound to
  loopback in the container (a dev server, or a lab CHR's forwarded ports)
  is no longer private to the container. It reaches only the container's
  network namespace, not the router's, and refuses T3's own port. Turn it
  off in T3 under **Settings → Sharing & access → Preview tunnel**.

### The VM (`vm/`, not released)

The same image also runs in a small Debian VM, so far only as workflow
artifacts for testing. Its boundaries differ:

- **The VM's console is root, with no password.** Whoever can open it in UTM or
  Proxmox can mint sign-in links and read everything in `/data`. There is no
  SSH server and no other login.
- **T3 answers only the computer that runs the VM** until `lan on` is run in the
  console. In UTM's QEMU mode that includes its other QEMU VMs on the Shared
  network; in Apple mode macOS keeps VMs apart. After `lan on`, anyone on the
  bridged network can reach T3's sign-in page, over plain HTTP. The VM
  recognizes its NAT and user-mode adapters by the MAC prefix the bundle gave
  them and treats every other adapter as a LAN. After switching an adapter to
  another network mode in UTM, run `vm/utm.sh macs <vm>`.
- **UTM's Shared network is the lab network: everything that listens in the VM
  is open there**, to the same computers as T3 before `lan on`. That includes
  what agents start, such as dev servers, which often have no password. The LAN
  gets only ping, DHCP and discovery (mDNS, MNDP) until `lan on`, and then also T3.
- **Copies of one download share a machine ID and, until `vm/utm.sh macs`, their
  MAC addresses.** DHCP uses the MAC address, not the machine ID.
- **Agents have `NET_RAW` and `NET_ADMIN` on the VM's network.** They can capture
  traffic on the networks the VM is bridged to, and change the VM's routes and
  firewall, including the rule above. They are still `node`, without `sudo`.
- **The startup pairing token** goes to the VM's journal, which only root reads.

## Known exposures

### The startup pairing token in `/container/log`

On every start, T3 prints a one-time pairing token, a pairing URL and a QR
code to the container's output. RouterOS keeps that output in
`/container/log` (WinBox **Container → Log**) whether or not the container
has `logging=yes`. Until it is used or expires, about **5 minutes** after the
start, that token pairs a browser as a full T3 admin.

Measured on RouterOS 7.25: a user in the built-in **`read`** group can see
the token through `/container/log` (REST `GET /rest/container/log`), but
cannot use `/container/shell`. So for about 5 minutes after each start, a
read-only RouterOS account can gain control of T3, and through it a shell in
the container.

This image does not suppress or filter the banner. T3 has no option to turn
it off, and filtering T3's still-changing output would be fragile. Until that
changes, treat `read`-group access to a router running this app as access to
T3 for the first 5 minutes after every start. Every start prints a new
token: a router reboot, `/app/update`, or toggling the app. RouterOS user
group policies are per protocol, not per menu, and skins hide menus only in
WebFig and WinBox, not over the API or REST. So no group setting hides
`/container/log` from a `read` user. MikroTik's own
[User](https://manual.mikrotik.com/docs/authentication-authorization-accounting/user)
page already warns against giving the built-in `read` group to untrusted
users (it includes `reboot` and `sensitive`).

The supported way to pair is still `t3app pairing` (see
[Pairing with the web UI](README.md#pairing-with-the-web-ui)), which needs
`/container/shell`, so it needs write access.

### Centrs address book and RouterOS account

On fresh RouterOS installs, the app generates a CDB key and supplies it
through `/run/secrets/t3code_cdb_key`. The Centrs environment setting holds
the path. Processes in the app can read the mount. The router's backing
file, `<disk>/apps/t3code/secret-t3code_cdb_key`, is readable by anyone
with access to that file or a backup that includes it. Keep that key
backup apart from the encrypted CDB.

A router password imported on stdin is stored in the host's CDB record.
The address book startup creates is encrypted. Startup leaves an existing one
as it is, and an unencrypted one stores passwords as plain text, even with the
key configured, until `centrs devices encrypt` converts it. RouterOS account permissions control what
the agent can do; the README has a
[read-only account](README.md#reach-the-routeros-host-with-centrs) for it.
Startup's log of creating the address book, `host-cdb.log`, holds the
host's address and centrs error codes, never the key or a password. Other targets use their own records. A global Centrs
target password or a password stored in `__default__` can apply to other
routers, including targets outside the address book.

### Software installed at runtime

The image installs some software into `/data` after it starts, so its
version is not fixed by the image:

| What | Source | Check |
|---|---|---|
| Claude Code (`T3APP_PROVIDERS`) | Anthropic's release manifest, stable channel | size and SHA-256 from the manifest; the manifest's signature is not yet checked ([#13](https://github.com/tikoci/app-t3code/issues/13)) |
| Codex, OpenCode, GitHub Copilot, Pi (`T3APP_PROVIDERS`) | npm registry, latest | npm's registry integrity; not pinned, by design, so T3's **Update** can manage them |
| Muse (`T3APP_PROVIDERS`) | the vendor's `install.sh` over HTTPS | whatever the vendor's installer checks |
| Agent skills (`T3APP_SKILLS`) | the selected GitHub repositories, newest commit unless the token pins `#ref`; fetched by the `skills` library, which is pinned in the image | none beyond HTTPS: a skill is instructions and files an agent may follow or run, so select only repositories you trust, and pin `#<commit>` to review before taking changes |
| `dev` tool group | npm, from a committed lockfile | lockfile integrity hashes |
| `capture`, `labs`, `vpn`, `routing` tool groups | Debian packages pinned at image build; `vpn` also uses ZeroTier's repository for `zerotier-one` | size and SHA-256 from apt's signed indexes; ZeroTier's repository key is checksum-pinned and scoped with `signed-by`, and only `zerotier-one` is allowed from that origin |

The `vpn` group installs ZeroTier's daemon, CLI and identity tool without
starting a service or joining a network. Offline identity operations run
as `node`. A ZeroTier tunnel needs root, `CAP_NET_ADMIN` and
`/dev/net/tun`; the image grants none of these. If started explicitly, the
daemon opens its own network and local control sockets. Keep its home under
`/data` to persist its private identity and authorization token, and treat
those files as credentials. See [ZeroTier in the vpn group](README.md#zerotier-in-the-vpn-group).

Provider CLIs update through T3 or their own updaters after install, the
same as on any T3 host. Skills are fetched again at every start; one you
edit is never overwritten, and a skill folder the image did not install is
never written over. `T3APP_PROVIDERS=none`, `T3APP_SKILLS=none` and
`T3APP_TOOL_GROUPS=none` stop this image's own runtime installs. They do
not stop T3 itself from downloading things: its built-in browser on first
use, its managed providers (Codex's **Continue with ChatGPT**, Antigravity)
and any **Install** you click on its welcome screen.

### File modes in `/data`

RouterOS starts containers with umask 0000. Since the 2026-11-09 image the
entrypoint sets umask 022 before starting T3, so new files in `/data` are no
longer world-writable. Files created by older images keep their modes. The
home belongs to `node` (uid 1000), the user T3's terminals run as, so
`chmod -R go-w /data` from a T3 terminal fixes them. Afterwards,
`find /data -xdev -perm -0002 ! -type l` should print nothing; anything it
still lists belongs to another user, and only that user can change it.
Commands run directly
through RouterOS `/container/shell` bypass the entrypoint and still use
0000, except `t3app`, which sets 022 itself, so tool payloads and provider
CLIs it installs in the background aren't world-writable. Payload files
installed from `/container/shell` by earlier images may be; the
`chmod -R go-w /data` above fixes them too.

### Telemetry

The image sets `T3CODE_TELEMETRY_ENABLED=false`, which locks T3's telemetry to
Off. The README's settings table says how to opt in. Provider CLIs have their
own telemetry settings.

The `skills` library reports installs to `skills.sh` unless told not to.
The image's skill imports pass `telemetry: false` on every call and run with
`DO_NOT_TRACK=1`. An `npx skills` command you run yourself follows that
tool's own defaults (set `DO_NOT_TRACK=1` to turn it off).

A `GH_TOKEN` or `GITHUB_TOKEN` in the container's environment is used by
skill imports for GitHub's API and, since skills 1.12, as the credential
for their git clones from github.com: the library adds it as an HTTP
header scoped to that host, not to one repository. Give such a token only
the repositories the container should read, or leave it out of the
container's environment if skill imports shouldn't use it.

## Build and CI

- Images are built by GitHub Actions and published to
  `ghcr.io/tikoci/app-t3code`. CI pushes `:sha-<commit>` candidates from
  `main` and from manual `workflow_dispatch` runs on any branch, so a
  `sha-` tag alone does not mean the commit is on `main`. Only a push to
  `main` moves the release tags (`:<version>`, `:0.1`, `:0`, `:latest`) and adds the
  build's own `:<version>-app.<N>`, and only after the arm64
  container-replacement test passes.
- Build-time downloads are pinned: T3 Code by version, `gh` and the CI linters
  (hadolint, ShellCheck, actionlint) by version and SHA-256, and `uv` by image
  tag.
- Workflow actions are pinned to a commit SHA, with the release in a
  comment. Dependabot proposes updates monthly (GitHub Actions only).
- A ruleset on `main` blocks force-pushes and deletion, requires a pull
  request with every review thread resolved, and requires CI's
  `lint-test` and `build` jobs. `build` skips changes that can't reach the
  image (docs, `.agents/`, `.claude/`), and GitHub counts a skipped job as
  passing, so the image build gates only image changes. Repository admins
  can bypass it, for small doc fixes straight to `main`.
- Daily freshness checks (`.github/workflows/freshness.yml`) flag a new
  upstream T3 release, a change in Claude Code's download contract, and a
  newer release of any other pinned download (gh, uv, Bun, the CI linters).
  While they fail, a `freshness` issue stays open with the report.

## Code scanning

The [Security tab](https://github.com/tikoci/app-t3code/security) is the
live source of alerts and advisories. What runs today:

- **CodeQL**: GitHub default setup, `default` query suite, for
  `javascript-typescript` and `actions`.
- **Dependabot**: alerts and security-update PRs, enabled. Security PRs on
  `lib/groups/dev/package-lock.json` change the `dev` payload id, so
  every home re-downloads it on its next start, which is the intended
  security refresh. Version updates run for GitHub Actions only.
- **Secret scanning** with **push protection**: enabled.
- **Private vulnerability reporting**: enabled.

## Supported versions

| Version | Supported |
|---|---|
| The current `:0.1` (newest promoted build) | ✅ |
| Older builds and `sha-<commit>` candidates | ❌ |

Update with `/app/update` (see [Install](README.md#install)). The image
version is the upstream T3 Code version; see [CHANGELOG.md](CHANGELOG.md)
for what each build changed.
