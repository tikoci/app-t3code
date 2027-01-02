# app-t3code

RouterOS `/app` container for [T3 Code](https://github.com/pingdotgg/t3code) —
the agentic coding tool that runs as a server with a web UI. This repo builds
multi-arch (`linux/amd64` + `linux/arm64`) OCI images to
`ghcr.io/tikoci/app-t3code`, ships the `/app` YAML to install them, and
proves the whole path on real CHR VMs (x86_64 + ARM64) with Bun tests.

Target device: MikroTik **RDS2216** (ARM64, ROSE edition — container-ready
out of the box). Anything here that says CHR also applies to RDS, except the
CHR-only workarounds are marked.

## Install

Prerequisites on the router (one time):

1. RouterOS 7.24.6 or newer (the minimum supported version).
2. The `container` extra package installed.
3. Device-mode with `container=yes` (RDS ships `rose` mode with it on;
   other hardware needs one physical confirm).
4. A formatted disk for apps (see [Storage](#storage)).

Then install the app for production (HTTPS via `/ip/cloud` or your own domain):

```routeros
/app/add yaml=([/tool/fetch url="https://tikoci.dev/app-t3code/app/t3code.tikapp.yaml" check-certificate=yes output=user as-value]->"data") use-https=yes
/app/set [find where name="t3code"] disabled=no
```

> [!NOTE]
> When using CHR, such as with [tikoci/quickchr](https://github.com/tikoci/quickchr),
> change `use-https=yes` to `use-https=no`. Free-license CHR has no `/ip/cloud`
> for certificate provisioning. CI and the test commands below use this setting.

To stop the server, disable the app (`/app/set [find where name="t3code"]
disabled=yes`). While the app is enabled, RouterOS starts its container
again about 10 s after it exits or is stopped with `/container/stop`,
whatever the YAML's `restart:` says (measured on 7.25.3, #7).

Once the container is running, follow [Pairing with the web UI](#pairing-with-the-web-ui)
to get its browser URL and a one-time pairing token. Storage persists on the
app disk, so logins, the T3 database, and `~/projects` survive reboots.

### Preview or edit the YAML

[See in /app YAML Editor](https://tikoci.dev/restraml/tikapp.html?version=latest&yaml=%23+yaml-language-server%3A+%24schema%3Dhttps%3A%2F%2Ftikoci.dev%2Frestraml%2Frouteros-app-yaml-schema.latest.json%0A%23+tikoci%2Fapp-t3code+%E2%80%94+RouterOS+%2Fapp+definition+for+the+T3+Code+server.%0A%23%0A%23+Install+on+the+router+%28production%2C+HTTPS+via+%2Fip%2Fcloud+or+your+own+domain%29%3A%0A%23+++%2Fapp%2Fadd+yaml%3D%3Ccontents-of-this-file%3E+use-https%3Dyes%0A%23+On+CHR+%28including+tikoci%2Fquickchr+labs%29%2C+use+use-https%3Dno+instead.%0A%23%0A%23+Image+tags+track+upstream+T3+Code+stable+releases+only+%28no+nightlies%29%3A%0A%23+ghcr.io%2Ftikoci%2Fapp-t3code%3A%3CT3CODE_VER%3E+with+%3A0.1+%2F+%3A0+%2F+%3Alatest+as%0A%23+stability+aliases.+Pin+the+full+version+in+production%3B+%3A0.1+follows%0A%23+patch+releases.%0A%0Aname%3A+t3code%0Adescr%3A+T3+Code+server+%E2%80%94+agentic+coding+in+the+browser+%28GHCR+build+for+RouterOS%29%0Apage%3A+https%3A%2F%2Fgithub.com%2Ftikoci%2Fapp-t3code%0Acategory%3A+development%0Aurl-path%3A+%2F%0Aservices%3A%0A++t3code%3A%0A++++image%3A+ghcr.io%2Ftikoci%2Fapp-t3code%3A0.1%0A++++ports%3A%0A++++++-+%223773%3A3773%3Aweb%3Atcp%22%0A++++environment%3A%0A++++++HOME%3A+%2Fdata%0A++++++T3CODE_HOME%3A+%2Fdata%2F.t3%0A++++++T3CODE_HOST%3A+0.0.0.0%0A++++++T3CODE_PORT%3A+%223773%22%0A++++++T3CODE_TELEMETRY_ENABLED%3A+%22false%22%0A++++++%23+Optional+tool+groups%2C+installed+into+%2Fdata+in+the+background+after%0A++++++%23+start.+Remove+names+to+skip+them%3B+%22none%22+is+core+only.+On+an+installed%0A++++++%23+app+change+this+with+%2Fapp%2Fset+environment%3D+%28README%29%2C+never+yaml%3D.%0A++++++T3APP_TOOL_GROUPS%3A+%22capture+labs+vpn+routing+dev%22%0A++++++%23+Provider+CLIs+to+install+into+%2Fdata+in+the+background%3A+claude+codex%0A++++++%23+cursor+opencode+copilot+antigravity+pi+muse%2C+or+%22none%22.+Same+rules.%0A++++++T3APP_PROVIDERS%3A+%22claude+codex%22%0A++++++%23+Agent+skills+to+import+into+%2Fdata+at+each+start+%28GitHub+owner%2Frepo%2C%0A++++++%23+owner%2Frepo%40skill%2C+owner%2Frepo%23ref%2C+space-separated%29%2C+or+%22none%22.%0A++++++T3APP_SKILLS%3A+%22tikoci%2Frouteros-skills%22%0A++++++%23+The+host+address+and+key+path+are+ordinary+settings.+RouterOS%0A++++++%23+mounts+the+generated+key+separately+as+a+file.%0A++++++T3APP_ROUTEROS_HOST%3A+%22%5BnetworkRouterIP%5D%22%0A++++++CENTRS_CDB_PASSWORD_FILE%3A+%22%2Frun%2Fsecrets%2Ft3code_cdb_key%22%0A++++secrets%3A%0A++++++-+t3code_cdb_key%0A++++volumes%3A%0A++++++%23+Keep+this+name+and+destination+when+upgrading%3A+the+whole+home%2C%0A++++++%23+including+.t3%2Fuserdata%2C+projects%2C+worktrees%2C+and+provider+logins.%0A++++++-+t3code-data%3A%2Fdata%0A++++restart%3A+unless-stopped%0Asecrets%3A%0A++t3code_cdb_key%3A%0Avolumes%3A%0A++t3code-data%3A+%7B%7D%0A) to inspect, validate, or customize
the single-app definition in our sister project, [tikoci/restraml](https://github.com/tikoci/restraml).
The share link embeds the YAML as a snapshot; the downloads below track the
current published files. Both YAML files include schema comments for editor validation.

### YAML downloads and app store

GitHub Pages mirrors the repository paths for Markdown and the two app YAML
formats, serving the original files without rendering or rewriting them:

- [App YAML](https://tikoci.dev/app-t3code/app/t3code.tikapp.yaml)
- [App store YAML](https://tikoci.dev/app-t3code/app/t3code.tikappstore.yaml)
- [README.md](https://tikoci.dev/app-t3code/README.md)

The install command above fetches the app YAML into memory and passes its
contents to `/app/add yaml=` for a one-time installation.

> [!TIP]
> Alternatively, add our app store to the router's catalog. This appends to
> `app-store-urls`, preserving existing stores. Before you install the app,
> the catalog can pick up changes to our template so installation uses the
> latest YAML we publish.

```routeros
/app/settings/set app-store-urls=([get app-store-urls],"https://tikoci.dev/app-t3code/app/t3code.tikappstore.yaml")
```

The store requires a YAML **array**, so use `.tikappstore.yaml` for
`app-store-urls`, and `.tikapp.yaml` for a single app installation.
See MikroTik's [custom app store documentation](https://manual.mikrotik.com/docs/containers/apps/#custom-app-store).

## Storage

Use a separate disk for apps; the RouterOS root volume cannot be used.
Format the app disk as **ext4** or **btrfs**, then set its mount point in
`/app/settings`. `/app` refuses to enable anything until this is configured:

```routeros
/disk/print            # find the extra disk, e.g. *1
/disk/format *1 file-system=ext4
/app/settings/set disk=<mount-point>
```

The disk can be any supported storage type with enough space for the image
and persistent data. On CHR, attach a second virtual disk. The app then lives
under `<disk>/apps/t3code/`.
The image is about 0.8GB compressed and 3GB extracted (amd64 build,
2026-11-07). The default tool groups add about 0.7GB in `/data` after the
first start (see [Optional tool groups](#optional-tool-groups)), and up to
about twice that after an image update that refreshes them, because the
previous payloads are kept until `t3app tools prune`. Allow at
least an 8GB app disk, plus space for projects, browser downloads, and any
quickchr lab disks. Builds need extra space for intermediate layers and
loading the finished image.

**Which file system.** ext4 is right for most installs. RouterOS can also
format `btrfs` and `xfs`, with the Storage package (`rose-storage`)
installed, and MikroTik lists
[all three for app disks](https://manual.mikrotik.com/docs/containers/apps/).
What the other two add for agents is copies that can share space (reflinks):
such a copy of a checkout or a VM disk takes almost none until it changes.
The container sees whatever the disk has: on 7.25.3, `cp --reflink=always`
of a 200 MiB file inside one mount took no space on XFS and Btrfs, and ext4
refused it. T3 makes worktrees with plain `git`, so they don't shrink by
themselves. Changing the file system means formatting the disk, so choose
before the first install. `/app` itself was tested here only on ext4.

**Keep projects and caches on one volume.** That is the default: both are in
`/data`. uv, Bun and pnpm can share packages between their cache and each
project instead of copying them. On ext4 they do it with hard links, which
don't cross mounts. In a test on ext4, nearly every installed file was a link
inside one volume, and every file was a full copy when the project was on
another. So on ext4 a separate mount for `/data/projects` costs space in
every checkout, even on the same disk.

### What survives an image replacement

The existing named volume **`t3code-data:/data`** holds the entire home.
Both the image and app YAML explicitly set `HOME=/data` and
`T3CODE_HOME=/data/.t3`. Keep the app name, volume name, and mount destination
when upgrading. The executable in `/opt/t3code` comes from the new image;
your home comes from the existing disk volume.

| Container path | Contents |
|---|---|
| `/data/.t3/userdata` | T3 databases, settings, environment identity, pairing/auth state, secrets, attachments, browser profiles |
| `/data/.t3/projects`, `/data/.t3/scratch`, `/data/.t3/worktrees` | T3-managed projects, projectless threads, and worktrees (including uncommitted files) |
| `/data/.t3/workflows` | Workflow definition files (T3's Labs **Workflows**): your own code |
| `/data/projects` | Repositories you create or clone here |
| `/data/.config`, `/data/.local/share`, provider homes | Provider configuration, logins, and session history |
| `/data/.local`, `/data/.bun` | User-installed tools and Bun global packages |
| `/data/.agents/skills`, `/data/.claude/skills` | Agent skills: [`T3APP_SKILLS`](#skills-t3app_skills) imports and your own |

Projects outside `/data` need their own persistent mount. A project record
in the database does not preserve a checkout stored in the container's
writable layer. Provider settings that override a home or XDG path must also
point inside persistent storage.

Keep one home volume: splitting only `userdata` from the rest of `.t3` can
preserve project records while losing their worktrees or scratch files.
Do not clear `.t3` during upgrades. Its `runtime`, `tools`, and `caches`
directories contain downloadable runtimes and caches, but worktrees and
userdata contain user work. Use T3's
[storage cleanup settings](https://github.com/pingdotgg/t3code/blob/v0.1.18/docs/user/project-settings.md#storage-cleanup)
to manage disk use. The paths above are grounded in upstream's
[server path definitions](https://github.com/pingdotgg/t3code/blob/v0.1.18/apps/server/src/config.ts)
and [workspace folders](https://github.com/pingdotgg/t3code/blob/v0.1.18/docs/user/thread-sidebar.md).

Back up the complete `/data` volume with the app stopped before upgrading
(databases and their sidecars must be copied together). Keep external project
volumes in the same backup. Going back to an older T3 release needs that
backup: a new release can upgrade T3's database at its first start, and an older
one may then refuse to start (0.1.17 after 0.1.18 does). Update the installed app
in place:

```routeros
/app/update [find where name="t3code"]
```

If the registry image is unchanged, this may retain the existing root
filesystem. Existing installations receive the new image's home defaults
and tools through this command; they do **not** need the YAML reapplied.

> [!WARNING]
> On CHR **7.25.1**, assigning `/app/set ... yaml=...` recreated the app
> storage and deleted the existing named-volume contents. This reproduced
> with a comment-only YAML change on a running app. Treat any YAML change as
> a migration: stop the app and back up the complete `/data` volume, external
> project volumes, and every other app-owned volume somewhere outside
> `<disk>/apps/t3code/`. Record each volume's source and container destination.
> Apply the YAML, then keep the app stopped while restoring the home and other
> app-owned volumes into their newly selected mount sources. Verify external
> project volumes are mounted at their recorded destinations; restore their
> backups if their data was removed or their storage moved. Verify ownership
> and mount mappings for every volume before enabling the app.
> Splitting the home into more app-owned volumes does not avoid this reset.

RouterOS
[`/app cleanup`](https://manual.mikrotik.com/docs/containers/apps/#cleanup-command)
deletes app data as well as the image; it is a factory reset, not an upgrade.
Deleting/recreating the app or changing the app disk also requires a backup
and an explicit restore to the intended home volume.

If an upgrade appears to have lost projects, stop the app and check its
`/container` mount mapping and the old app disk before creating new projects.
Check whether the original `.t3/userdata/statev2.sqlite` and checkout folders
still exist. A new mount, changed home, or a checkout outside `/data` can
look like data loss even when the original files are still on disk.

## Using T3 Code

The container serves plain HTTP on **3773** (`T3CODE_HOST=0.0.0.0`,
`T3CODE_PORT=3773`). Put HTTPS in front for anything beyond localhost —
the hosted web/mobile T3 apps require it.

### Reach the RouterOS host with Centrs

On a fresh RouterOS `/app` install, startup creates an encrypted Centrs
address book at `/data/.config/tikoci/winbox.cdb`. It adds the host's
`[networkRouterIP]` address to the `host` group. The generated CDB key
is mounted at `/run/secrets/t3code_cdb_key`. Use `centrs devices list`
to find the address. Pass it as the positional target in
`centrs retrieve <address> /system/identity`. The appropriate RouterOS
management service must be reachable from the container.

Startup creates the address book in the background, so on a slow disk it
can appear a little after T3 does. `t3app status` shows the host address
and whether the address book exists; the log is
`/data/.local/state/t3code/host-cdb.log`.

The address is seeded without credentials by default. The RouterOS account
you give the agent decides what it can do, so make one for it. This one can
read and nothing else (REST needs the `api` policy too), and only from the
app's network. In a RouterOS admin terminal, with your own password and the
network of the address above:

```routeros
/user/group/add name=t3-agent policy=read,api,rest-api
/user/add name=t3-agent group=t3-agent address=172.18.0.0/24 password="<password>"
```

Then, in the container terminal, import the password into the host record
from a private file, and remove the file once that worked. You can use a file delivered by a
T3 secret request. For one you write yourself, `/dev/shm` is in memory;
`/tmp` is on the app disk. `centrs devices encrypt` does nothing to the
address book startup creates, which is already encrypted. An unencrypted one
you brought yourself would store the password as plain text, so this encrypts
it with the app's CDB key first. Replace the example address and file path.

```sh
centrs devices encrypt &&
  centrs devices set 172.18.0.1 --user t3-agent --password-stdin < /dev/shm/router-password &&
  rm /dev/shm/router-password
```

If a step fails, the file stays so you can try again. Remove it yourself if
you give up. Encrypting an open address book leaves its old copy beside it as
`winbox.cdb.bak.<date>`, still in plain text. Both commands also work when
`winbox.cdb` is a symlink or `centrs.env` sets `CENTRS_CDB_FILE`.

centrs uses these credentials for that address only. Another address, even
another one of the same router, needs its own record. Keep the account
password separate from the CDB key. For a disposable quickchr lab
with passwordless `admin`, set `T3APP_ROUTEROS_LAB_ADMIN=yes` before
first start, or use `centrs devices set 172.18.0.1 --user admin` after
startup, with the actual host address. Preserve
`T3APP_ROUTEROS_HOST=[networkRouterIP]` if replacing the full app
environment list. An existing address book stays in place, including one
that a `centrs devices add` creates before startup gets to it. If it has no
record for the host address, each start says so in `host-cdb.log`. Edit it
with Centrs when the host address or account changes.

An image-only `/app/update` keeps existing installations usable. To add
automatic seeding to an install with the older YAML, follow the
[offline backup and volume restore procedure](#what-survives-an-image-replacement)
before migrating the YAML. For CDBs created by this app, back up
`<disk>/apps/t3code/secret-t3code_cdb_key` separately from `/data`.
On RouterOS 7.25.2, applying the YAML removed all of `<disk>/apps/t3code`,
including the volume and the key file, and nothing came back until the app
was enabled. Keep the app disabled, recreate the volume's source directory,
and restore it with its ownership and mount mapping intact.

If the restore includes an existing CDB, set its original key before the
first enable, in a private RouterOS admin terminal. RouterOS then writes the
saved value to the key file instead of generating a new one. The same
command recovers a key that has already changed. It updates the mount and
restarts an enabled app while keeping its volumes; a disabled app stays
disabled. Include any other app secret entries if you customized the YAML.

```routeros
/app/set [find where name="t3code"] secrets="t3code_cdb_key:<saved-key>"
```

Plain Docker and Podman start without a host seed. T3 startup honors an
existing `CENTRS_CDB_PASSWORD` and clears the file setting in its own
environment. Direct sessions such as `/container/shell` and `docker exec`
get the container's configured environment. When those sessions already
have a value-based key, or when setting `CENTRS_CDB_PASSWORD` for one
command, also set `CENTRS_CDB_PASSWORD_FILE=` so Centrs has one key source.

### Pairing with the web UI

The browser needs a one-time token to connect to this container. The pairing
screen shows how to get one: the image adds a short "Running on MikroTik
RouterOS?" panel under T3's token field with this command, which prints a
fresh token:

```routeros
:put [/container/shell app-t3code cmd="t3app pairing" as-value]
```

The container log has the same command at every start. If you renamed the
app, use its container name (`/container/print`) in place of `app-t3code`.

To get the browser URL as well, run this in the **RouterOS terminal** to print both
the app's browser URL and a fresh token from `t3app pairing` inside the
`app-t3code` container:

```routeros
:put "** Using T3Code **\r\n\r\nIn your browser go to: $[/app/get t3code ui-url]\r\n\r\nThen, use the Token below in your browser to connect it with this container:\r\n$[/container/shell app-t3code cmd="t3app pairing" as-value]"
```

For example (illustrative token):

```text
** Using T3Code **

In your browser go to: http://10.0.2.15:3773/

Then, use the Token below in your browser to connect it with this container:
Issued client pairing token 00000000-0000-4000-8000-000000000000.
Token: EXAMPLEONLY
Expires at: 2026-11-03T14:07:30.038Z
```

Open the printed URL and enter the value on the `Token:` line in the browser's
pairing prompt. Tokens expire after about five minutes; run the command again
if you need a fresh one.

> [!NOTE]
> `ui-url` reflects the app's `use-https` setting. With `use-https=yes`, it
> reports the HTTPS URL (including the MikroTik hostname when using `/ip/cloud`).
> With `use-https=no`, it reports an HTTP URL like the CHR example above.

> [!NOTE]
> T3 Code also prints a pairing token, URL and QR code to `/container/log` at
> every start, including the first one after install. That token expires
> after about five minutes, and the URL uses the container's internal
> address, so use the app URL and the command above instead. A RouterOS
> user in the `read` group can see that token too; see
> [SECURITY.md](SECURITY.md#the-startup-pairing-token-in-containerlog).

If `PUBLIC_URL` is set in the container, `t3app pairing` can print a full
pairing URL instead of a raw token.

### The `t3app` command

`t3app` is the image's operator command: status, tool groups, provider CLIs,
skills and pairing, one command with an area and a verb. From RouterOS it runs
through `/container/shell`, as the app user (`node`):

```routeros
/container/shell app-t3code cmd="t3app status"
/container/shell app-t3code cmd="t3app tools install"
/container/shell app-t3code cmd="t3app providers install"
/container/shell app-t3code cmd="t3app skills update"
/container/shell app-t3code cmd="t3app tools prune"
:put [/container/shell app-t3code cmd="t3app pairing" as-value]
```

| Command | What it does |
|---|---|
| `t3app status [--json]` | Tool groups, provider CLIs and skills in one report: selections, states, last errors, log paths. Read-only |
| `t3app tools status\|install\|prune\|groups` | [Optional tool groups](#optional-tool-groups); `t3app tools help` has the details |
| `t3app providers status\|install` | [Provider CLIs](#providers-t3app_providers); `t3app providers help` |
| `t3app skills status\|install\|update` | [Agent skills](#skills-t3app_skills); `t3app skills help` |
| `t3app pairing [label]` | A fresh pairing token (a full link with `PUBLIC_URL` set) |
| `t3app help` | The command reference |

RouterOS drops a `/container/shell` command's output after about 60 s, so
`tools install`, `providers install` and `skills install|update` start in
the background and answer at once with the log to follow. `t3app status` shows the progress. In a T3
terminal, `--wait` runs them in place instead. A mistyped command or an
extra argument prints the usage and exits 2, and nothing runs:

```routeros
/container/shell app-t3code cmd="t3app tools install now"
```

Exit codes are 0 for ok, 1 when the operation failed, 2 for usage, and 3 for
the wrong user. The shell runs as `node` unless you add `user=root`. As root,
the tool commands switch to `node` (no file in `/data` becomes root-owned),
and `providers install` and `skills install|update` refuse with exit 3.

> [!IMPORTANT]
> **Renamed settings and commands (breaking).** `T3CODE_TOOL_GROUPS`,
> `T3CODE_PROVIDERS` and `T3CODE_TOOLS_HOME` are now `T3APP_TOOL_GROUPS`,
> `T3APP_PROVIDERS` and `T3APP_TOOLS_HOME`. The old names are ignored, with
> one line in `/container/log` at start that names them, so an install that
> set them gets the defaults after `/app/update` until you set the new keys
> (see [Changing groups on RouterOS](#changing-groups-on-routeros)).
> `t3code-tools`, `t3code-providers` and `t3-pairing-link` are now
> `t3app tools`, `t3app providers` and `t3app pairing`. Upstream T3's own
> `T3CODE_*` settings (`T3CODE_HOST`, `T3CODE_PORT`, …) are unchanged.

### Environment and providers

| Env | Default | Notes |
|---|---|---|
| `T3CODE_HOST` / `T3CODE_PORT` | `0.0.0.0` / `3773` | server bind |
| `T3CODE_TELEMETRY_ENABLED` | `false` (image default and YAML) | locks T3's telemetry to **Off**. `true` turns it on, even if you saved **Off** in T3: **Full** if that is what you saved, otherwise **Minimal**. `T3CODE_TELEMETRY_TIER=full` beside `true` gives **Full**. Any of these locks the choice in T3's settings; to choose it there, leave this empty and `T3CODE_TELEMETRY_TIER` unset |
| `T3APP_TOOL_GROUPS` | `capture labs vpn routing dev` (image default and YAML) | optional tool groups; remove names to skip them, `none` for core only; see [below](#optional-tool-groups) |
| `T3APP_PROVIDERS` | `claude codex` (image default and YAML) | provider CLIs to install into the home; see [Providers](#providers-t3app_providers) |
| `T3APP_SKILLS` | `tikoci/routeros-skills` (image default and YAML) | agent skills to import into the home at each start; see [Skills](#skills-t3app_skills) |
| `UV_PYTHON_DOWNLOADS` | `manual` (image default) | uv uses the image's Python 3 and downloads another only on `uv python install` |
| `PUBLIC_URL` | unset | base URL baked into pairing links |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, … | inherited | agents see container env |
| `T3CODE_*` | passthrough | e.g. `T3CODE_SERVER_BROWSER_SANDBOX=0` |

#### Providers (`T3APP_PROVIDERS`)

No provider CLI is baked into the image. `T3APP_PROVIDERS` picks which ones
install into the home, in the background after T3 starts, one explicit
token per provider T3 features in its **Add provider** list:

| Token | Provider | How it arrives | Size in `/data` (amd64) |
|---|---|---|---|
| `claude` | Claude Code (`claude`) | `install-claude-code`: the stable channel's native build, fetched as its `.zst` (about 99 MiB instead of 280 MiB) and size- and SHA-256-checked against Anthropic's manifest after decompressing, set up with Claude's own `install` (`/data/.local/share/claude/versions/<ver>`, linked from `/data/.local/bin/claude`). Its license forbids baking it into the image | about 280 MiB |
| `codex` | Codex (`codex`) | `npm install -g @openai/codex` into `/data/.local` | about 437 MiB |
| `opencode` | OpenCode (`opencode`) | `npm install -g opencode-ai` into `/data/.local` (npm installs both the regular and the `baseline` x64 build) | about 409 MiB |
| `copilot` | GitHub Copilot (`copilot`) | `npm install -g @github/copilot` into `/data/.local`. T3 leaves it off: enable and sign in from **Settings → Providers → GitHub Copilot** (needs a Copilot plan). Copilot can reuse a `gh` login | about 247 MiB, plus about 381 MiB it unpacks into `/data/.cache/copilot` on first run |
| `pi` | Pi (`pi`) | `npm install -g --ignore-scripts @earendil-works/pi-coding-agent` into `/data/.local` (T3's own install hint) | about 152 MiB |
| `muse` | Muse Code (`muse`) | Meta's installer (`https://dev.meta.ai/install.sh`, with `MUSE_NO_MODIFY_PATH=1`): a launcher in `/data/.local/bin` | about 396 MiB |
| `cursor` | Grok Build | nothing to install: Grok Build runs through the Cursor SDK, which ships inside T3. Sign in from **Settings → Providers → Grok Build** (a paid Grok Build plan, or `CURSOR_API_KEY`) | 0 |
| `antigravity` | Antigravity | nothing installed by this image: T3 downloads its runtime into `/data/.t3/tools/antigravity-acp` when you install it from **Settings → Providers** | about 916 MiB, once T3 installs it |

The default is **`claude codex`**, set in the image ENV and both YAML files.
Add tokens to install more (`"claude codex opencode pi"`); `none` installs
nothing. Like the tool groups, it is an explicit list with no `all`, so a
provider T3 adds later never starts downloading by itself. Change it the
same way as the groups: with `/app/set environment=`, never the YAML (see
[Changing groups on RouterOS](#changing-groups-on-routeros), with
`T3APP_PROVIDERS=` as the key).

How the installs behave:

- **Only while missing.** A provider installs only while its CLI is not on
  PATH. A CLI you installed yourself, or one T3's welcome screen installed,
  always wins and is never replaced.
- **T3 owns updates afterwards.** These are the same installs a user would
  make, so T3's **Update** recognizes them. For an npm install it runs
  `npm install -g` against `/data/.local`; for the others it runs the CLI's
  own updater (`claude update`).
- **Deselecting deletes nothing.** Removing a token stops future installs.
  The CLI, its login and its history stay in `/data`; delete them yourself
  if you want the space back.
- **`grok` is retired.** T3 Code 0.1.14 replaced the Grok CLI provider with
  Grok Build, which is the `cursor` token above. An older `T3APP_PROVIDERS`
  that still names `grok` logs a warning and installs nothing. An earlier
  install stays in `/data/.grok`, with its `grok` and `agent` links in
  `/data/.local/bin` and the PATH line its installer added to
  `/data/.bashrc`; delete them to get about 192 MiB back. Its `agent` is
  not the Cursor Agent CLI that T3's Grok Build docs mean (needed only to
  log in to an OAuth MCP server), and that CLI's installer uses the same
  `/data/.local/bin/agent` path, so remove the old link first.
- **Installing is not enabling.** Which providers T3 shows and uses is still
  **Settings → Providers**. T3 re-checks providers every 5 minutes and
  whenever Settings → Providers opens, so a CLI that finishes installing
  after the welcome screen appeared shows up then.
- **Retries.** The background run retries for about a day (15 s, 1 m, 5 m,
  15 m, 30 m, then hourly). `t3app providers install` retries now, and
  `t3app providers status` shows each provider's state,
  where its CLI resolves and its last error.
- **Disk.** Each install needs about twice its size free in `/data` (the
  download or npm cache plus the install), plus 256 MiB. With less, that
  provider fails with a `low disk` error, nothing is written, and the retry
  schedule applies; T3 keeps running.
- **Vendor installers.** `muse` runs the vendor's current
  `install.sh` over HTTPS, the same command their docs give. Nothing is
  pinned, so the vendor's own updater keeps working; the trust is the
  vendor's endpoint, as it is for a user running that command.
- **Logs.** All background installs log under `/data/.local/state/t3code/`:
  `providers.log` (the provider installs, including Claude's),
  `skills.log` ([skills](#skills-t3app_skills)), `tool-groups.log` (the
  tool groups) and `host-cdb.log` (the
  [RouterOS host's address book](#reach-the-routeros-host-with-centrs)). Each start appends; the logs rotate at
  about 1 MiB and survive image replacement.

Codex also has a second path in T3: **Continue with ChatGPT** downloads
T3's own managed Codex into `/data/.t3/tools/codex`, separate from the
`codex` CLI. **Use existing CLI** uses the CLI installed here.

The container has no system keychain, so when you sign in to GitHub Copilot,
T3 asks before Copilot saves its login unencrypted in
`/data/.copilot/config.json`.

Other T3 drivers (Kiro, fx, and agents from the ACP registry, last in
**Add provider**) are not installed by this image. Install them yourself
from a T3 terminal, into `/data/.local/bin` or another directory in the home,
or [open an issue](https://github.com/tikoci/app-t3code/issues) to ask for a
token. A token this image does not know is ignored with a warning in the
container log. Provider logins, settings and sessions for every provider
live in the home.

> [!IMPORTANT]
> **Upgrading from an image that baked Codex and OpenCode.** Earlier images
> carried `codex` and `opencode` in `/usr/local`. After `/app/update`, the
> default installs `claude` and `codex` into the home on first start (Codex
> is a download of about 166 MiB, then about 437 MiB in `/data`). OpenCode is
> no longer installed by default: add `opencode` to `T3APP_PROVIDERS` to
> keep it. Logins, settings and sessions in `/data` stay either way.

#### Skills (`T3APP_SKILLS`)

[Agent skills](https://agentskills.io) are folders with a `SKILL.md` that
an agent loads when a task matches. `T3APP_SKILLS` imports them from GitHub
into the home at each start, in the background, with the
[`skills`](https://github.com/vercel-labs/skills) library (the one behind
`npx skills`, pinned in the image). The default, **`tikoci/routeros-skills`**,
is tikoci's RouterOS skills, all of them.

Tokens are separated by spaces and use the `skills` CLI's syntax:

| Token | Imports |
|---|---|
| `owner/repo` | every skill in the GitHub repository |
| `owner/repo@skill` | one skill from it |
| `owner/repo#ref` | pinned to a branch, tag or commit (also `owner/repo#ref@skill`) |
| `none` | nothing |

Large repositories are easier to take a few at a time.
[wiresage/routeros-skills](https://github.com/wiresage/routeros-skills) has
35 skills; to add only its BGP and OSPF ones beside the default:

```text
T3APP_SKILLS="tikoci/routeros-skills wiresage/routeros-skills@routeros-bgp wiresage/routeros-skills@routeros-ospf"
```

Tokens from the same repository and ref are fetched once. Set it with
`/app/set environment=` like the groups (see
[Changing groups on RouterOS](#changing-groups-on-routeros), with
`T3APP_SKILLS=` as the key). Use spaces, never commas: RouterOS splits
`environment=` values on commas.

Where they go: each skill's files land in `/data/.agents/skills/<name>`,
which Codex reads (and other agents that read the shared `~/.agents/skills`
directory). Claude Code gets a link to it in `/data/.claude/skills/<name>`
(or `$CLAUDE_CONFIG_DIR/skills`). After skills change, use **Restart agent
session** in T3 for a running agent to see them.

How the imports behave:

- **Refreshed at start.** Each start fetches every selected repository
  once, installs what is missing, and moves skills from a token without
  `#ref` to the repository's newest commit. A pinned `#ref` is never moved
  (a branch or tag that moves upstream stays where it was installed until
  the token changes), so pin `#ref` for stability. A floating source that
  reports no commit is installed again on every update, since it can't be
  shown unchanged. A missing Claude link is put back on its own, without
  fetching a newer copy.
  `t3app skills update` does the same now; `t3app skills install` only adds
  what is missing or whose token changed.
- **The earlier token wins a clash.** Two repositories can share a skill
  name (tikoci's and wiresage's both have `routeros-firewall`,
  `-fundamentals`, `-hotspot` and `-scripting`). Every token is resolved
  before anything is written, each name goes to the first token that has
  it, and the later one is reported as `skipped (clash)`.
- **Your skills win.** A skill folder (or Claude entry) this image did not
  install is never written over: it shows as `skipped (not ours)`. A skill
  you edited after it was installed is left alone and shows as `modified`.
  To take the upstream version again, delete its folder and run
  `t3app skills install`.
- **Deselecting deletes nothing.** Removing a token stops future imports;
  the files stay (`kept`). `npx skills remove -g <name>` removes one.
- **Offline is fine.** Installed skills live in `/data` and survive image
  replacement. If any selected repository can't be fetched, that pass
  installs and updates nothing (which token wins a name is known only when
  every repository resolved), and the background run retries for about a
  day, like the provider installs.
- **Rate limits and tokens.** The library uses `GH_TOKEN` or `GITHUB_TOKEN`
  when set, for GitHub's API and (since skills 1.12) as the credential for
  its HTTPS git clones from github.com, so private repositories work too;
  otherwise GitHub allows 60 anonymous requests an hour per address, and a
  start makes one per repository. A rate-limit failure says so in
  `t3app skills status`.
- **Name clashes in the global lock.** The library refuses a skill whose
  name differs only in case from an entry in `~/.agents/.skill-lock.json`
  (left by an `npx skills` install, say), with
  `SKILLS_INSTALL_NAME_COLLISION`. Only that skill fails; the rest of its
  repository installs, and an installed copy stays as it was. Remove the
  stale entry (`npx skills remove -g <Name> -y`, with the case the error
  shows) and run `t3app skills update`.
- **Telemetry off.** The import turns off the library's usage telemetry.
  An `npx skills` you run yourself follows its own defaults.

What this image installed is recorded in
`/data/.local/state/t3code/skills.json` (per skill: token, source, commit
and a hash of the folder), beside `skills.log`. The library also records
the skills in its own lock, `/data/.agents/.skill-lock.json`, so
`npx skills list -g` shows them; leave `XDG_STATE_HOME` unset (the image
does), or `npx skills` looks for that lock somewhere else.

### What agents are told about the container

By default, Claude Code, Codex and OpenCode sessions start with a short note
from the image, [`/etc/t3app/agent-note.txt`](etc/t3app/agent-note.txt). It
says that the agent runs in a container, usually on a router, that `/data` is
what lasts, how to install a missing tool without root, and that it should ask
you before it changes the host's configuration. Test routers it starts itself
with quickchr are its own to change. For the state of the tool groups,
provider CLIs and skills it points to `t3app status`.

The note comes from system-wide files in the image, so nothing is written to
your home, and it changes only with the image:

| Provider | How it gets the note | Your own instructions |
|---|---|---|
| Claude Code | `/etc/claude-code/CLAUDE.md` | `/data/.claude/CLAUDE.md` loads as well |
| Codex | `developer_instructions` in `/etc/codex/config.toml` | `/data/.codex/AGENTS.md` loads as well. If you set `developer_instructions` in `/data/.codex/config.toml`, yours replaces the note |
| OpenCode | `instructions` in `/etc/opencode/opencode.json` | `/data/.config/opencode/AGENTS.md` loads as well |

Other providers don't get it. To give one the same facts, point its own
instruction file at the path above. The note is guidance for the agent, not
a lock: what an agent can do on the router is set by the
[RouterOS account](#reach-the-routeros-host-with-centrs) you give it.

### Installed package inventory

The image includes Debian command-line basics (`bash`, `awk`, `sed`, `grep`,
`find`, `diff`, `tar`, `gzip`, `xz`, `patch`, `file`), `fd`, rsync, tmux,
Git/SSH, the GitHub CLI (`gh`), curl, jq,
ripgrep, make, the `sqlite3` CLI, zstd, Python 3 with
[uv](https://docs.astral.sh/uv/) and `uvx`, and Node.js/npm in addition to
the agent and RouterOS tools below. This is a selected toolset; `make` does
not imply a C/C++ compiler, and other language SDKs are out of scope. The
native libraries for T3's built-in browser are core too (T3 downloads the
browser itself on first use).

`gh` enables T3's GitHub source-control provider. Log in once with
`gh auth login` from a T3 terminal, or set `GH_TOKEN`. The container has no
keyring, so `gh auth login` stores the token in a file under gh's default
config directory, `/data/.config/gh`, which survives image replacement. If
you set `GH_CONFIG_DIR`, keep it under `/data`, or the login is lost on the
next update. T3's other providers
(GitLab, Forgejo/Gitea, Azure DevOps, GitCafe) need CLIs this image does not
bundle yet; see [issue #15](https://github.com/tikoci/app-t3code/issues/15).
Plain `git` over HTTPS or SSH works with any forge.

Python has no pip, and a plain `python3 -m venv` fails because Debian's
`ensurepip` is not installed; use uv instead. `uv venv` and
`uv sync` create project environments with the image's Python, `uvx <tool>`
runs a Python CLI in an isolated environment, and `uv tool install` puts its
command in `/data/.local/bin`. uv's cache (`/data/.cache/uv`) and tool
environments (`/data/.local/share/uv/tools`) are in the home, so they survive
image replacement. `UV_PYTHON_DOWNLOADS=manual` keeps uv from fetching a
managed Python unless you run `uv python install`. A venv built against one
Python minor version may need recreating after an image update changes it.
The image pins uv with the `UV_VER` build argument.

Every image build records its installed Debian packages (including transitive
dependencies), versions, architecture, installed sizes, selected executable
availability, runtime versions, and top-level global npm/Bun packages in
`/usr/share/t3code/inventory/`. Read `README.md`, `packages.tsv`,
`commands.tsv`, or `inventory.json` there. `tool-groups.json` holds
`t3app tools status --json --groups all` as evaluated at build time. These describe the image before
first boot; Claude, browser downloads, and tools installed in your home are
outside this inventory. A command on PATH can also be a downloader shim.

The [CI workflow](https://github.com/tikoci/app-t3code/actions/workflows/ci.yml)
uploads `image-inventory-<source SHA>` with separate `linux_amd64/` and
`linux_arm64/` directories, build metadata, the source commit, and the actual
CI host's full Debian/Ubuntu package inventory under `runner/`. Artifacts
are retained for 90 days. Published builds also record the image digest;
PR builds have no published registry digest. Curated documentation should
cite the build/architecture it describes rather than copying a timeless
package list into this README.

To inspect a local build without starting T3 or running the first-boot installer:

```sh
bun lib/image-inventory.ts --image app-t3code:test --output image-inventory
```

See the [GitHub runner comparison and package recommendations](docs/research/2026-11-agent-tools/README.md)
for a dated amd64 snapshot, pinned Ubuntu 24.04/26.04 runner data for both
architectures, dependency-cost estimates, and the proposed additions. Package
choices are tracked in [issue #5](https://github.com/tikoci/app-t3code/issues/5);
the core network tools and group assignment are in [Optional tool groups](#optional-tool-groups).

### Optional tool groups

`T3APP_TOOL_GROUPS` selects optional tool groups from the same image and
the same `/app` YAML. There are no profile tags or separate apps. Separate
names with spaces, for example `"capture labs"`. The parser also accepts `+`
and commas, but RouterOS splits `/app/set environment=` values on commas, so
use spaces on a router. Names are case-insensitive. An unknown name is
logged as a warning and ignored. T3 always starts, whatever the selection
says.

| Value | Selects |
|---|---|
| `capture labs vpn routing dev` | the default: every current group, as an explicit list (the image `ENV` and the YAML both set it) |
| unset or empty | the same default (a key dropped by `/app/set environment=` falls back to it) |
| a shorter list, e.g. `"capture labs"` | only those groups |
| `none` | core only |
| `all` | every group, **including groups added in later images** |

The default is a list rather than `all` so that a group added in a later
image never starts downloading on an existing install by itself: you opt in
by adding its name. Remove names to skip groups.

All five groups are delivered as persistent payloads in the home (`dev` from
npm, the others from Debian packages; see
[Persistent payloads](#persistent-payloads)). They install one at a time in
the background after T3 starts. With the default, the first start downloads
about 120 MiB (about 75 MiB of `.deb` files plus the `dev` npm packages) and
needs roughly 660 MiB more in `/data` once all five are installed (amd64
measurements in the table below), plus 256 MiB of headroom while installing.
After an image update that changes the package pins, the refreshed payloads
install next to the previous ones, which are kept (an offline fallback)
until `t3app tools prune`: budget about twice that. On a fast
link that takes a few minutes; at 1 Mbit/s plan for about 15 minutes. With
too little space a group fails with a `low disk` error and T3 keeps
running.

> [!IMPORTANT]
> **Upgrading from an image before the five-group default.** Older images
> treated an unset `T3CODE_TOOL_GROUPS` as core only. After `/app/update` to
> this image, an install that never set the key starts downloading all five
> groups in the background. To keep core only, set `none` first (see
> [Changing groups on RouterOS](#changing-groups-on-routeros)); the setting
> survives `/app/update`. Never reapply the YAML to change it.
>
> The same update removes the bundled `muse` binary. Muse logins and history
> in `/data` stay; add `muse` to `T3APP_PROVIDERS` to install it into the
> home again (see [Providers](#providers-t3app_providers)).

`browser` and `agents-extra` are no longer groups. T3's browser libraries
are core, and the provider CLIs are described in
[Environment and providers](#environment-and-providers). A selection that
still names them logs an unknown-group warning and otherwise works.

| Group | Contents | Download → on disk (amd64, this image's locks) |
|---|---|---|
| `capture` | tcpdump, TShark (`dumpcap`, `capinfos`, `editcap`, `mergecap`, `text2pcap`), nfdump (`nfcapd`) | 31.1 MiB → 156 MiB (46 packages) |
| `labs` | quickchr, QEMU x86/ARM64 emulators, qemu-img, SeaBIOS and ARM64 UEFI firmware | 32.7 MiB → about 309 MiB after pruning firmware (32 packages); quickchr is in the image |
| `vpn` | WireGuard tools (`wg`, `wg-quick`), strongSwan (`pki`, `swanctl`, charon), OpenVPN, ike-scan, ZeroTier (`zerotier-one`, `zerotier-cli`, `zerotier-idtool`); no tunnel or service starts by default | 6.6 MiB → 22.8 MiB (16 packages) |
| `routing` | BIRD 2 (`bird`, `birdc`), ndisc6, arping, arp-scan, nftables, conntrack, nmap | 8.3 MiB → 33 MiB (21 packages) |
| `dev` | TypeScript, CSpell, markdownlint-cli2 and Biome fallbacks; project lockfiles win | npm packages → about 149 MiB |

The `vpn` size was measured from the amd64 image lock on 2026-11-23
([PR #61](https://github.com/tikoci/app-t3code/pull/61)).

Installing a tool does not grant the privileges to use it, and a group
being `ready` means its files are installed and load, not that every
operation is allowed. Live capture, raw-socket peers, tunnels and firewall
changes need capabilities or devices that a RouterOS container may not have;
see [Privileges by tool](#privileges-by-tool). Each group's `privileges`
field (and `core.privileges`) in the status output says the same. Granting
them is an operator deployment choice: nothing in this image changes RouterOS
settings, starts a privileged helper, or ships an alternate YAML.

At a glance, by what the operation needs beyond installation:

| Needs | Core | `capture` | `labs` | `vpn` | `routing` | `dev` |
|---|---|---|---|---|---|---|
| Nothing | client tools, UDP traceroute, `ip`/`ethtool` queries | capture files, `dumpcap -D`, `nfcapd` ≥1024, TZSP via `tshark -i udpdump` | TCG guests, user networking, `qemu-img` | keys, certificates, `ike-scan --sport=0` | BIRD ≥1024, `nmap -sT`, ARP decode from files | everything |
| `CAP_NET_RAW` | `traceroute -T`/`-I`, `radsniff` live, `mtr` (bounding set), `ping` without `ping_group_range` | live capture | — | — | ARP/ND probes, raw scans, OSPF | — |
| `CAP_NET_ADMIN` | `ip`/`ethtool` changes | — | TAP (with `/dev/net/tun`) | WireGuard, OpenVPN and ZeroTier tunnels (OpenVPN and ZeroTier with `/dev/net/tun`) | `nft`, `conntrack`, kernel route sync | — |
| `CAP_NET_BIND_SERVICE` (ports <1024, where restricted) | low-port listeners | — | — | `ike-scan` source port 500 | BGP on 179 | — |
| A device | — | — | `/dev/kvm` for acceleration | `/dev/net/tun` for OpenVPN and ZeroTier | — | — |
| Root | — | — | — | `wg-quick`, charon, ZeroTier daemon | — | — |

RouterOS 7.25 added a per-service privileged mode to app YAML:
`privileged: true` under a service (7.24.7 ignores the key). Only `true`
works; `privileged: yes` silently leaves the container unprivileged. On a
7.25.2 CHR it widened `/dev` from 18 entries to 405 but did not change the
capability set: root had the full set either way, and a non-root user had
none either way ([measurements](https://github.com/tikoci/app-t3code/issues/7#issuecomment-7137563446)).
So for the `node` app process, privileged mode alone is not expected to
grant any capability in the table above. It also turned unprivileged ICMP
sockets off (`ping_group_range` went from `65534 65534` to `1 0`). The
unprivileged T3 image on a 7.25.3 CHR matched: `/container/shell` with
`user=root` has every capability in the table above, and `node` has none. `/dev/net/tun` is there in every container, `/dev/kvm` only
where the host exposes virtualization (root only), and the app has no
`/dev/ppp`. `devices=` passes PCI or SCSI hardware through, not device
nodes. Results per tool are in [Privileges by tool](#privileges-by-tool);
arm64 and real hardware remain open in
[#7](https://github.com/tikoci/app-t3code/issues/7).

#### Privileges by tool

The app runs as `node` (UID 1000) with no capabilities. "None" means the
operation works that way. Other entries name what it needs: a host or
namespace setting (such as `net.ipv4.ping_group_range` for `ping`), a
capability, a device, or root.

Two columns hold results. **Docker** means run as `node` with `CapEff 0`
under Docker (habitat C). **RouterOS** means the `/app` install on a 7.25.3
x86 CHR (`0.1.16-app.253`, unprivileged, no `devices=`), against the host
and a second router beyond it
([lab results](docs/research/2026-12-routeros-container-lab/README.md),
[#7](https://github.com/tikoci/app-t3code/issues/7)). Root in that
container (`/container/shell app-t3code user=root cmd=…`) has every
capability, so a RouterOS cell says `node` when the app user is enough,
root when it takes root, or why neither works. *Expected* means not
demonstrated; *not tried* means not run there.

| Where | Tool / operation | Needs | Docker | RouterOS 7.25.3 |
|---|---|---|---|---|
| core | `dig`, `whois`, SNMP, RADIUS (`radtest`, `radclient`) and MQTT clients, `curl`, `ssh`, `centrs` | None | expected | `node`: `dig`, SNMP get/walk, `radtest`/`radclient`, `mosquitto_pub`/`_sub`, `curl`, centrs API, REST, MAC-Telnet and btest. centrs SSH uses keys only (not tried with one) |
| core | `nc`, `socat`, `iperf3` | None on ports ≥1024; `CAP_NET_BIND_SERVICE` below that where the namespace restricts it | expected | `node` on ports ≥1024 (`socat` syslog listener). Below 1024, root: RouterOS keeps `ip_unprivileged_port_start` at 1024 |
| core | `ip`, `ethtool` | None to query; `CAP_NET_ADMIN` to change anything | expected | changes as root. Only some link types exist (see below) |
| core | `ip link add … type vxlan` | `CAP_NET_ADMIN` | expected | root: VXLAN to the host and, with a NAT accept rule, to a router beyond it |
| core | `tc` | `CAP_NET_ADMIN` | expected | root, but of the root qdiscs tried only `pfifo` was accepted: `netem`, `tbf`, `htb`, `fq_codel` and others were not found. Ingress, filters and policing not tried |
| core | `python3` raw frames (LLDP, PPPoE PADI) | `CAP_NET_RAW` (`AF_PACKET`) | expected | root. An MNDP announcement is UDP, so `node` can send it |
| core | `traceroute` (UDP, default) | None | expected | not tried |
| core | `traceroute -T`/`-I` | `CAP_NET_RAW` | refused | root |
| core | `ping` | ICMP echo sockets allowed by `net.ipv4.ping_group_range` (Docker allows all groups); otherwise `CAP_NET_RAW`. The image's `ping` has no file capability | works under Docker | root. `node` is refused: gid 1000 is outside RouterOS's `65534 65534` |
| core | `mtr` | Its helper `mtr-packet` has a `cap_net_raw` file capability: `CAP_NET_RAW` must be in the container's bounding set | works under Docker | `node` |
| core | `radsniff` (from `freeradius-utils`) | None for files; `CAP_NET_RAW` to capture | refused | not tried |
| `capture` | `tshark -r`, `tcpdump -r`, `capinfos`, `editcap`, `mergecap`, `text2pcap`, `nfdump`, `dumpcap -D` | None | works | `node` (`nfdump`, `tshark -r`) |
| `capture` | `nfcapd` on a port ≥1024 | None | works (NetFlow v5) | `node` (NetFlow v9 from `/ip/traffic-flow`) |
| `capture` | `tshark -i udpdump` (a TZSP stream on a UDP port ≥1024) | None | expected | `node`, through the `tshark` wrapper |
| `capture` | `tcpdump -i`, `dumpcap -i`, `tshark -i` | `CAP_NET_RAW` | refused | root for `tcpdump -i`, with `-Z root` (the image has no `tcpdump` user to drop to). `dumpcap -i` and `tshark -i <interface>` not tried |
| `vpn` | `wg genkey`/`pubkey`, `pki` keys/CA/certificates, `openvpn --genkey`, `ike-scan --sport=0` | None | works | not re-run (offline) |
| `vpn` | `swanctl` | A running charon's VICI socket | no charon (reported, not refused) | root, against root's charon |
| `vpn` | WireGuard interface (`ip link add … type wireguard`, `wg set`) | `CAP_NET_ADMIN` and the kernel module (no `/dev/net/tun`) | expected | **not in the kernel** (`Unknown device type` as root). A user-space `wireguard-go` over `/dev/net/tun` worked as root; none ships |
| `vpn` | `wg-quick up` | **Root**: it re-runs itself with `sudo`, which the image lacks | fails as `node` (`sudo: not found`) | not tried; it would need a user-space WireGuard |
| `vpn` | OpenVPN tunnel | `CAP_NET_ADMIN` and `/dev/net/tun` | expected | root, as client and as server. `node` on a tun root made for it |
| `vpn` | charon (IKE daemon) | **Root**; shipped without a wrapper | expected | root, with kernel-libipsec and its libraries preloaded by hand. `node`: `charon` aborts |
| `vpn` | `ike-scan` default source port 500 | `CAP_NET_BIND_SERVICE` where ports below 1024 are restricted | expected | not tried; root by the port rule |
| `vpn` | `zerotier-idtool generate`/`validate`/`getpublic`, ZeroTier version queries | None | works | not re-run (offline) |
| `vpn` | `zerotier-cli` operations | A running daemon and its authorization token | no daemon (reported, not refused) | root, against root's daemon |
| `vpn` | `zerotier-one` tunnel | Root, `CAP_NET_ADMIN` and `/dev/net/tun`; see [ZeroTier's container guide](https://docs.zerotier.com/docker/) | expected | root: `ONLINE`, and it made its tap on `join`. A network with RouterOS not tried |
| `routing` | `bird -p`, BGP on ports ≥1024, `birdc` on its socket | None | works (eBGP prefix exchange) | `node`: sessions with the host and a router beyond it |
| `routing` | BGP on port 179 | `CAP_NET_BIND_SERVICE` where ports below 1024 are restricted (Docker sets `ip_unprivileged_port_start=0`) | expected | listening takes root. Rarely needed: RouterOS dials any `remote.port`, and dialling the router's 179 works as `node` |
| `routing` | BIRD OSPF; kernel route sync | `CAP_NET_RAW`; `CAP_NET_ADMIN` | expected | root: OSPF Full with the host, routes installed in the container. As `node` the interface becomes a stub |
| `routing` | `nmap -sT`, NSE script data | None | works | not tried |
| `routing` | `nmap -sS` and other raw scans, raw NSE scripts | `CAP_NET_RAW` | refused (`-sS`) | root (`-sS`, `broadcast-dhcp-discover`). `broadcast-pppoe-discover` fails on RouterOS's reply |
| `routing` | `arping`, `arp-scan` on an interface | `CAP_NET_RAW` | refused | root |
| `routing` | `arp-scan --readpktfromfile` (decode a capture, with vendor names) | None | works | not tried |
| `routing` | `rdisc6`, `ndisc6` | `CAP_NET_RAW` | expected | root: `ndisc6` answered; `rdisc6` got no RA |
| `routing` | `nft` (even `nft -c`), `conntrack -L` | `CAP_NET_ADMIN` and netfilter netlink | refused | root: `nft` table, chain and rule. `conntrack` not tried |
| `labs` | quickchr / QEMU with TCG and user networking, `qemu-img` | None | works (CHR 7.25.1 x86 and arm64 guests booted from the payload on amd64; ARM64 firmware discovery shipped in [quickchr 0.5.6](https://github.com/tikoci/quickchr/releases/tag/v0.5.6)) | not tried |
| `labs` | KVM acceleration | `/dev/kvm` readable and writable by `node`, and host support | fails without the device under Docker ("Could not access KVM kernel module"); untested with one | on a nested-KVM CHR, `/dev/kvm` is there with mode 600: root (`-accel kvm`) |
| `labs` | TAP networking | `CAP_NET_ADMIN` and `/dev/net/tun` (or a TAP pre-created for `node`) | fails without the device under Docker (`could not open /dev/net/tun`); untested with one | root can make a tap; QEMU on one not tried |
| core | T3's built-in browser sandbox | User namespaces, if the host allows them | expected | `node` can make user namespaces; the browser not tried |
| providers | Provider CLIs in the home (`claude`, `codex`, …) | None | expected | `node` (CHR acceptance in #13 and #46) |
| `dev` | everything | None | works | not re-run |

What differs on RouterOS, in the same lab:

- **Root is the lever, not privileged mode.** `/container/shell` with
  `user=root` has every capability (like Docker's `--cap-add=ALL`, seccomp
  still on), in the unprivileged app. `node` has none. In plain Alpine
  containers, privileged mode changed neither (root kept every capability,
  `nobody` got none) and turned unprivileged ICMP sockets off; the app
  image as `node` in a privileged container is unmeasured. Whether T3's agents should ever get root is
  a design question for
  [#71](https://github.com/tikoci/app-t3code/issues/71) and `SECURITY.md`.
- **The kernel decides which interfaces exist.** Root can make `vxlan`,
  `bridge`, `veth`, `xfrm`, `tun` and `tap` links. GRE and GRETAP, IPIP,
  `sit`, `ip6tnl`, VTI, kernel WireGuard, VLAN, macvlan, ipvlan, dummy,
  bond, geneve and L2TPv3 don't exist there, and ESP states are refused (no
  kernel IPsec). VXLAN is the one kernel tunnel that worked. The others
  that work run their data plane in user space over `/dev/net/tun`, which
  every container has with mode 666: OpenVPN, strongSwan's kernel-libipsec,
  ZeroTier and a user-space WireGuard.
- **No PPP device in the app.** The unprivileged app has no `/dev/ppp`,
  and root's `mknod` is refused, so the PPP peers stay in the `labs` guest
  (below). The kernel has PPP (char device 108), and root could open
  `/dev/ppp` in a privileged plain Alpine container, but no PPP session
  was tried, and making the app privileged means new YAML (a volume
  wipe).
- **The app's masquerade.** `/app` adds `chain=srcnat action=masquerade
  in-interface=internal`. Flows the container opens to a router beyond the
  host leave with the host's address, so configure that router with the
  host's address wherever it checks the sender (User Manager's router,
  `/radius`, a BGP or IPsec peer). Flows that router opens toward the
  container keep the container's address. Where the container answers
  with a new flow (btest UDP `receive`, VXLAN), add a `chain=srcnat
  action=accept` from the container to that router above the dynamic rule;
  VXLAN also needs its stale conntrack entries removed. Traffic between
  the container and the host isn't NATed.
- **Layer 2 is the host's app bridge.** ARP, ND, LLDP/CDP/MNDP, DHCP,
  PPPoE discovery and OSPF hellos reach only the host. Routing (OSPF, BGP)
  still reaches past it.
- **Root once, then `node`.** Two patterns worked. Root can `setcap` a copy
  of a tool on the root filesystem (not `/data`, which is `nosuid`), which
  `node` then runs with raw sockets: `ping`, `tcpdump`, `arp-scan`,
  `ndisc6`. Tools that need payload libraries (`arping`, `nmap`, `bird`,
  `dumpcap`, `tshark`) don't work that way, because the loader ignores
  `LD_LIBRARY_PATH` for them. Root can also make a tun owned by `node`
  (`ip tuntap add … user node`), which `node`'s `openvpn` uses with
  `dev <tun>` and `ifconfig-noexec`. Whether either survives `/app/update`
  is untested.
- **Root running payload tools trusts `node`.** `/data` belongs to `node`,
  so root running a tool from a payload runs whatever `node` (or an agent
  working as `node`) left there.

The [tools ↔ RouterOS map](#tools--routeros-map) below groups the same results by tool group.

Tools changed or moved because of privileges, not size:

- **Moved to a Linux guest under `labs`**: `pppd`, `xl2tpd`, `sstpc`,
  `pppoe` and `lldpd`. They cannot work from a payload under `/data` even
  in a privileged container. Selecting `labs` does not create that guest or
  install them: boot a Linux VM with QEMU yourself, then install them in it
  with its own package manager (as root, in the guest). `pppd` needs root and reads `/etc/ppp/options`
  before its arguments. `xl2tpd` and `sstpc` start `/usr/sbin/pppd` by a
  compiled-in path. `lldpd` needs root and a `_lldpd` user for privilege
  separation (`no _lldpd user for privilege separation`). On RouterOS the
  app also has no `/dev/ppp`.
- **Shipped, but needs root**: `wg-quick` and charon. As `node`, use `wg`
  with `ip link` for WireGuard where the kernel has it (RouterOS's doesn't),
  and `pki` for IKEv2 certificates. charon has no wrapper: on RouterOS it
  ran as root only with `libstrongswan`, `libcharon` and its daemon plugins
  preloaded (the `ipsec` step of the lab's
  [`tier-a-ctr.sh`](docs/research/2026-12-routeros-container-lab/tier-a-ctr.sh)).
- **Unprivileged defaults in tests and docs**: `ike-scan --sport=0`, BIRD
  BGP on ports ≥1024, `nmap -sT`, NetFlow collection on ports ≥1024.
- **Readiness does not depend on privileges**: `nft` and `conntrack` open
  a netfilter netlink socket even for `--version`. If a kernel (or QEMU
  user-mode emulation) lacks it, their probe still counts the tool as
  loaded, so one missing kernel feature does not fail `routing`.

#### Tools ↔ RouterOS map

To find which tool goes with a RouterOS feature, ask an agent. The default
`T3APP_SKILLS` imports the
[`routeros-linux-tools`](https://github.com/tikoci/routeros-skills/tree/main/routeros-linux-tools)
skill into `~/.agents/skills/routeros-linux-tools` at each start. If a
folder of that name was already there and `t3app` doesn't own it, it stays
in use and `t3app status` shows the skill as `skipped (not ours)`. To
take the upstream skill instead, move that folder somewhere else first
(this image never installed its files), then run `t3app skills install`;
see [Skills](#skills-t3app_skills). Start from a RouterOS feature.
For each one the skill gives the Linux tool, the RouterOS side to set,
both sides' commands, what shows it worked, and how far a lab run backs it.
It was written from this image's lab runs.

This table shows what this image adds to that: which group ships each
tool, which features its tools were run against, and the least they ran as
in the app. The runs used a 7.25.3 x86 CHR, against the host and a second
router beyond it
([lab results](docs/research/2026-12-routeros-container-lab/README.md)).
[Privileges by tool](#privileges-by-tool) says why each one needs what it
does.

| Group | Tools | RouterOS features | Runs as in the app |
|---|---|---|---|
| core | `centrs`; a `python3` MNDP announcement | `/ip/service` (API and REST; centrs SSH uses keys only, and a key login was not tried), MAC-Telnet (the host only, L2), MNDP (`centrs discover`; the host lists the container), `/tool/bandwidth-server` and `-test` (`centrs btest`) | `node` |
| core | `dig`, `snmpwalk`/`snmpget`, `radtest`/`radclient`, `mosquitto_pub`/`_sub`, `curl`, `socat`, `python3 -m http.server` | `/ip/dns`, `/snmp`, `/user-manager`, `/radius/incoming`, `/iot/mqtt`, WebFig, remote syslog, `/tool/fetch` | `node`; root for an SNMP trap listener on 162 |
| core | `ping`, `traceroute -I`/`-T`, `mtr`; `python3` raw frames | ICMP; sending LLDP, a PPPoE PADI | root; `mtr` as `node` |
| core | `ip link` | `/interface/vxlan` | root |
| `capture` | `tcpdump`, `tshark`, `nfcapd`/`nfdump` | `/ip/neighbor` (seeing LLDP, CDP), SNMP trap decode, `/tool/sniffer` TZSP streaming, `/ip/traffic-flow` | `node`; live capture as root |
| `routing` | BIRD | `/routing/bgp`; `/routing/ospf` | `node` for BGP; root for OSPF, to listen on 179 or to install routes |
| `routing` | `arping`, `arp-scan`, `ndisc6`/`rdisc6`, `nmap` | ARP, IPv6 ND, `/ip/dhcp-server` (discover), SYN scans | root |
| `vpn` | `openvpn`, `charon`/`swanctl` | `/interface/ovpn-server` (as client), `/interface/ovpn-client` (as server), `/ip/ipsec` | root; the `openvpn` client also as `node` on a tun root made for it |
| `vpn` | `wg` | `/interface/wireguard` keys | `node`; a peer needs a user-space WireGuard (below) |
| `vpn` | `zerotier-one`/`zerotier-cli` | `/zerotier`: the daemon came online and made its tap; a network with RouterOS not tried | root |
| a `labs` guest you provision | `pppd`, `sstpc`, `xl2tpd`, `pppoe`, `lldpd` | PPP sessions with `/interface/sstp-server`, `l2tp-server`, `pppoe-server` and `pptp-server` (none tried), sending LLDP from a daemon | root in the guest; the app has no `/dev/ppp` |
| core | `ip link`, `ip l2tp` | `/interface/gre`, `ipip`, `6to4`, `vlan`, `l2tp-ether`; kernel WireGuard | none: not in the container's kernel |
| none | — | `/interface/eoip` | none: no Linux driver; not tried |

What's particular to this image:

- `tcpdump -i` needs `-Z root`, because the image has no `tcpdump` user to
  drop to.
- `tshark -i udpdump` (TZSP) works only through the `tshark` wrapper,
  which finds `udpdump`'s libraries.
- `charon` has no wrapper. On RouterOS it ran as root with its libraries
  preloaded by hand (the `ipsec` step of the lab's
  [`tier-a-ctr.sh`](docs/research/2026-12-routeros-container-lab/tier-a-ctr.sh)).
- No user-space WireGuard ships. A `wireguard-go` brought in by hand
  peered with RouterOS as root, with the NAT accept rule in place.
- No MQTT broker ships (`uvx --from amqtt amqtt` runs one).
- `centrs btest server` over TCP needs `connection-count=1` on the router
  ([centrs#653](https://github.com/tikoci/centrs/issues/653)). The image's
  centrs has no RoMON.
- `tc` in the container (root) accepted only the `pfifo` root qdisc of
  those tried (no `netem`, `tbf` or `htb`). To shape, delay or drop
  traffic, use RouterOS `/queue` instead.

Rows not tried yet (WireGuard through the masquerade, RouterOS dialling the
container for IPsec or WireGuard, OpenVPN TAP, a ZeroTier network with
RouterOS, VRRP, IPv6 OSPF and tunnels) are in
[#85](https://github.com/tikoci/app-t3code/issues/85). arm64 and real
hardware are on the Roadmap's Later list.

#### ZeroTier in the vpn group

Selecting `vpn` installs `zerotier-one`, `zerotier-cli` and
`zerotier-idtool` from [ZeroTier's signed Debian repository](https://download.zerotier.com/debian/trixie/).
The image build checksum-checks the release key, scopes it with `signed-by`
and allows only `zerotier-one` from that origin. The usual payload lock
pins its version, architecture, size and SHA256. Its service scripts are
not run, so installing the group starts no daemon and joins no network.
After an image upgrade, an older VPN payload keeps its existing tools
available offline; the ZeroTier commands appear once the refresh finishes.

The identity tool works in a normal T3 terminal without root or a tunnel:

```sh
umask 077
zerotier-idtool generate identity.secret identity.public
zerotier-idtool validate identity.secret
```

Keep `identity.secret` private. For an explicitly started daemon, choose a
persistent home such as `/data/.zerotier-one`: pass that directory as the
daemon's positional home argument and use
`zerotier-cli -D/data/.zerotier-one …` for its CLI. The directory holds the
node identity, network memberships and `authtoken.secret`; the default
`/var/lib/zerotier-one` is outside the persistent home. The daemon needs
root, `CAP_NET_ADMIN` and `/dev/net/tun` to create tunnel interfaces
([upstream container requirements](https://docs.zerotier.com/docker/)).
On a RouterOS CHR the daemon ran as root, came `ONLINE` and made its tap on
`join`; a network with RouterOS's own ZeroTier is untested
([#7](https://github.com/tikoci/app-t3code/issues/7)). Readiness checks only
exercise versions and offline identity generation.

#### Group status for agents

```sh
t3app tools status            # one line per group
t3app tools status --json     # runtime inventory for agents
t3app tools status --groups "vpn routing"   # evaluate another selection
t3app tools groups            # definitions and the network package assignment
```

Each group reports `selected`, a `state`, and whether its checks found the
files (`present`, `missing`). The states are:

| State | Meaning |
|---|---|
| `not-selected` | Not in `T3APP_TOOL_GROUPS` |
| `pending` | Selected; waiting for the background installer |
| `installing` | The background installer is working on it, including waiting to retry (`retrying at …` in `t3app tools status`) |
| `ready` | Selected, and every check passed |
| `failed` | Selected, and checks failed for tools the image should provide, or the last install failed and nothing usable is active |
| `not-implemented` | Selected, but this image has no way to provide the group yet (no group today) |

The selector reports `defaulted: true` when an unset or empty value selected
the default list.

Checks are presence probes (PATH, files, `ldconfig`), not functional tests.
Payload groups are checked at their own shims and manifest instead, so the
result does not depend on the caller's PATH.
`labs` never boots a CHR to check readiness; its install-time smoke tests
boot firmware only (SeaBIOS to "No bootable device", and a 16-byte aarch64
program that powers the machine off). For a payload group, a file check is a
path inside the payload, reported through `groups/<group>/current/root/…`.
Core checks (`t3`, Node, Bun,
Python with uv/uvx, sqlite3, zstd, fd, rsync, tmux, Git/SSH, `gh`, centrs, the core network tools
and the browser's native libraries) are reported separately as `core.state`,
and each provider's state as `providers` (details: `t3app providers status`). At each start the entrypoint logs warnings and a summary to
the container log and writes the same JSON to `/tmp/t3code-tools/status.json`.
The output also points at the immutable build inventory in
`/usr/share/t3code/inventory`.

#### Persistent payloads

A payload group installs into the home volume, not the image, so it costs
nothing in the image (it downloads only while selected) and survives image
replacement and `auto-update`.
`dev` is built from an npm lockfile; `capture`, `labs`, `vpn` and `routing`
from pinned Debian packages (see
[Debian-package payloads](#debian-package-payloads)). All share the same
lifecycle:

- **Start never waits.** At each start the entrypoint relinks payloads that
  are already in the home (offline, no download) and then runs
  `t3app tools install` in the background. T3 is serving while a first
  install is `pending` or `installing`.
- **Pinned and verified.** For `dev`, the image ships the group's
  `package.json` and `package-lock.json` (with npm integrity hashes); the
  installer runs `npm ci --ignore-scripts` from them. Each command must answer
  `--version` (or its group's declared probe) before the payload gets a
  `manifest.json` and is activated. The Debian groups also run functional
  smoke tests: `capture` decodes a test capture, `vpn` generates a strongSwan
  key, a WireGuard key and a ZeroTier identity, `routing` loads nmap's NSE
  help and parses a BIRD BGP config. A payload without a manifest is never trusted.
- **Versioned and atomic.** The payload id is derived from the lock and the
  runtime: CPU architecture and Node's module ABI for `dev`, dpkg
  architecture and Debian release for the Debian groups. Payloads live in
  `/data/.local/share/t3code-tools/groups/<group>/<id>/`; a `current` link is
  swapped atomically, and shims in `/data/.local/share/t3code-tools/bin` are
  on PATH after `/data/.local/bin` and `/data/.bun/bin`. A tool you install
  yourself wins, and a project's own `node_modules/.bin` (`bun run`, `npx`)
  still wins.
- **Refresh without downtime.** A new image with a changed lock (a
  security refresh) or a different Node ABI wants a new payload. The previous
  one stays active and the group stays `ready` (`payload.stale: true`) until
  the new one is verified. If the refresh fails, the previous payload keeps
  working. The installer keeps the active payload and the one before it and
  deletes older ones.
- **Bounded.** Groups install one at a time under a lock
  (a kernel `flock` on `install.lock`, released automatically if the holder
  dies; the next run also stops an npm or dpkg-deb left behind by a killed
  installer before reclaiming its files). Retries run in rounds: each
  round tries every group still missing once, so one failing group never
  holds up the others, and the lock is released while waiting (a round
  that finds it taken, say by a prune, waits and tries again without using
  an attempt). The
  entrypoint's background run (`install --keep-trying`) keeps retrying for
  about a day (15 s, 1, 5, 15 and 30 minutes, then hourly), because a router
  often starts the container before its uplink or DNS is up; verified
  `.deb` files are kept between attempts. Each attempt is capped at 30
  minutes. `t3app tools install` starts a run of three attempts in about
  75 s in the background (`--wait` runs it in place). The installer needs room for the
  payload and its downloads (for `dev`, twice the payload size; for the
  Debian groups, the pinned `.deb` sizes not already verified in the cache,
  plus their unpacked sizes) plus 256 MiB,
  and otherwise fails with a `low disk` error rather than filling the
  volume. It never deletes projects, VMs or other home data. Interrupted
  installs (`.staging-*`) are removed on the next run.
- **Deselecting** a group removes its shims at the next start but keeps its
  payload, so selecting it again needs no download. `t3app tools prune`
  deletes payloads that no selected group uses, and any kept `.deb`
  downloads. Switching to `none` therefore frees no space until you run
  `t3app tools prune` (in a T3 terminal or through `/container/shell`); prune touches only
  `/data/.local/share/t3code-tools`.

`t3app tools status --json` reports `payload.desired`, `payload.active`,
`stale`, `installed`, the verified `activeVersions` and the last installer
result with its error. The installer log is
`/data/.local/share/t3code-tools/install.log`. `t3app tools install`
retries now, including while the background installer waits; otherwise the
next start retries a group that ran out of attempts. If an install is
already running, it says so and starts nothing.
`t3app tools help` is the command reference (commands, selection syntax,
files, exit codes). `install`, `prune` and `init` run as the home's owner:
started as root (`/container/shell user=root`, `docker exec -u 0`), they
re-execute as `node` with `setpriv`, so no payload file becomes root-owned.

The `dev` payload is about 149 MiB on amd64 (TypeScript 7.1.2, CSpell 10.7.0,
markdownlint-cli2 0.25.0, Biome 2.6.12). Maintainers refresh the pins with
`make dev-lock` after editing `lib/groups/dev/package.json`.

#### Debian-package payloads

`capture` is too big to bake into every image (about 157 MB more on disk and
42 MB more to pull on every image update, measured on amd64), so it is a
payload too. `vpn` and `routing` are smaller, but use the same machinery
rather than adding 13 MB to every image pull for routers that never select
them ([write-up](docs/research/2026-11-tool-group-payloads/vpn-routing-payloads.md)). `labs`
took 565 MiB of QEMU and firmware out of every image
([write-up](docs/research/2026-11-tool-group-payloads/labs-qemu-payload.md)). Each installs as
the app user with no root at runtime:

- **Pinned at image build.** The Dockerfile runs `lib/deb-lock.ts` after
  the last apt layer. It asks apt for the group's dependency closure that the
  image does not already have, and records each package's version,
  architecture, size and SHA256 from the apt indexes. apt has already checked
  those indexes against Debian's signing keys, or ZeroTier's scoped release
  key for `zerotier-one`. The lock is
  `/usr/local/lib/t3app/groups/<group>/debs.lock.json` (also in the build
  inventory as `<group>-debs.lock.json`). Every image rebuild picks up Debian
  security updates, and a changed lock is a new payload id, which refreshes
  as described above. An unchanged lock keeps the same id, so nothing is
  downloaded again.
- **Verified before extraction.** Each `.deb` is downloaded from
  `deb.debian.org` (https first), or `download.zerotier.com` for ZeroTier,
  and must match its pinned size and SHA256.
  A download is cut off as soon as it exceeds the pinned size.
  Its control fields must also name the pinned package, version and
  architecture. Only then is it unpacked with `dpkg-deb -x`. Maintainer
  scripts never run. If a superseded Debian version has left the mirror, it is
  fetched from `snapshot.debian.org` and checked the same way. Verified
  downloads survive an interrupted install in `groups/<group>/.cache-debs`,
  so a slow link resumes rather than starting over. They are removed once
  the payload is ready. ZeroTier's packages are not archived by Debian;
  if its repository removes a pinned version, rebuild the image to record
  the available version.
- **No global library path, no `/usr` overlay.** Each command gets a small
  wrapper in the payload's `bin/` that sets `LD_LIBRARY_PATH` to the
  payload's own library directory for that process and its children only,
  then runs the real binary from the payload. The payload holds only
  packages the image lacks, so it does not replace the image's copies. If
  apt would upgrade one of a group's root packages (for `capture`: `tcpdump`,
  `tshark`, `wireshark-common` or `nfdump`) already in the image, lock
  generation fails: update that image package before rebuilding. An older tool answering `--version` is not proof
  that its security update was applied. For other image dependencies, the
  lock records proposed upgrades under `imageUpgrades` and the build log
  warns, but the package is not extracted. Version probes and smoke tests
  catch a tool that cannot load at all, but they do not cover every
  operation, so a payload can be activated and still fail later for want of
  a newer image library. If `imageUpgrades` lists a library the tools use,
  rebuild the image.
  Wireshark finds its data files and plugins relative to the binary, so
  `tshark` decodes with its full dissector set, RADIUS dictionaries and
  plugins from the payload; nmap finds its NSE scripts and service names the
  same way. BIRD takes its config and socket paths as arguments
  (`bird -c … -s …`, `birdc -s …`); the image has no `/etc/bird` or
  `/run/bird`. strongSwan only knows compiled-in paths
  (`/etc/strongswan.conf`, `/usr/lib/ipsec/plugins`), so the wrappers of
  `pki`, `swanctl` and `pt-tls-client` default `STRONGSWAN_CONF` and
  `SWANCTL_DIR` to the payload's copies (set either yourself to use your own
  config; put it outside the payload, which a refresh replaces) and
  `LD_PRELOAD` the payload's plugins by file name. Only plugins that
  load against libstrongswan alone are preloaded (the crypto, encoding and
  credential ones; checked at install time and recorded in the manifest
  under `deb.wired`); strongSwan finds a preloaded plugin by symbol before
  it searches its plugin directory. Like a stock Debian install, `pki` and
  `swanctl` still print `failed to load` lines for plugins Debian builds
  elsewhere or that need charon. `arp-scan` only looks for its vendor files
  in the current directory and at compiled-in paths, so its wrapper passes
  the payload's `--ouifile` and `--macfile` first; your own options come
  later and win. Debian's QEMU looks for its BIOS, option ROMs and keymaps
  only in directories compiled into it (`/usr/share/qemu`,
  `/usr/share/seabios`, `/usr/lib/ipxe/qemu`), so the wrappers of the
  `qemu-system-*` emulators pass the payload's copies with `-L` first (QEMU
  searches `-L` dirs in order, so a `-L` of your own comes after them) and
  default `QEMU_MODULE_DIR` to the payload's module directory (display, USB
  and virtio-gpu modules). quickchr finds the ARM64 UEFI images by asking
  that QEMU for its data dirs (`qemu-system-aarch64 -L help`, shipped in
  [quickchr 0.5.6](https://github.com/tikoci/quickchr/releases/tag/v0.5.6),
  available on `@next`). Images built with older quickchr need rebuilding
  to gain ARM64 guest support with this payload. A group
  can also prune files it never uses after extraction: `labs` drops the
  secure-boot AAVMF variants (four 64 MiB images) and keeps the pair quickchr
  boots (`AAVMF_CODE.fd`, `AAVMF_VARS.fd`). The prune list is part of the
  payload id and recorded in the manifest under `deb.pruned`. A payload
  command never shadows a command of the
  same name in the image, including one the image gains later. A required
  command that the image already provides (`quickchr` in `/opt/bun/bin`) is
  checked and used from the image.
- **Stale native payloads are checked.** While a refresh is pending after an
  image update, the previous payload stays linked only if every required
  command it still provides passes its version probe against the new image.
  Commands now provided by the image use the image copy instead.

Measured on amd64 (habitat C, Debian trixie, Wireshark 4.4.19, tcpdump
4.99.5, nfdump 1.7.5): 42 packages, 30.5 MiB to download, 152 MiB unpacked,
about 5 s to install on a fast link (computed: about 4.3 minutes at 1 Mbit/s). Wrapper
overhead is about 1 ms per command. On arm64 the same code installed and
passed the decoding, capture-file and NetFlow checks under QEMU user-mode
emulation on an amd64 host. That is not native hardware, and interface
listing and the live-capture refusal could not be tested there. See the
[spike write-up](docs/research/2026-11-tool-group-payloads/capture-native-bundle.md).

Measured on amd64 for the other two (same image): `vpn` is 14 packages, 3.5
MiB to download and 11.4 MiB on disk; `routing` is 21 packages, 8.3 MiB and
32.5 MiB. `labs` is 32 packages, 32.7 MiB to download, 564 MiB unpacked and
309 MiB on disk after pruning 256 MiB of firmware, about 6 s to install on a
fast link (computed: about 4.6 minutes at 1 Mbit/s). Removing QEMU from the
image also moved a few libraries it used to supply into the `capture` and
`vpn` closures, so homes with those payloads download them once more after
that image update.

Installing `capture` grants no capture privileges. Offline decoding
(`tshark -r`, `tcpdump -r`, `capinfos`, `editcap`, `mergecap`, `text2pcap`),
`dumpcap -D` (listing interfaces) and an `nfcapd` NetFlow collector on a port
of 1024 or above (tested with NetFlow v5) all work as the unprivileged app
user. Live capture with `tcpdump -i`/`dumpcap -i` needs `CAP_NET_RAW` and is
refused without it. Without privileges, save a capture on the router
(`/tool/sniffer` with `file-name=`) and copy the file over, or point
`/ip/traffic-flow` at `nfcapd`. A live TZSP stream from `/tool/sniffer`
needs no privileges either: `tshark -i udpdump -o
extcap.udpdump.port:37008 -o extcap.udpdump.payload:tzsp`, started through
the `tshark` wrapper, decoded one as `node` on RouterOS 7.25.3.

`vpn` and `routing` grant nothing either. Without privileges, the strongSwan
`pki` CA and certificate workflow (the same certificates RouterOS IKEv2
imports), WireGuard and OpenVPN keys, `ike-scan --sport=0`, a BIRD BGP
session on ports of 1024 or above (two BIRDs exchanged a prefix over eBGP on
loopback), and nmap connect scans all work. The rest is in
[Privileges by tool](#privileges-by-tool), including the PPP peers and
`lldpd`, which moved to a Linux guest you provision under `labs`.

#### Changing groups on RouterOS

Use `/app/set environment=`. Never reapply or edit the YAML to change
groups. On 7.25.1 and 7.26beta5, assigning `yaml=` recreates the app's
volumes, which wipes the home, and leaves the app disabled
([lab results](docs/research/2026-11-app-set-environment/README.md)).
`environment=` restarts the container and keeps its volumes. The setting
survives `/app/update` and reboots.

`environment=` replaces the **whole** environment list. The YAML's
`environment:` block is only the initial value, and it does not come back as
a default. A single-key set like `environment="t3code:T3APP_TOOL_GROUPS=vpn"`
silently drops every other key. Every setting the app needs is therefore also
an image `ENV` default, so a dropped key falls back to the same value. Keys
you added yourself, such as API keys or `PUBLIC_URL`, are not.

To replace only the group key and keep the rest, run this script from the
RouterOS terminal (or paste it into a `/system/script`). Change `val`:

```routeros
:local app "t3code"; :local key "t3code:T3APP_TOOL_GROUPS="; :local val "capture labs"
:local keep ({}); :foreach e in=[/app/get $app environment] do={ :if ([:find $e $key] != 0) do={ :set keep ($keep, $e) } }
/app/set $app environment=($keep, ($key . $val))
```

Check the result with `:put [/app/get t3code environment]`, then run
`t3app tools status` in the container. Running the script again with
another value replaces the key; it does not add a duplicate. Tested on a
CHR 7.25.1 app named `t3code` with service `t3code`: the other key was kept,
the container restarted, and the volume's contents survived.

#### Network tool assignment

Every network package from the
[2026-11-05 research](docs/research/2026-11-agent-tools/routeros-protocol-map.md) is
assigned here. `t3app tools groups` prints the same table as JSON.

| Where | Packages |
|---|---|
| core (in the image) | `iproute2`, `iputils-ping`, `bind9-dnsutils`, `netcat-openbsd`, `socat`, `traceroute`, `mtr-tiny`, `iperf3`, `ethtool`, `whois`, `snmp`, `freeradius-utils`, `mosquitto-clients` |
| `capture` | `tcpdump`, `tshark`, `wireshark-common`, `nfdump` |
| `vpn` | `wireguard-tools`, `strongswan-swanctl`, `strongswan-pki`, `strongswan-charon`, `openvpn`, `ike-scan`, `zerotier-one` (ZeroTier's repository) |
| `routing` | `bird2`, `ndisc6`, `arping`, `arp-scan`, `nftables`, `conntrack`, `nmap` |
| A Linux guest you boot under `labs` and provision yourself (not shipped) | FRR, keepalived, a FreeRADIUS server, `lldpd` (needs root and a `_lldpd` user), and the PPP-based peers `sstp-client`, `ppp`, `xl2tpd`, `pppoe` (they need root and `/usr/sbin/pppd`) |
| not shipped | `pptp-linux` (legacy), `smbclient` (large Samba dependencies), `snmptrapd` (port 162 needs bind privilege; use a uvx `pysnmp` receiver), `eapoltest` and `ntpsec-ntpdate` (on request) |

Core gets only small user-space clients. With dependencies, their image
layer measured 29.3 MB uncompressed on amd64. The largest are `snmp` (9 MiB
with libsnmp and `pci.ids`) and `bind9-dnsutils` (6 MiB), per the apt
estimates in the [cost data](docs/research/2026-11-agent-tools/network-package-costs-amd64.json).
Ordinary client use needs no privileges, with two exceptions worth knowing:
`ping` relies on ICMP echo sockets being allowed (`net.ipv4.ping_group_range`)
and `mtr` on a `cap_net_raw` file capability; see
[Privileges by tool](#privileges-by-tool). centrs already covers MikroTik
btest, MNDP and MAC-Telnet; it has no RoMON.

`routing` is its own group rather than part of `labs`. `labs` is about
310 MiB of QEMU and firmware (a 33 MiB download) with one readiness
contract: quickchr can boot a CHR. The routing peers are a few MiB, and they are most useful without
QEMU, peering with the host router from a privileged container. Folding
them into `labs` would make a small router download QEMU to get `bird`. It
would also mix tools that need `CAP_NET_RAW`/`CAP_NET_ADMIN` into a group
whose default mode (TCG, user networking) needs no privileges. `nftables` and `conntrack` join `routing` for the
same reason: they are Linux router tools that need `CAP_NET_ADMIN`.

#### Group status and open work

`dev`, `capture`, `labs`, `vpn` and `routing` install as persistent
payloads under `/data` in the background, after T3 starts, and reuse
compatible payloads across image replacements (write-ups:
[capture](docs/research/2026-11-tool-group-payloads/capture-native-bundle.md),
[vpn and routing](docs/research/2026-11-tool-group-payloads/vpn-routing-payloads.md),
[labs](docs/research/2026-11-tool-group-payloads/labs-qemu-payload.md)). The image default
selects all five by name. `browser` is not a group (its libraries stay in
core, and T3's browser setup is unchanged), and provider CLIs are not a
group either: they have their own selector,
[`T3APP_PROVIDERS`](#providers-t3app_providers). The labs matrix (native
ARM64 hosts, nested RouterOS, transfer, snapshots and cleanup) is still
open; see the [final-slice notes](docs/notes/2026-11-07-final-tooling-slice.md).
RouterOS privileges and devices are
[issue #7](https://github.com/tikoci/app-t3code/issues/7), and automatic
upstream-release and security delivery is
[issue #6](https://github.com/tikoci/app-t3code/issues/6). The
[Roadmap issue](https://github.com/tikoci/app-t3code/issues/30) lists all
open work.

### Bun and RouterOS tools for agents

The image includes [Bun 1.5.0](https://bun.sh/docs/installation), `bunx`, and
global installations of:

- [`@tikoci/quickchr@next` — README](https://github.com/tikoci/quickchr/blob/main/README.md): create disposable RouterOS CHR labs. QEMU for x86 and ARM64, `qemu-img`, and the firmware come with the `labs` group, not the image.
- [`@tikoci/centrs@next` — README](https://github.com/tikoci/centrs/blob/main/README.md): inspect and drive RouterOS through validated commands and structured results.

They are available to agents and login shells without a first-run install:

```sh
bun --version
quickchr --help
centrs explain '/ip/address print' --json
uv --version
```

QEMU can use software emulation inside a RouterOS container. KVM acceleration
requires an accessible `/dev/kvm` and host support; installing quickchr does
not grant it. Size lab storage and memory for both T3 and any guest routers.

Image-owned Bun packages live in `/opt/bun`; user
[`bun install --global`](https://bun.sh/docs/pm/cli/add#global) packages live
in `/data/.bun`. PATH searches `/data/.local/bin`, `/data/.bun/bin`, then
`/opt/bun/bin` before system tools. User-installed overrides persist and take
precedence after an image upgrade. Build arguments `BUN_VER`, `QUICKCHR_VER`,
and `CENTRS_VER` can select specific releases instead of the defaults.

Good upstream navigators (pingdotgg/t3code docs):

- install / requirements (`t3 serve`, providers) — install.md
- remote access (`t3 up`, `--lan`, T3 Connect relay, pairing) — remote-access.md
- background service (memory/OOM guidance, `t3 service`) — background-service.md
- telemetry opt-out — telemetry.md
- project settings / storage cleanup — project-settings.md
- FAQ (disk usage is worktree cleanup) — faq.md

The image only documents one requirement: *an installed, authenticated
provider*. There are no published CPU/RAM minimums; size from your
workload (agents + browser), not from a datasheet.

## Tags

Images track upstream **stable** T3 Code releases only — no nightlies
(CI still accepts any `T3CODE_VER` input for one-off builds):

- `ghcr.io/tikoci/app-t3code:0.1.18` — exact release
- `ghcr.io/tikoci/app-t3code:0.1`, `:0`, `:latest` — stability aliases
- `ghcr.io/tikoci/app-t3code:<version>-app.<N>` — one promoted build, never
  moved. `N` is the `ci` workflow's run number. PR and branch runs use
  numbers too, so promoted builds skip some. A re-run that rebuilds appends
  the attempt (`-app.<N>.2`). Pin this to stay on a build; `CHANGELOG.md`
  headings use the same name.
- `ghcr.io/tikoci/app-t3code:sha-<commit>` — the candidate CI pushes from
  `main`; not for deployment

Each pushed image carries its build name in the OCI label
`org.opencontainers.image.version` (and the commit in
`org.opencontainers.image.revision`), so a `sha-` candidate that never got
promoted still says which run built it.

A `main` push publishes only the candidate. Its arm64 image then runs the
container replacement test natively on a GitHub arm64 runner (amd64 already
ran it before the push), and only then does CI move the release tags onto the
same manifest, by digest. A failed arm64 run leaves `:0.1` where it was,
and a run that finishes after `main` has moved on skips promotion, so CI
never moves the tags back to an older commit's build. A `workflow_dispatch`
run, on any branch, builds and tests a candidate and stops there: it may be
for an older T3 version.

The `/app` YAML references the `:0.1`-style stability tag, and
`test/app-yaml.test.ts` fails the build if it drifts from
`package.json`'s major.minor. Bumping T3 versions = bump `T3CODE_VER`
(default in `Dockerfile` + `Makefile`), `package.json`, and the YAML
tag together.

## Developing

```sh
bun install
bun run check          # biome + tsc --noEmit + markdownlint
make lint              # check, plus hadolint/ShellCheck and actionlint (need them on PATH)
bun run test           # offline, Linux only: YAML contract, payloads, installers
make freshness         # needs network: upstream T3, Claude download contract, share link
APP_T3CODE_INTEGRATION=1 bun test test/integration/
# Build the image, then prove the tools and container-replacement persistence:
docker build -t app-t3code:test .
APP_T3CODE_DOCKER_IMAGE=app-t3code:test bun test test/container-replacement.test.ts
```

The integration test boots a real CHR per arch with
`@tikoci/quickchr@next`, drives it with `@tikoci/centrs@next`, and
asserts the web UI answers with the expected `serverVersion`:

```sh
APP_T3CODE_ROS=stable APP_T3CODE_ARCH=arm64 APP_T3CODE_INTEGRATION=1 \
  bun test test/integration/
```

The Docker replacement test removes the original container and starts a new
one with only the same home volume. Every container sets its selection
explicitly, except one that checks the image default. It installs the `dev`,
`capture`, `labs`, `vpn` and `routing` payloads under `all`, runs each Debian group's tools as
the unprivileged user ([capture](test/capture-tools.sh),
[labs](test/labs-tools.sh), [vpn](test/vpn-tools.sh),
[routing](test/routing-tools.sh)), and relinks the payloads in later
containers, including with no network, then relinks the image default
offline and checks that `none` leaves only core. Against an emulated (QEMU user-mode)
image, set `CAPTURE_TOOLS_QEMU_USER=1`, `ROUTING_TOOLS_QEMU_USER=1` and/or
`LABS_TOOLS_QEMU_USER=1` for the test; they are forwarded to the scripts,
which then skip only the checks emulation breaks (or makes too slow) before
any permission check. It checks tool discovery in
ordinary and login shells, a real T3 project record and environment identity, settings
(including the restarted server's effective preference through read-only MCP),
uncommitted worktree/project files, a user-installed Bun CLI, provider
configuration in the home, and that a user-installed `muse` in
`/data/.local/bin` wins on PATH. CI runs
this against the built x86 image before publishing, and builds both image
architectures. It does not authenticate providers or run paid model requests.

Hands-on CHR runs (install, `/app/update` with an offline `/data` backup,
commands inside the container, before/after manifests of the home) follow
[`.agents/skills/chr-app-lab`](.agents/skills/chr-app-lab/SKILL.md), and
their results are in [`docs/notes/`](docs/notes/) (dated run logs and
closeouts; topic research is in [`docs/research/`](docs/research/)). They have
confirmed that `/app/update` keeps `/data` (projects, threads, settings,
logins, tool payloads and the environment ID). Assigning `/app/set yaml=`
to an installed app does not: it wipes the app-owned volume, even for a
comment-only change.

Both helpers float on `next` on purpose: if a helper breaks, report it
to [centrs](https://github.com/tikoci/centrs/issues) /
[quickchr](https://github.com/tikoci/quickchr/issues) instead of
working around it silently. CI (`ci.yml`) lints, tests, builds both arches,
runs the replacement test on amd64 (every build) and natively on arm64
(`main` and dispatch only), then, for a push to `main`, promotes the tags
(see [Tags](#tags));
`integration.yml` runs the CHR matrix weekly and on demand (against `:0.1`),
and after each successful `main` publish (against that commit's
`:sha-<commit>` candidate, via `APP_T3CODE_IMAGE`).

The `pages.yml` workflow publishes only tracked `*.md`, `*.tikapp.yaml`, and
`*.tikappstore.yaml` files, preserving their paths and contents. Automatic
deployments run only when those files change on `main`; manual dispatch is
also available. Pages must use **GitHub Actions** as its publishing source
in the repository's **Settings → Pages**. No site generator is used.

Verified install flow on CHR 7.25 (x86, free license):

1. first-boot `deviceMode: { enable: ["container"] }` → `rose` mode
   (the guest-side `/system/device-mode/update` never completes);
2. `installPackage("container")` (`/app` 404s without the package);
3. `/disk/format <id> file-system=ext4` (7.25 has `ext4`, no `ext3`),
   then `/app/settings/set disk=<mount-point>`;
4. `api … app -X PUT -f yaml=… -f use-https=no --yes`
   (colon-style `3773:3773:web:tcp` ports parse as `firewall-redirects`);
5. `/app/set … disabled=no` (PUT leaves the app `disabled:true`);
6. poll `/app` + `/container` (`.running` is the string `"true"`) +
   `GET /.well-known/t3/environment` → `serverVersion`.

The `routeros-app-yaml`, `routeros-container`, `routeros-tikoci-centrs`,
`routeros-tikoci-quickchr-cli` and `tikoci-crossref` skills govern this
repo; `AGENTS.md` has the working notes.

## Security and changes

[SECURITY.md](SECURITY.md) covers how to report a vulnerability, the trust
boundaries (RouterOS access implies container access), the startup pairing
token in `/container/log`, and what installs at runtime.
[CHANGELOG.md](CHANGELOG.md) lists the user-visible changes in each
promoted build.

## License

MIT — see [LICENSE](LICENSE).
