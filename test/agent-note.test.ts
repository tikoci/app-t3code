// The agent note (#71): etc/t3app/agent-note.txt reaches Claude Code, Codex and
// OpenCode through /etc, and what it says matches the image.
import { afterAll, describe, expect, test } from "bun:test";
import { cpSync, mkdtempSync, readFileSync, readlinkSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { CLAUDE_PATH, CODEX_PATH, codexConfig, installAgentNote, NOTE_PATH } from "../scripts/install-agent-note.ts";

const ROOT = join(import.meta.dir, "..");
const read = (path: string) => readFileSync(join(ROOT, path), "utf8");
const note = read("etc/t3app/agent-note.txt");
const dirs: string[] = [];
afterAll(() => {
	for (const dir of dirs) rmSync(dir, { recursive: true, force: true });
});

describe("install-agent-note.ts", () => {
	test("links the note for Claude and gives Codex the same text, twice over", () => {
		const root = mkdtempSync(join(tmpdir(), "agent-note-"));
		dirs.push(root);
		cpSync(join(ROOT, "etc"), join(root, "etc"), { recursive: true });
		installAgentNote(root);
		installAgentNote(root);
		expect(readlinkSync(join(root, CLAUDE_PATH))).toBe(NOTE_PATH);
		const codex = join(root, CODEX_PATH);
		expect(Bun.TOML.parse(readFileSync(codex, "utf8"))).toEqual({ developer_instructions: note });
		expect(statSync(codex).mode & 0o044).toBe(0o044);
	});

	test("quotes survive TOML, and text that JSON and TOML escape differently is refused", () => {
		const text = 'a "quoted" \\ path\n\ttab\n';
		expect(Bun.TOML.parse(codexConfig(text))).toEqual({ developer_instructions: text });
		for (const bad of ["caf\u00e9", "\u007f", "\u0000"]) expect(() => codexConfig(bad)).toThrow("plain ASCII");
	});
});

describe("the note", () => {
	test("OpenCode's system config names it", () => {
		expect(JSON.parse(read("etc/opencode/opencode.json")).instructions).toEqual([NOTE_PATH]);
	});

	test("stays short: every session that loads it pays for it", () => {
		expect(note.length).toBeLessThan(4_500);
	});

	test("every t3app command in it exists", () => {
		const commands = new Set([...note.matchAll(/`t3app ([a-z]+(?: [a-z]+)?)/g)].map((match) => match[1] as string));
		expect(commands).toContain("status");
		const usage = Bun.spawnSync(["bun", "--no-env-file", join(ROOT, "lib/t3app.ts"), "help"]).stdout.toString();
		for (const command of commands) {
			const [area, verb] = command.split(" ") as [string, string?];
			expect(usage).toMatch(verb ? new RegExp(`^  ${area} <[^>]*\\b${verb}\\b`, "m") : new RegExp(`^  ${area}\\b`, "m"));
		}
	});

	test("the image build installs it, and a change to it alone rebuilds the image", () => {
		const dockerfile = read("Dockerfile");
		expect(dockerfile).toContain("COPY etc /etc\n");
		expect(dockerfile).toContain("--mount=type=bind,source=scripts/install-agent-note.ts,target=/tmp/install-agent-note.ts");
		expect(dockerfile).toContain("bun --no-install /tmp/install-agent-note.ts");
		// Editing the note must not rerun the network-dependent lock step.
		const lock = dockerfile.indexOf("bun /usr/local/lib/t3app/deb-lock.ts");
		expect(lock).toBeGreaterThan(-1);
		expect(dockerfile.indexOf("COPY etc /etc\n")).toBeGreaterThan(lock);
		// CI's docs-only filter skips *.md, so the note must not be one.
		const filter = read(".github/workflows/ci.yml").match(/grep -Ev '([^']+)'/)?.[1];
		expect(filter).toBeDefined();
		expect(`etc${NOTE_PATH.slice(4)}`).not.toMatch(new RegExp(filter as string));
	});
});

describe("the VM's note", () => {
	const vmNote = read("vm/agent-note.txt");

	test("is text that Codex's config accepts, and the image's note has the section build.sh adds to it", () => {
		expect(() => codexConfig(vmNote)).not.toThrow();
		expect(note).toMatch(/^## If a tool is missing[\s\S]*^## Limits/m);
	});

	test("names the adapters by the MAC prefixes the VM goes by", () => {
		const roles = Object.fromEntries([...read("vm/rootfs/usr/local/sbin/appliance-slots").matchAll(/^\t(02:54:a\d):\*\) role=(\w+)/gm)].map((m) => [m[2], m[1]]));
		expect(vmNote).toContain(`| \`${roles["nat"]}\` | Shared (NAT)`);
		expect(vmNote).toContain(`| \`${roles["user"]}\` | Port forwards`);
	});
});
