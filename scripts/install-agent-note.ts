// Image build only (Dockerfile, as root): hand the agent note (#71) to the
// provider CLIs through their system-wide files in /etc, never through files
// in the user's home. etc/t3app/agent-note.txt is the one source.
//
//   bun install-agent-note.ts [--root <dir>]
//
// - Claude Code reads /etc/claude-code/CLAUDE.md (managed memory) beside the
//   user's own CLAUDE.md: a link to the note.
// - Codex has no such file. /etc/codex/config.toml holds defaults, so the
//   note goes in as `developer_instructions`. ~/.codex/AGENTS.md still loads,
//   and a user who sets developer_instructions themselves replaces ours.
//   Not managed_config.toml: that one would replace theirs.
// - OpenCode's etc/opencode/opencode.json names the note's path itself.
import { mkdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

export const NOTE_PATH = "/etc/t3app/agent-note.txt";
export const CLAUDE_PATH = "/etc/claude-code/CLAUDE.md";
export const CODEX_PATH = "/etc/codex/config.toml";

/** Codex's system config with the note. A JSON string is a valid TOML basic string for plain ASCII text. */
export function codexConfig(note: string): string {
	if (!/^[\t\n\x20-\x7e]*$/.test(note)) throw new Error("agent note: plain ASCII text only");
	return `# Written at image build from ${NOTE_PATH} (app-t3code #71).\n# Defaults only: ~/.codex/config.toml wins.\ndeveloper_instructions = ${JSON.stringify(note)}\n`;
}

export function installAgentNote(root = "/"): void {
	const note = readFileSync(join(root, NOTE_PATH), "utf8");
	const claude = join(root, CLAUDE_PATH);
	const codex = join(root, CODEX_PATH);
	const config = codexConfig(note);
	for (const path of [claude, codex]) mkdirSync(dirname(path), { recursive: true });
	rmSync(claude, { force: true });
	symlinkSync(NOTE_PATH, claude);
	writeFileSync(codex, config, { mode: 0o644 });
}

if (import.meta.main) {
	const [flag, root, ...rest] = process.argv.slice(2);
	if ((flag !== undefined && (flag !== "--root" || !root)) || rest.length) {
		process.stderr.write("usage: bun install-agent-note.ts [--root <dir>]\n");
		process.exit(2);
	}
	installAgentNote(root);
}
