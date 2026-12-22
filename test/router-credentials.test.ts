import { afterEach, beforeEach, expect, spyOn, test } from "bun:test";
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { buildHostCdbStatus, formatHostCdbStatus, initHostCdb } from "../lib/router-credentials.ts";

let home: string;
let cdb: string;
let env: NodeJS.ProcessEnv;
let command: string[];

beforeEach(() => {
	home = mkdtempSync(join(tmpdir(), "t3app-centrs-"));
	cdb = join(home, ".config", "tikoci", "winbox.cdb");
	const key = join(home, "key");
	writeFileSync(key, "dummy key\n");
	env = { HOME: home, T3APP_ROUTEROS_HOST: "172.18.0.1", CENTRS_CDB_PASSWORD_FILE: key };
	const cli = join(home, "centrs.ts");
	writeFileSync(
		cli,
		`import { existsSync, readFileSync, writeFileSync } from "node:fs";
if (process.env.TEST_CENTRS_CWD) writeFileSync(process.env.TEST_CENTRS_CWD, process.cwd());
const args = process.argv.slice(2);
const path = args[args.indexOf("--cdb-file") + 1];
function fail(code) {
  console.error(JSON.stringify({ error: { code, message: "dummy key" } }));
  process.exit(1);
}
if (process.env.TEST_CENTRS_HANG) {
  process.on("SIGTERM", () => {});
  Bun.sleepSync(20_000);
}
if (args[0] === "settings") {
  console.log(process.env.TEST_CENTRS_GARBAGE ?? JSON.stringify({ data: { value: process.env.CENTRS_CDB_FILE ?? process.env.TEST_CENTRS_CONFIG_CDB ?? null } }));
} else if (args[1] === "init") {
  if (!args.includes("--encrypt") || !args.includes("--cdb-password-file")) process.exit(2);
  writeFileSync(path, "unseeded");
} else if (args[1] === "add") {
  if (process.env.TEST_CENTRS_FAIL) fail("cdb/password-unavailable");
  writeFileSync(path, JSON.stringify(args));
  if (process.env.TEST_CENTRS_CONCURRENT_CDB) writeFileSync(process.env.TEST_CENTRS_CONCURRENT_CDB, "operator CDB");
} else if (args[1] === "show") {
  const keyFile = process.env.CENTRS_CDB_PASSWORD_FILE;
  if (!keyFile && readFileSync(path, "utf8") !== "open CDB") fail("cdb/password-required");
  if (keyFile && !existsSync(keyFile)) fail("cdb/password-unavailable");
  if (process.env.TEST_CENTRS_WRONG_KEY) fail("cdb/decrypt-failed");
  if (process.env.TEST_CENTRS_LOOKUP) fail(process.env.TEST_CENTRS_LOOKUP);
} else {
  process.exit(2);
}
`,
	);
	command = [process.execPath, "--no-env-file", cli];
});

afterEach(() => rmSync(home, { recursive: true, force: true }));

test("standalone containers and user-owned CDB locations are skipped", () => {
	expect(initHostCdb({ ...env, T3APP_ROUTEROS_HOST: "[networkRouterIP]" }, command)).toBe(true);
	expect(initHostCdb({ ...env, CENTRS_CDB_FILE: join(home, "custom.cdb") }, command)).toBe(true);
	expect(initHostCdb({ ...env, CENTRS_CDB_PASSWORD: "" }, command)).toBe(true);
	const config = join(home, "xdg", "tikoci", "centrs.env");
	mkdirSync(dirname(config), { recursive: true });
	writeFileSync(config, "CENTRS_CDB_FILE=custom.cdb\n");
	expect(
		initHostCdb({ ...env, XDG_CONFIG_HOME: join(home, "xdg"), TEST_CENTRS_CONFIG_CDB: "custom.cdb", CENTRS_CDB_PASSWORD_FILE: "" }, command),
	).toBe(true);
	expect(existsSync(cdb)).toBe(false);
	writeFileSync(config, "CENTRS_PORT=80\n");
	expect(initHostCdb({ ...env, XDG_CONFIG_HOME: join(home, "xdg") }, command)).toBe(true);
	expect(existsSync(cdb)).toBe(true);
});

test("only an enabled Centrs skip flag bypasses the settings file's CDB path", () => {
	const config = join(dirname(cdb), "centrs.env");
	const custom = join(home, "custom.cdb");
	mkdirSync(dirname(config), { recursive: true });
	writeFileSync(config, `CENTRS_CDB_FILE=${custom}\n`);
	const configured = { ...env, TEST_CENTRS_CONFIG_CDB: custom };
	for (const value of ["", "0", "false", "no", "off", "invalid"]) {
		expect(initHostCdb({ ...configured, CENTRS_SKIP_ENV_FILE: value }, command), value).toBe(true);
		expect(existsSync(cdb), value).toBe(false);
	}
	expect(initHostCdb({ ...configured, CENTRS_SKIP_ENV_FILE: "yes", CENTRS_CDB_FILE: custom }, command)).toBe(true);
	expect(existsSync(cdb)).toBe(false);
	for (const value of ["1", "true", " YeS ", "on"]) {
		expect(initHostCdb({ ...configured, CENTRS_SKIP_ENV_FILE: value }, command), value).toBe(true);
		expect(existsSync(cdb), value).toBe(true);
		rmSync(cdb);
	}
	expect(existsSync(custom)).toBe(false);
});

test("the bootstrap uses only the host record and adds admin only for an opted-in lab", () => {
	expect(initHostCdb(env, command)).toBe(true);
	const seeded = readFileSync(cdb, "utf8");
	const args = JSON.parse(seeded);
	expect(args.slice(0, 5)).toEqual(["devices", "add", "172.18.0.1", "--group", "host"]);
	expect(args).not.toContain("--user");
	expect(args).not.toContain("__default__");
	expect(initHostCdb({ ...env, T3APP_ROUTEROS_HOST: "172.18.1.1", T3APP_ROUTEROS_LAB_ADMIN: "yes" }, command)).toBe(true);
	expect(readFileSync(cdb, "utf8")).toBe(seeded);
	rmSync(cdb);
	expect(initHostCdb({ ...env, T3APP_ROUTEROS_LAB_ADMIN: "yes" }, command)).toBe(true);
	expect(JSON.parse(readFileSync(cdb, "utf8"))).toContain("admin");
});

test("a failed seed leaves no partial CDB and the next start can retry", () => {
	const log = spyOn(console, "error").mockImplementation(() => {});
	try {
		expect(initHostCdb({ ...env, TEST_CENTRS_FAIL: "yes" }, command)).toBe(false);
		expect(readdirSync(dirname(cdb))).toEqual([]);
		expect(log).toHaveBeenCalledWith("t3app: RouterOS CDB: centrs devices add failed (cdb/password-unavailable)");
	} finally {
		log.mockRestore();
	}
	expect(initHostCdb(env, command)).toBe(true);
	expect(existsSync(cdb)).toBe(true);
});

test("a centrs call that outlasts its limit is named as a timeout, and the next start seeds", () => {
	const log = spyOn(console, "error").mockImplementation(() => {});
	try {
		expect(initHostCdb({ ...env, TEST_CENTRS_HANG: "yes" }, command, 500)).toBe(false);
		expect(readdirSync(dirname(cdb))).toEqual([]);
		expect(log).toHaveBeenCalledWith("t3app: RouterOS CDB: centrs devices init timed out after 0.5 s");
	} finally {
		log.mockRestore();
	}
	expect(initHostCdb(env, command)).toBe(true);
	expect(existsSync(cdb)).toBe(true);
});

test("status names the host and whether its address book exists, without needing centrs", () => {
	const uid = 1000; // Root's home is always /data, and the suite may run as root.
	const missing = buildHostCdbStatus(env, uid, ["/nonexistent/centrs"]);
	expect(missing).toEqual({ host: "172.18.0.1", addressBook: cdb, exists: false, seedSkippedBy: null });
	expect(formatHostCdbStatus(missing)).toContain("missing");
	expect(initHostCdb(env, command)).toBe(true);
	expect(formatHostCdbStatus(buildHostCdbStatus(env, uid))).toEndWith(`${cdb}: present`);
	const standalone = buildHostCdbStatus({ ...env, T3APP_ROUTEROS_HOST: "[networkRouterIP]" }, uid);
	expect(standalone.host).toBeNull();
	expect(formatHostCdbStatus(standalone)).toContain("not on RouterOS");
});

test("status reports the operator's own address book, and that startup does not seed it", () => {
	const uid = 1000;
	expect(initHostCdb(env, command)).toBe(true); // A default book centrs no longer uses.
	const custom = join(home, "custom.cdb");
	const byFile = buildHostCdbStatus({ ...env, CENTRS_CDB_FILE: custom }, uid);
	expect(byFile).toMatchObject({ addressBook: custom, exists: false, seedSkippedBy: "CENTRS_CDB_FILE" });
	expect(formatHostCdbStatus(byFile)).toEndWith(`${custom}: missing; CENTRS_CDB_FILE is set, so startup does not add the host`);
	const byPassword = buildHostCdbStatus({ ...env, CENTRS_CDB_PASSWORD: "" }, uid);
	expect(byPassword).toMatchObject({ addressBook: cdb, exists: true, seedSkippedBy: "CENTRS_CDB_PASSWORD" });
	expect(formatHostCdbStatus(byPassword)).toContain("present; CENTRS_CDB_PASSWORD is set");
});

test("centrs starts in the home, where a relative key path resolves, but not for a root status", () => {
	const cwd = join(home, "cwd");
	const config = join(home, "xdg", "tikoci", "centrs.env");
	mkdirSync(dirname(config), { recursive: true });
	writeFileSync(config, "CENTRS_PORT=80\n");
	const traced = { ...env, XDG_CONFIG_HOME: join(home, "xdg"), TEST_CENTRS_CWD: cwd };
	expect(initHostCdb(traced, command)).toBe(true);
	expect(readFileSync(cwd, "utf8")).toBe(realpathSync(home));
	buildHostCdbStatus(traced, 0, command);
	expect(readFileSync(cwd, "utf8")).toBe("/");
});

test("status follows a path in the centrs settings file, and says when it cannot read it", () => {
	const uid = 1000;
	expect(initHostCdb(env, command)).toBe(true); // A default book centrs no longer uses.
	const custom = join(home, "custom.cdb");
	const config = join(home, "xdg", "tikoci", "centrs.env");
	mkdirSync(dirname(config), { recursive: true });
	writeFileSync(config, `CENTRS_CDB_FILE=${custom}\n`);
	const configured = { ...env, XDG_CONFIG_HOME: join(home, "xdg"), TEST_CENTRS_CONFIG_CDB: custom };
	expect(buildHostCdbStatus(configured, uid, command)).toEqual({ host: "172.18.0.1", addressBook: custom, exists: false, seedSkippedBy: "CENTRS_CDB_FILE" });
	expect(buildHostCdbStatus({ ...configured, CENTRS_SKIP_ENV_FILE: "yes" }, uid, command)).toMatchObject({ addressBook: cdb, exists: true, seedSkippedBy: null });
	const hung = buildHostCdbStatus({ ...configured, TEST_CENTRS_HANG: "yes" }, uid, command, 500);
	expect(hung).toMatchObject({ addressBook: null, exists: false, error: "centrs settings get timed out after 0.5 s" });
	expect(formatHostCdbStatus(hung)).toContain("unknown: centrs settings get timed out");
	for (const answer of ["sekrit", "{}", '{"data":{}}', '{"data":{"value":7}}']) {
		const odd = buildHostCdbStatus({ ...configured, TEST_CENTRS_GARBAGE: answer }, uid, command);
		expect(odd, answer).toMatchObject({ addressBook: null, error: "centrs settings get gave an unexpected answer" });
	}
	// centrs reads an empty CENTRS_CDB_FILE as unset, so the settings file still counts.
	const empty = { ...configured, CENTRS_CDB_FILE: "" };
	expect(buildHostCdbStatus(empty, uid, command)).toMatchObject({ addressBook: custom, seedSkippedBy: "CENTRS_CDB_FILE" });
	rmSync(cdb);
	expect(initHostCdb(empty, command)).toBe(true);
	expect(existsSync(cdb)).toBe(false);
	expect(buildHostCdbStatus(configured, uid, ["/nonexistent/centrs"]).addressBook).toBeNull();
});

test("a missing key blocks seeding and a lost or wrong key leaves an existing CDB intact", () => {
	const log = spyOn(console, "error").mockImplementation(() => {});
	const missing = { ...env, CENTRS_CDB_PASSWORD_FILE: join(home, "missing") };
	try {
		expect(initHostCdb(missing, command)).toBe(false);
		expect(log).toHaveBeenCalledWith("t3app: RouterOS CDB: provide the app key file via CENTRS_CDB_PASSWORD_FILE");
		expect(existsSync(cdb)).toBe(false);
		expect(initHostCdb(env, command)).toBe(true);
		const before = readFileSync(cdb, "utf8");
		expect(initHostCdb(missing, command)).toBe(false);
		expect(log).toHaveBeenCalledWith("t3app: RouterOS CDB: centrs devices show failed (cdb/password-unavailable)");
		expect(initHostCdb({ ...env, TEST_CENTRS_WRONG_KEY: "yes" }, command)).toBe(false);
		expect(log).toHaveBeenCalledWith("t3app: RouterOS CDB: centrs devices show failed (cdb/decrypt-failed)");
		for (const keyFile of [undefined, ""]) {
			expect(initHostCdb({ ...env, CENTRS_CDB_PASSWORD_FILE: keyFile }, command)).toBe(false);
			expect(log).toHaveBeenLastCalledWith("t3app: RouterOS CDB: centrs devices show failed (cdb/password-required)");
		}
		expect(readFileSync(cdb, "utf8")).toBe(before);
	} finally {
		log.mockRestore();
	}
});

test("an existing open CDB remains usable without a key file", () => {
	mkdirSync(dirname(cdb), { recursive: true });
	writeFileSync(cdb, "open CDB");
	expect(initHostCdb({ ...env, CENTRS_CDB_PASSWORD_FILE: undefined }, command)).toBe(true);
	expect(readFileSync(cdb, "utf8")).toBe("open CDB");
});

test("a later start clears abandoned staging and preserves a dangling CDB link", () => {
	const abandoned = join(dirname(cdb), ".t3app-cdb-ABC123");
	mkdirSync(abandoned, { recursive: true });
	writeFileSync(join(abandoned, "winbox.cdb"), "abandoned");
	const missing = join(home, "missing.cdb");
	symlinkSync(missing, cdb);
	const log = spyOn(console, "error").mockImplementation(() => {});
	try {
		expect(initHostCdb(env, command)).toBe(false);
		expect(log).toHaveBeenCalledWith("t3app: RouterOS CDB: winbox.cdb symlink points to a missing file");
	} finally {
		log.mockRestore();
	}
	expect(lstatSync(cdb).isSymbolicLink()).toBe(true);
	expect(existsSync(missing)).toBe(false);
	expect(existsSync(abandoned)).toBe(false);
});

test("an existing symlink is checked through Centrs and its target is preserved", () => {
	mkdirSync(dirname(cdb), { recursive: true });
	const target = join(home, "existing.cdb");
	writeFileSync(target, "encrypted CDB");
	symlinkSync(target, cdb);
	const log = spyOn(console, "error").mockImplementation(() => {});
	try {
		expect(initHostCdb({ ...env, CENTRS_CDB_PASSWORD_FILE: undefined }, command)).toBe(false);
		expect(log).toHaveBeenCalledWith("t3app: RouterOS CDB: centrs devices show failed (cdb/password-required)");
		expect(initHostCdb(env, command)).toBe(true);
	} finally {
		log.mockRestore();
	}
	expect(lstatSync(cdb).isSymbolicLink()).toBe(true);
	expect(readFileSync(target, "utf8")).toBe("encrypted CDB");
});

test("a directory is reported without being treated as an address book", () => {
	mkdirSync(cdb, { recursive: true });
	const log = spyOn(console, "error").mockImplementation(() => {});
	try {
		expect(initHostCdb(env, command)).toBe(false);
		expect(log).toHaveBeenCalledWith("t3app: RouterOS CDB: winbox.cdb must point to a regular file");
	} finally {
		log.mockRestore();
	}
	expect(lstatSync(cdb).isDirectory()).toBe(true);
});

test("the seed preserves a CDB created by another writer, and names a missing host record then and at later starts", () => {
	const other = { ...env, TEST_CENTRS_CONCURRENT_CDB: cdb, TEST_CENTRS_LOOKUP: "cdb/not-found-target" };
	const log = spyOn(console, "error").mockImplementation(() => {});
	try {
		for (const start of [1, 2]) {
			expect(initHostCdb(other, command)).toBe(true);
			expect(log).toHaveBeenCalledTimes(start);
			expect(log).toHaveBeenLastCalledWith(
				"t3app: RouterOS CDB: the address book has no record for 172.18.0.1; add it with: centrs devices add 172.18.0.1 --group host",
			);
		}
		for (const lookup of ["", "identity/ambiguous"]) expect(initHostCdb({ ...other, TEST_CENTRS_LOOKUP: lookup }, command)).toBe(true);
		expect(log).toHaveBeenCalledTimes(2);
	} finally {
		log.mockRestore();
	}
	expect(readFileSync(cdb, "utf8")).toBe("operator CDB");
	expect(readdirSync(dirname(cdb))).toEqual(["winbox.cdb"]);
});
