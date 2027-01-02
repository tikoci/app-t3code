# Changelog

User-visible changes to the `ghcr.io/tikoci/app-t3code` image and its
RouterOS `/app` YAML. The image version is the upstream T3 Code version.
Each promoted build is `<T3 version>-app.<N>` (`N` is the `ci` run
number), which is also its image tag, and each entry names the promoted
`sha-<commit>`. Entries from before these tags are headed by date. See
`AGENTS.md` "Versions and CHANGELOG".

Every merge to `main` that changes the image ships on its own, but its run
number is known only after the merge. So the newest changes sit under
**Not yet numbered**: they may already be in `:0.1`, and a later commit
gives them their `-app.<N>` heading.

## Not yet numbered

- The pairing page's help panel can carry instructions for another host. The
  image still shows the RouterOS ones; the VM in `vm/` (a spike, not released)
  shows its own.

## 0.1.18-app.375 — 2027-01-02

`sha-8b58df8`.

- Hardening: no program in the image has a setuid or setgid bit any more
  (Debian's `su`, `mount`, `passwd` and others had one). T3, the agents
  and the tool groups don't need them. OpenSSH host-based login, which is off
  by default, no longer works as `node`. `user=root` in `/container/shell`
  works as before.

## 0.1.18-app.362 — 2027-01-02

`sha-775d018`.

- **T3 Code 0.1.18** (#91), from 0.1.17. Telemetry stays off: T3 now has the
  levels Off, Minimal and Full, and the image's setting locks it to Off. A
  normal stop now exits 0, not 130. Back up `/data` before updating if you may
  want to go back: 0.1.17 refuses to start on a home that 0.1.18 has opened.
- New provider token `copilot`: GitHub Copilot, which T3 0.1.18 runs natively
  (#91). It is opt-in (`T3APP_PROVIDERS="claude codex copilot"`), takes about
  630 MiB in `/data` once it has run, and T3 leaves it off until you enable it
  in **Settings → Providers**. The default stays `claude codex`.
- The `dev` tool group moves to TypeScript 7.1.2, CSpell 10.7.0,
  markdownlint-cli2 0.25.0 and Biome 2.6.12. Homes that use the group download
  the new payload (about 149 MiB unpacked) in the background at the next start;
  `t3app tools prune` removes the old one.
- `skills` library 1.13.1, from 1.12.1 (#91).

## 0.1.17-app.360 — 2027-01-02

`sha-e1b9f0d`.

- CI: only a push to `main` moves `:0.1`, `:0` and `:latest` (#103). A manual
  run for an older T3 version could move them back, and T3 0.1.17 refuses to
  start on a home that 0.1.18 has opened. Nothing in the image changes, but the
  merge rebuilds and promotes it.

## 0.1.17-app.341 — 2027-01-01

`sha-f79135b`.

- Agents now know where they run (#71). By default, Claude Code, Codex and
  OpenCode sessions load a short note from the image: it is a container,
  usually on a router, `/data` is what lasts, `t3app status` shows the tool
  groups, provider CLIs and skills, how to install a missing tool without root,
  and to ask you before changing the host (not test routers it starts itself
  with quickchr). It comes from `/etc`, so nothing in your home is written or
  replaced, and your own `CLAUDE.md` and `AGENTS.md` still load. In Codex,
  your own `developer_instructions` replace the note. README: "What agents are
  told about the container".
- `fd`, `file`, `patch`, `rsync`, `tmux` and `xz` are in the image (#71):
  basics agents reach for that Debian slim lacks. About 19 MB unpacked. The
  tool groups' Debian payloads are the same as in app.329 on both
  architectures, so this update downloads none of them again.
- `@tikoci/centrs` 0.2.0-next.34 (it follows npm `next`): `retrieve` and
  `api` try the native API first and fall back to REST, and `centrs devices`
  writes through a symlinked address book and uses the `CENTRS_CDB_FILE` saved
  in `centrs.env`.
- README "Storage": ext4, Btrfs or XFS for the app disk, and why projects and
  package caches belong on one volume.

## 0.1.17-app.329 — 2026-12-22

`sha-4a62487`.

- The RouterOS host's centrs address book is now created in the background
  (#47). It used to run before T3 started, with 8 s per `centrs` call, so a
  slow or busy disk could leave a new install without an address book until
  the next restart, and the only message was in the container log. Now each
  call gets two minutes, T3 doesn't wait for it, the run logs to
  `/data/.local/state/t3code/host-cdb.log`, and `t3app status` (also
  `--json`, as `router`) shows the host address and whether the address
  book exists. The log also names an existing address book that has no
  record for the host.
- README: the read-only RouterOS account to give the agent, and where to
  put its password while importing it (#47).

## 0.1.17-app.312 — 2026-12-21

`sha-1ddf227`.

- Bun 1.5.0 in the image, in place of 1.4.5 (#80). It runs `t3app` and is
  the `bun`/`bunx` on PATH; CI, the freshness job and `mise.toml` move with it.
- The `skills` library behind `T3APP_SKILLS` is now 1.12.1 (was 1.11.0;
  #80). Its new risk-tier audit (prompt, or block on a `CRITICAL` finding)
  runs only in the `skills` CLI's `add`, `update` and `use`; `t3app skills`
  uses the library's API, which doesn't run it. Folders, links and
  `skills.json` ownership are unchanged. Two changes do show:
  - The library now refuses a skill whose name differs only in case from a
    key in the global lock (`~/.agents/.skill-lock.json`, for example a
    stale `Foo` when installing `foo`), with `SKILLS_INSTALL_NAME_COLLISION`.
    It refuses the whole call, so `t3app skills` then installs that
    source's skills one at a time: only the clashing skill fails, and
    `t3app status` shows it with that code. An installed copy of that
    skill keeps its files and its recorded source and commit.
  - Clones of private GitHub or GitLab sources over HTTPS now authenticate
    with `GH_TOKEN`/`GITHUB_TOKEN` (or `GITLAB_TOKEN`) when one is set,
    through a header scoped to that host (README and `SECURITY.md`).

## 0.1.17-app.304 — 2026-12-21

`sha-6f4abb3`.

- T3 Code 0.1.17 (#80). The image now ships upstream
  [v0.1.17](https://github.com/pingdotgg/t3code/releases/tag/v0.1.17);
  `:0.1`, `:0` and `:latest` move to it, and builds are now named
  `0.1.17-app.<N>`. T3's server paths (`apps/server/src/config.ts`) and
  its list of provider drivers are unchanged, so the `/data/.t3` layout and
  the `T3APP_PROVIDERS` tokens stay as they were. On the first start of
  an upgraded home, T3 logs a one-time warning, `default keybinding rule
  already defined in user config`, and rewrites
  `/data/.t3/userdata/keybindings.json`; it doesn't appear again.
- gh 2.108.0 and uv 0.14.0 in the image. uv 0.14 is a minor release with
  breaking changes upstream (a content-addressed cache by default, several
  deprecated flags removed); see its
  [release notes](https://github.com/astral-sh/uv/releases/tag/0.14.0).
  Bun stays at 1.4.5 for now.

## 0.1.16-app.299 — 2026-12-20

`sha-6157bae`.

- RouterOS results in the privilege notes (#7). README's *Privileges by
  tool* table gains a RouterOS column from the 7.25.3 CHR lab, and a new
  *Tools ↔ RouterOS map* lists which tool works with which RouterOS
  feature and whether it takes `node` or root. The groups' `privileges`
  text in `t3app tools status` (and `core.privileges`) now says what
  differs on RouterOS: no kernel WireGuard, `charon` only with a manual
  preload, live TZSP through `tshark -i udpdump`, and root's full
  capability set.

## 0.1.16-app.253 — 2026-12-14

`sha-1bf27c0`.

- T3 Code 0.1.16 (#68). The image now ships upstream
  [v0.1.16](https://github.com/pingdotgg/t3code/releases/tag/v0.1.16)
  (0.1.12 through 0.1.15 are included); `:0.1`, `:0` and `:latest` move to
  it, and builds are now named `0.1.16-app.<N>`. `serve`, its environment
  names, the `/data/.t3` layout and the release archive are unchanged.
  - **The `grok` provider token is retired.** T3 0.1.14 replaced its Grok
    CLI provider with Grok Build, which runs through the Cursor SDK inside
    T3: that is the `cursor` token, which installs nothing (sign in from
    **Settings → Providers → Grok Build**). A `T3APP_PROVIDERS` that still
    names `grok` logs a warning saying so and installs nothing. An earlier
    Grok CLI install stays in `/data/.grok`, linked as `grok` and `agent`
    from `/data/.local/bin`; delete them to get about 192 MiB back.
  - New upstream data in the home: T3's Labs **Workflows** keep their
    definition files in `/data/.t3/workflows`, inside the volume.
- Agent tools: `@tikoci/quickchr` 0.10.0 and `@tikoci/centrs`
  0.2.0-next.33 (both still follow npm `next`). centrs now uses the same
  quickchr instead of its own older copy, so `centrs --quickchr` reaches
  machines started with `quickchr start --secure-login` (centrs#687). A
  centrs read no longer creates an empty address book, and the
  directories centrs creates are `0700` even under `/container/shell`'s
  umask (centrs#689, centrs#690).
- gh 2.107.0, uv 0.13.15 and the `skills` library 1.11.0 (`T3APP_SKILLS`
  installs into the same folders, and an existing skills lock upgrades in
  place).

## 0.1.11-app.245 — 2026-11-27

`sha-ecaa6a8`.

- Fresh RouterOS `/app` installs seed the host address in an encrypted
  Centrs address book using a mounted CDB key. Startup preserves existing
  address books. Router credentials can be imported into the host record
  after startup (#47).

## 0.1.11-app.221 — 2026-11-25

`sha-aa5a7a9`.

- Tool groups: a group whose wanted payload is already active and linked
  no longer keeps an old `failed` or `installing` record in its saved state
  (#64). `t3app status --json` could show `last: failed, permanent: true`
  from before #54 for a group that was `ready`; the record now settles to
  `ready` at the next start, offline and without reinstalling. A refresh
  that really failed, while the older payload keeps serving, keeps its
  `failed` record.

## 0.1.11-app.218 — 2026-11-25

`sha-5a05c2d`.

- Agent skills at runtime (#46). New `T3APP_SKILLS` (image default and
  YAML: `tikoci/routeros-skills`) imports agent skills from GitHub into the
  home at each start, in the background, with the
  [`skills`](https://github.com/vercel-labs/skills) library (1.9.0, pinned
  and shipped beside `t3app`). Each skill lands in `/data/.agents/skills`
  (Codex) with a link in `/data/.claude/skills` (Claude Code); tokens are
  `owner/repo`, `owner/repo@skill` and `owner/repo#ref`, space-separated,
  or `none`. On a name clash the earlier token wins, decided before
  anything is written; a skill folder the image did not install is never
  written over, one you edited is left alone, and deselecting deletes
  nothing. New `t3app skills status|install|update`, and a skills section
  in `t3app status` (`skills` in `--json`); the background run logs to
  `/data/.local/state/t3code/skills.log` and records what it installed in
  `skills.json` there. The library's telemetry is off. The existing
  `/data/.agents/skills` or `/data/.claude/skills` folders of the same name
  are kept and reported as `skipped (not ours)`. Use **Restart agent
  session** in T3 for a running agent to see new skills.

## 0.1.11-app.206 — 2026-11-25

`sha-8f32a45`.

- T3 Code 0.1.11 (#60). The image now ships upstream
  [v0.1.11](https://github.com/pingdotgg/t3code/releases/tag/v0.1.11)
  (which includes 0.1.9 and 0.1.10); `:0.1`, `:0` and `:latest` move to
  it, and builds are now named `0.1.11-app.<N>`. The provider list is
  unchanged (the same 11 drivers), and so are `T3APP_PROVIDERS`, the tool
  groups, the server paths under `/data/.t3` and the RouterOS pairing help.
  Upstream changes that show up here: directly paired devices renew their
  session instead of pairing again every 30 days, an Issues page (GitHub,
  GitLab, Forgejo, Linear, Azure DevOps), a dev server an agent starts in
  the container opens in T3's in-app browser, replies to a specific
  response, theme customization, and resuming a stopped thread without a
  new message. The startup pairing details in `/container/log` can now end
  with T3's plain-HTTP warning, since the server itself listens on HTTP.
  T3's new preview tunnel, on by default, lets paired clients reach the
  container's loopback ports through T3's listener; `SECURITY.md` says
  what that exposes and where to turn it off.
- gh 2.103.3 → 2.105.0, uv 0.13.7 → 0.13.10, Bun 1.4.4 → 1.4.5.

## 0.1.8-app.198 — 2026-11-23

`sha-8a5c797`.

- Add ZeroTier (`zerotier-one`, `zerotier-cli`, `zerotier-idtool`) to the
  `vpn` tool group on amd64 and arm64, from ZeroTier's signed Debian
  repository. It installs into `/data` with the other VPN tools; no daemon
  starts and no network is joined automatically. Offline identity tools
  work as `node`; tunnels need root, `CAP_NET_ADMIN` and `/dev/net/tun`.
  An older VPN payload keeps its working tools linked while the expanded
  group downloads, including when the router is offline during an upgrade.

## 0.1.8-app.188 — 2026-11-11

`sha-9313be5`.

- T3 Code 0.1.8 (#6). The image now ships upstream
  [v0.1.8](https://github.com/pingdotgg/t3code/releases/tag/v0.1.8);
  `:0.1`, `:0` and `:latest` move to it, and builds are now named
  `0.1.8-app.<N>`. The provider list is unchanged (the same 11 drivers),
  and so are `T3APP_PROVIDERS`, the tool groups and the RouterOS pairing
  help. Upstream changes that show up here: agents ask for secrets
  through a `request_secret` card instead of chat, Claude tool calls can
  render MCP Apps, `/clear` starts a fresh session in the same thread, and
  the T3 Connect tunnel restarts when Cloudflare drops it.

## 0.1.7-app.181 — 2026-11-11

`sha-fd69fe4`.

- Tool groups survive a slow start (#53). When the router is busy enough
  that `node -p` or `dpkg` misses its 10 s probe, the installer used to
  unlink a group's working tools (seen with `dev` on an arm64 CHR) and give
  up on it until the next start. Now it leaves the links alone, asks again
  next round, and a failure is never permanent. The probe answer is cached
  only once it succeeds.

## 0.1.7-app.173 — 2026-11-10

`sha-1cac114`.

- **Breaking (#45): `t3app` is the operator command, and the image's own
  settings are `T3APP_*`.**
  - `t3code-tools`, `t3code-providers` and `t3-pairing-link` are now
    `t3app tools`, `t3app providers` and `t3app pairing`. `t3app status`
    reports tool groups and provider CLIs together (`--json` for agents).
    `t3app help` is the reference.
  - `T3CODE_TOOL_GROUPS`, `T3CODE_PROVIDERS` and `T3CODE_TOOLS_HOME` are now
    `T3APP_TOOL_GROUPS`, `T3APP_PROVIDERS` and `T3APP_TOOLS_HOME`, in the
    image, the `/app` YAML and the store document. The old names are no
    longer read: an install that set them gets the defaults after
    `/app/update`, and the container log names each ignored key at every
    start. Set the new keys with `/app/set environment=` to keep a
    selection. Upstream T3's own `T3CODE_*` settings are unchanged.
  - `t3app tools install` and `t3app providers install` start in the
    background and answer at once with their log, because RouterOS drops a
    `/container/shell` reply after about 60 s. If one is already running
    they say so and start nothing. `--wait` runs them in place (the old
    behavior), and `tools install --wait` now exits 1 when another install
    or a prune holds the lock. The startup tool-group run no longer gives
    up when a manual install holds the lock as it starts: it waits and
    keeps its day of retries.
  - Usage errors exit 2 with usage on stderr across `t3app`, including a
    help flag with anything extra (`help extra`, `install now --help`); the
    internal `init` rejects arguments.
  - The shipped modules move to `/usr/local/lib/t3app`. Paths in `/data`
    (`~/.local/share/t3code-tools`, `~/.local/state/t3code`) don't change.

## 0.1.7-app.162 — 2026-11-10

`sha-96db559`.

- `t3code-tools prune` and `t3code-tools groups` now reject extra arguments
  (exit 2, usage on stderr), like `install`. Before, `prune` ignored them and
  pruned anyway. Argument errors are now caught before a root caller
  switches to the payload owner. `deb-lock` is no longer a `t3code-tools`
  command: the image build runs `lib/deb-lock.ts` directly.
- Repository (#45): `lib/tool-groups.ts` is split into the catalog
  (`tool-catalog.ts`), the status report (`tool-status.ts`), the CLI
  (`tool-groups.ts`) and the build-only `deb-lock.ts`. What both installers
  share (app home, state dir, budgets, process identity, stopping an
  orphaned step, `flock`) moves to `lib/runtime.ts`. `AGENTS.md` gains a
  Tests table. Otherwise nothing in the image behaves differently.

## 0.1.7-app.157 — 2026-11-10

`sha-862c538`.

- Repository: the shipped runtime modules move from `scripts/` to `lib/`
  (#45), with `lib/groups/` for the payload specs. They land in the same
  place in the image, `/usr/local/lib/t3code`, which the Dockerfile now
  copies as one folder. `scripts/` keeps only build, CI and repo upkeep.
  The frozen research probes move next to their evidence under
  `docs/research/`, where they are now type-checked and linted.
  `research-home-manifest.ts`, still used for CHR runs, becomes
  `scripts/home-manifest.ts`. `AGENTS.md` gains a layout map. Nothing
  in the image changes, but the merge rebuilds and promotes it.

## 0.1.7-app.151 — 2026-11-10

`sha-4a5b66e`.

- CI: the workflow actions move to their current majors (#43), among them
  `docker/build-push-action` v7 and Buildx setup v4, which all run on
  Node 24. Every job now runs on `ubuntu-24.04` rather than `ubuntu-latest`,
  which GitHub is moving to Ubuntu 26.04. The image contents do not change,
  but the merge rebuilds and promotes it. A manual freshness
  run on `main` now opens, updates or closes the `freshness` issue, like
  the daily one.

## 0.1.7-app.147 — 2026-11-10

`sha-32ff722`.

- Repository: `docs/` is split in two. `docs/notes/<date>-<topic>.md`
  holds dated, write-once logbook entries (CHR runs, reviews, closeouts).
  `docs/research/<YYYY-MM>-<topic>/` holds research topics that can grow
  over several days. Every existing file moved, and links were updated. Only
  code comments in the image change, but `scripts/` counts as
  image-relevant, so the merge rebuilds and promotes a new build.

## 0.1.7-app.142 — 2026-11-10

`sha-69660fb`. The newest build when 0.1.7 was closed out (2026-11-10); see the
[0.1.7 closeout](docs/notes/2026-11-10-t3-0.1.7-closeout.md).

- Repository: every workflow action is pinned to a commit SHA (with its
  release in a comment), and Dependabot opens one grouped PR a month to
  move them (GitHub Actions only). The daily freshness check now also
  watches the gh, uv and Bun pins and CI's linters, and while it is red
  keeps one `freshness` issue open with the latest report, closing it on
  the next green run. Nothing in the image changes; the merge rebuilds and
  promotes a new build because workflows count as image-relevant.

## 0.1.7-app.137 — 2026-11-09

`sha-589e0a6`. The first build with an `-app.<N>` tag.

- Promoted builds get their own tag, `:<T3 version>-app.<N>` (`N` is the
  `ci` run number), that never moves, so a router can stay on one build.
  Every pushed image also carries that name in its
  `org.opencontainers.image.version` label, and the commit in
  `org.opencontainers.image.revision`. A re-run that rebuilds appends the
  attempt (`-app.<N>.2`). `:0.1.7`, `:0.1`, `:0` and `:latest` move as
  before.
- Repository: the `main` ruleset now also requires a pull request with
  every review thread resolved (no approval count). CHANGELOG-only PRs that
  stamp a promoted build are pre-approved for write members (`AGENTS.md`).

## 2026-11-09 — T3 Code 0.1.7, `sha-b232556`

Promoted from `ci` run 125, before `-app.<N>` tags existed.

- Repository: `SECURITY.md` (private reporting, the trust boundaries, the
  startup pairing token that RouterOS `read` users can see in
  `/container/log`, and what installs at runtime). CI now also runs
  actionlint on the workflows and markdownlint on the docs (`make lint`
  runs every gate). Repo skills moved to `.agents/skills/`
  (`.claude/skills` is a symlink to it). Repository settings: secret
  scanning with push protection, Dependabot security PRs, and a `main`
  ruleset that requires CI's `lint-test` and `build`. Nothing the image is
  built from changes, but CI counts workflow and package changes as
  image-relevant, so merging this rebuilds and promotes a new `sha-<commit>`.

## 2026-11-09 — T3 Code 0.1.7

This entry collects every rebuild of T3 0.1.7 promoted from `sha-c244a7e`
(late 2026-11-08 UTC) through `sha-e9114d1`. `sha-e9114d1` is the build
verified on both test CHRs on 2026-11-09 with `/app/update`.

- **Provider CLIs are now chosen with `T3CODE_PROVIDERS`** (#13), one token
  per provider in T3's main Add provider list: `claude codex cursor grok
  opencode antigravity pi muse`. The default is `claude codex`. Selected
  CLIs install into `/data` in the background while they are missing from
  PATH: npm into `/data/.local` for Codex, OpenCode and Pi, the vendor's
  installer for Grok and Muse, and the existing Claude installer. T3's own
  Update now keeps working on them. Cursor and Antigravity come with T3 and
  install nothing. A CLI you installed yourself always wins, and deselecting
  deletes nothing. `t3code-providers status` shows each provider's state.
- **Codex and OpenCode are no longer baked into the image.** With the
  default, Codex installs into the home on first start after the update.
  OpenCode is opt-in now (about 409 MiB): add `opencode` to
  `T3CODE_PROVIDERS` to keep it. Logins and sessions in `/data` are kept.
- Background install logs moved to one directory in the home,
  `/data/.local/state/t3code/`: `providers.log` (it replaces
  `install-claude-code.log`) and `tool-groups.log` (it was
  `/tmp/t3code-tools-install.log`, lost on every restart).
- RouterOS now stops T3 gracefully. It used to SIGKILL the container on
  every stop, `/app/update` and `disabled=yes`, because PID 1 (`tini`) had
  no SIGTERM handler, and RouterOS checks for one. PID 1 is now a small
  bash init, `t3code-init`, that catches TERM and passes it on. T3 finishes
  its shutdown in about 5 s, well within RouterOS's 30 s `stop-time`. The
  container log then shows `exited with status 130`, which is T3's normal
  exit after a signal, not a failure (#25).
- The image no longer includes `tini`.
- The pairing screen now says how to get a token on RouterOS: a "Running on
  MikroTik RouterOS?" panel under the token field shows
  `:put [/container/shell app-t3code cmd="t3-pairing-link" as-value]` as
  selectable text for manual copying, with no Copy/Selected button. Tab
  reaches the command and selects all of it for Ctrl/Cmd+C. It's a
  small script the image adds to T3's web client; no T3 code is changed.
  The container log prints the same command at start (#18, #30).
- Claude Code installs on new homes again. The background installer read a
  download URL that returns 404 and a manifest format Anthropic no longer
  uses, so `claude` was missing until installed by hand. It now follows
  Anthropic's installer: the stable channel's native build, checked against
  the manifest's size and SHA-256, set up by Claude's own `install`, in one
  resumable download. It retries for about a day when the network is not up
  yet, and logs to `/data/.local/state/t3code/` instead of the container's
  `/tmp` (`providers.log` since `T3CODE_PROVIDERS`; the first builds used
  `install-claude-code.log`). A `claude` already on PATH, including
  one installed from T3's welcome screen, is never replaced (#13).
- Files that T3, its agents and its terminals create in `/data` are no
  longer world-writable. RouterOS starts containers with umask 0000, so T3's
  settings, projects and logs came out as 666/777. The entrypoint now sets
  umask 022 before starting T3. Commands run directly through RouterOS
  `/container/shell` bypass the entrypoint and still get 0000. Files
  created before this keep their modes; `chmod -R go-w /data` from a T3
  terminal fixes those.
- `zstd` is in the image core. The background Claude Code install now
  downloads Claude's compressed build (`claude.zst`, about 99 MiB instead of
  280 MiB, measured with 2.1.311) and checks the decompressed binary against
  Anthropic's manifest as before. It falls back to the uncompressed download
  when the `.zst` is not available. The daily freshness check also confirms
  that both platforms' `.zst` builds exist (#13).

## 2026-11-08 — T3 Code 0.1.7

- Workflow: pinned Roadmap issue, labels, the draft-PR review flow and this
  changelog. `.coderabbit.yaml` reviews ready PRs once and skips PRs labeled
  `skip-review`.
- T3 Code 0.1.7 (upstream, 2026-11-04). Its database migrations 077–079
  run on first start; back up `/data` before `/app/update` as usual (#6).
  On a test CHR, `/app/update` from 0.1.6 kept every project, thread,
  setting, login and tool payload (#3).
- Known issue: the background Claude Code install fails on new homes (its
  download URL returns 404), so `claude` is missing until installed by hand
  with Anthropic's installer (#13).

## 2026-11-08 — T3 Code 0.1.6

- `gh` is in core: a pinned GitHub release tarball, checksum-verified, so
  T3's GitHub source-control provider works and agents can open PRs (#16).
- Recorded an `/app/update` run on a 1 GiB CHR. It kept the environment ID
  and `/data`.

## 2026-11-07 — T3 Code 0.1.6

- Default tool groups are now `capture labs vpn routing dev`. Unset or empty
  means the same list, `none` means core only (#14).
- `browser` and `agents-extra` are no longer groups: browser libraries are
  in core. Muse is no longer bundled (saves about 396 MiB); install it into
  the home instead (#14).
- `uv`/`uvx` and `sqlite3` are in core (#14).
- `labs`: QEMU and its firmware moved out of the image into a Debian-package
  payload under `/data` (#12).
- CI pushes only `:sha-<commit>`. It promotes `:<ver>`, `:0.1`, `:0` and
  `:latest` after the arm64 replacement test passes (#14).

## 2026-11-06 — T3 Code 0.1.6

- `T3CODE_TOOL_GROUPS` selector and the `t3code-tools` CLI (`status`,
  `install`, `prune`, `help`), plus core network tools (#8).
- Persistent payload groups installed into the home in the background:
  `dev` (npm, #9), `capture` (#10), `vpn` and `routing` (#11).

## 2026-11-05 — T3 Code 0.1.6

- Bun, global `@tikoci/quickchr` and `@tikoci/centrs`, and QEMU
  prerequisites. `HOME` and `T3CODE_HOME` are pinned to the single `/data`
  volume. Added a container-replacement persistence test (#4).
- Documented that assigning `/app/set yaml=` wipes app-owned volumes. Use
  `/app/update` for upgrades (#3).
