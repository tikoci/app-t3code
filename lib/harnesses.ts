// Our view of T3 Code's harness (provider driver) catalog: one entry per
// driver in upstream `BUILT_IN_DRIVERS`
// (apps/server/src/provider/builtInDrivers.ts), keyed by its export name.
// `bun scripts/freshness.ts pinned` fails when the pinned T3 release's list
// differs from these keys, so a T3 bump that adds, renames or drops a driver
// cannot land without someone deciding how this image delivers it.
// lib/providers.ts (T3APP_PROVIDERS, issue #13) installs from this list.

/**
 * How a provider's runtime reaches the container.
 * - npm: `npm install -g` into the home (NPM_CONFIG_PREFIX=/data/.local), so
 *   T3's Update recognizes it as an npm install and updates it there.
 * - script: the vendor's own installer, which installs into the home. Trust
 *   decision (owner, 2026-11-09): the vendor's HTTPS endpoint, exactly as
 *   their documented `curl | bash` and T3's own /welcome install; nothing is
 *   pinned, so the vendor's updater keeps working. Muse's script verifies its
 *   launcher when the server sends a digest.
 * - command: an installer this image ships (bin/install-claude-code).
 * - t3: T3 provides it: a library inside T3 (the Cursor SDK) or a runtime T3
 *   downloads into /data/.t3/tools from its own settings (Antigravity).
 */
export type Install =
	| { kind: "npm"; package: string; flags?: readonly string[] }
	| { kind: "script"; url: string; env?: Readonly<Record<string, string>> }
	| { kind: "command"; argv: readonly string[] }
	| { kind: "t3" };

export interface Harness {
	/** The T3APP_PROVIDERS token; only the providers T3 features in its Add provider list have one. */
	token?: string;
	/** The name T3's UI shows. */
	label: string;
	/** The CLI T3 looks for on PATH (absent when T3 provides the runtime itself). */
	cli?: string;
	install?: Install;
	/** Installed size in /data (amd64, measured 2026-11-09); the installer wants twice this free, plus a reserve. */
	approxMiB?: number;
	note?: string;
}

export const HARNESSES: Readonly<Record<string, Harness>> = {
	CodexDriver: {
		token: "codex",
		label: "Codex",
		cli: "codex",
		install: { kind: "npm", package: "@openai/codex" },
		approxMiB: 437,
		note: "T3's Continue with ChatGPT also downloads its own managed Codex into /data/.t3/tools/codex",
	},
	ClaudeDriver: { token: "claude", label: "Claude", cli: "claude", install: { kind: "command", argv: ["install-claude-code"] }, approxMiB: 280, note: "stable channel; Claude's own updater owns it afterwards" },
	// T3 0.1.14+ shows the Cursor driver as Grok Build; its provider ID is still `cursor`.
	CursorDriver: { token: "cursor", label: "Grok Build", install: { kind: "t3" }, note: "the Cursor SDK ships inside T3; sign in from Settings → Providers → Grok Build" },
	FxDriver: { label: "fx", note: "last in T3's Add provider list; not installed by this image" },
	OpenCodeDriver: { token: "opencode", label: "OpenCode", cli: "opencode", install: { kind: "npm", package: "opencode-ai" }, approxMiB: 409 },
	CopilotDriver: {
		token: "copilot",
		label: "GitHub Copilot",
		cli: "copilot",
		install: { kind: "npm", package: "@github/copilot" },
		// 247 in the npm package, 381 that the CLI unpacks into ~/.cache/copilot on its first run (2027-01-01).
		approxMiB: 628,
		note: "off in T3 until you enable it in Settings → Providers; a gh login also signs it in",
	},
	AntigravityDriver: {
		token: "antigravity",
		label: "Antigravity",
		install: { kind: "t3" },
		note: "T3 downloads its runtime into /data/.t3/tools/antigravity-acp when you install it from Settings → Providers",
	},
	KiroDriver: { label: "Kiro", note: "last in T3's Add provider list; not installed by this image" },
	PiDriver: { token: "pi", label: "Pi", cli: "pi", install: { kind: "npm", package: "@earendil-works/pi-coding-agent", flags: ["--ignore-scripts"] }, approxMiB: 152 },
	MuseDriver: {
		token: "muse",
		label: "Muse Code",
		cli: "muse",
		install: { kind: "script", url: "https://dev.meta.ai/install.sh", env: { MUSE_NO_MODIFY_PATH: "1" } },
		approxMiB: 396,
	},
	AcpRegistryDriver: { label: "ACP Registry", note: "its own search in T3's Add provider; each ACP agent is user-installed" },
};
