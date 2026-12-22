import { closeSync, existsSync, linkSync, lstatSync, mkdirSync, mkdtempSync, openSync, readdirSync, rmSync, statSync } from "node:fs";
import { isIP } from "node:net";
import { join } from "node:path";
import { appHome, kernelFlock, LOCK_EX, LOCK_NB, stateDir } from "./runtime.ts";

const ROUTER_IP = "T3APP_ROUTEROS_HOST";
const LAB_ADMIN = "T3APP_ROUTEROS_LAB_ADMIN";
const CDB_KEY_FILE = "CENTRS_CDB_PASSWORD_FILE";
const BAKED_CENTRS = ["/usr/local/bin/bun", "--no-env-file", "--no-install", "/opt/bun/bin/centrs"];

/**
 * Limit for one centrs call. Generous because the seed runs in the
 * background, and a cold centrs on a slow or busy disk outlasts the 8 s it
 * had before (measured on a CHR, #47).
 */
export const CENTRS_TIMEOUT_MS = 120_000;

/** Where the entrypoint's background seed logs. */
export function hostCdbLogPath(env: NodeJS.ProcessEnv = process.env): string {
	return join(stateDir(env), "host-cdb.log");
}

function pathInfo(path: string) {
	try {
		return lstatSync(path);
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") return undefined;
		throw error;
	}
}

/** A centrs call that failed, with its error code when it gave one. */
class CentrsFailure extends Error {
	constructor(
		message: string,
		readonly centrsCode?: string,
	) {
		super(message);
	}
}

type Run = (args: readonly string[]) => Buffer;

function centrsRunner(env: NodeJS.ProcessEnv, home: string, centrs: readonly string[], timeoutMs: number, cwd = home): Run {
	const childEnv: NodeJS.ProcessEnv = { ...env, HOME: home };
	// Empty means unset to centrs, except to `settings get`, which would report it over the settings file.
	if (!childEnv["CENTRS_CDB_FILE"]) delete childEnv["CENTRS_CDB_FILE"];
	return (args) => {
		const what = `centrs ${args.slice(0, 2).join(" ")}`;
		const result = Bun.spawnSync([...centrs, ...args, "--json"], {
			cwd,
			env: childEnv,
			stdin: "ignore",
			stderr: "pipe",
			timeout: timeoutMs,
			killSignal: "SIGKILL", // The limit must hold even if centrs ignores SIGTERM.
		});
		if (result.exitedDueToTimeout) throw new CentrsFailure(`${what} timed out after ${timeoutMs / 1000} s`);
		if (result.success) return result.stdout;
		// Centrs sends JSON errors to stderr. Copy only the error code to the log.
		let code: unknown;
		try {
			code = JSON.parse(result.stderr.toString()).error?.code;
		} catch {
			// A launch failure need not have a centrs envelope.
		}
		if (typeof code === "string" && /^[a-z0-9-]+\/[a-z0-9-]+$/.test(code)) throw new CentrsFailure(`${what} failed (${code})`, code);
		throw new CentrsFailure(`${what} failed`);
	};
}

interface CdbSettings {
	/** CENTRS_CDB_FILE from the environment or centrs's settings file. */
	file: string | undefined;
	/** The operator's own setting that makes startup leave the address book alone. */
	seedSkippedBy: "CENTRS_CDB_FILE" | "CENTRS_CDB_PASSWORD" | null;
}

/** Operator-owned locations and value-based keys stay outside the bootstrap. Runs centrs only when it has a settings file. */
function cdbSettings(env: NodeJS.ProcessEnv, home: string, run: Run): CdbSettings {
	let file = env["CENTRS_CDB_FILE"] || undefined;
	// Centrs settings get reads the file even when ordinary commands skip it.
	const skipConfig = /^(1|true|yes|on)$/i.test(env["CENTRS_SKIP_ENV_FILE"]?.trim() ?? "");
	if (!file && !skipConfig && pathInfo(join(env["XDG_CONFIG_HOME"] || join(home, ".config"), "tikoci", "centrs.env"))) {
		const out = run(["settings", "get", "CENTRS_CDB_FILE"]).toString();
		let value: unknown;
		try {
			value = JSON.parse(out).data.value;
		} catch {
			// The parser's message can quote the output, so don't pass it on.
		}
		if (value !== null && typeof value !== "string") throw new CentrsFailure("centrs settings get gave an unexpected answer");
		file = value || undefined;
	}
	if (file) return { file, seedSkippedBy: "CENTRS_CDB_FILE" };
	return { file, seedSkippedBy: env["CENTRS_CDB_PASSWORD"] !== undefined ? "CENTRS_CDB_PASSWORD" : null };
}

function failureMessage(error: unknown): string {
	const code = (error as NodeJS.ErrnoException).code;
	return code ? `file operation failed (${code})` : error instanceof Error ? error.message : "initialization failed";
}

export interface HostCdbStatus {
	/** The RouterOS host's address, or null off RouterOS (the placeholder is unexpanded). */
	host: string | null;
	/** The address book centrs reaches routers with (`centrs devices` ignores one set in centrs.env), or null if its settings could not be read (`error` says why). */
	addressBook: string | null;
	/** Whether that file exists. Whether it holds the host is centrs's to say. */
	exists: boolean;
	seedSkippedBy: CdbSettings["seedSkippedBy"];
	error?: string;
}

/** For `t3app status`. Must stay quick, so a centrs that hangs gets 10 s here. */
export function buildHostCdbStatus(
	env: NodeJS.ProcessEnv = process.env,
	uid: number | undefined = process.getuid?.(),
	centrs: readonly string[] = BAKED_CENTRS,
	timeoutMs = 10_000,
): HostCdbStatus {
	const address = env[ROUTER_IP];
	const host = address && isIP(address) ? address : null;
	const home = appHome(env, uid);
	try {
		// Bun runs a bunfig.toml preload from its cwd, so root doesn't start centrs in the app user's home.
		const run = centrsRunner(env, home, centrs, timeoutMs, uid === 0 ? "/" : home);
		const { file, seedSkippedBy } = cdbSettings(env, home, run);
		const addressBook = file ?? join(home, ".config", "tikoci", "winbox.cdb");
		return { host, addressBook, exists: existsSync(addressBook), seedSkippedBy };
	} catch (error) {
		return { host, addressBook: null, exists: false, seedSkippedBy: null, error: failureMessage(error) };
	}
}

export function formatHostCdbStatus(status: HostCdbStatus): string {
	if (!status.host) return "not on RouterOS (no host address)";
	if (!status.addressBook) return `host ${status.host}; centrs address book unknown: ${status.error}`;
	const missing = status.seedSkippedBy ? "missing" : "missing (created at start; see the log)";
	const skipped = status.seedSkippedBy ? `; ${status.seedSkippedBy} is set, so startup does not add the host` : "";
	return `host ${status.host}; centrs address book ${status.addressBook}: ${status.exists ? "present" : missing}${skipped}`;
}

/** Only create the default CDB on a RouterOS start with a resolved host and a file-based key. */
export function initHostCdb(env: NodeJS.ProcessEnv = process.env, centrs: readonly string[] = BAKED_CENTRS, timeoutMs = CENTRS_TIMEOUT_MS): boolean {
	const home = env["HOME"];
	const host = env[ROUTER_IP];
	const key = env[CDB_KEY_FILE];
	if (!home || !host || !isIP(host)) return true; // The image alone has an unexpanded RouterOS placeholder.

	const dir = join(home, ".config", "tikoci");
	const cdb = join(dir, "winbox.cdb");
	const run = centrsRunner(env, home, centrs, timeoutMs);

	/**
	 * Check that centrs can read an address book we did not write, and leave it
	 * alone. A centrs command run before the seed finishes can create one
	 * without the host, so say when it has no record for it.
	 */
	function checkExisting(): void {
		try {
			// centrs's own lookup, which also matches ip= and other facts. Naming
			// the file makes a CDB that disappears after the check an error
			// (cdb/not-found), not an empty default list.
			run(["devices", "show", host as string, "--cdb-file", cdb]);
		} catch (error) {
			const code = error instanceof CentrsFailure ? error.centrsCode : undefined;
			if (code === "identity/ambiguous") return; // Several accounts for the host: the operator's choice.
			if (code !== "cdb/not-found-target") throw error;
			console.error(`t3app: RouterOS CDB: the address book has no record for ${host}; add it with: centrs devices add ${host} --group host`);
		}
	}

	try {
		if (cdbSettings(env, home, run).seedSkippedBy) return true;
		if (!pathInfo(cdb) && (!key || !pathInfo(key))) throw new Error(`provide the app key file via ${CDB_KEY_FILE}`);

		mkdirSync(dir, { recursive: true, mode: 0o700 });
		// Serialize our startup attempts so the next boot can remove abandoned staging directories.
		const lock = openSync(dir, "r");
		try {
			if (!kernelFlock(lock, LOCK_EX | LOCK_NB)) return true;
			for (const entry of readdirSync(dir, { withFileTypes: true })) {
				if (entry.isDirectory() && /^\.t3app-cdb-[a-zA-Z0-9]{6}$/.test(entry.name)) rmSync(join(dir, entry.name), { recursive: true, force: true });
			}

			const existing = pathInfo(cdb);
			if (existing) {
				const target = existing.isSymbolicLink() ? statSync(cdb, { throwIfNoEntry: false }) : existing;
				if (!target) throw new Error("winbox.cdb symlink points to a missing file");
				if (!target.isFile()) throw new Error("winbox.cdb must point to a regular file");
				checkExisting();
				return true;
			}
			if (!key) throw new Error(`provide the app key file via ${CDB_KEY_FILE}`);
			const staging = mkdtempSync(join(dir, ".t3app-cdb-"));
			try {
				const stagedCdb = join(staging, "winbox.cdb");
				const flags = ["--cdb-file", stagedCdb, "--cdb-password-file", key];
				run(["devices", "init", "--encrypt", ...flags]);
				run(["devices", "add", host, "--group", "host", ...flags, ...(env[LAB_ADMIN] === "yes" ? ["--user", "admin"] : [])]);
				// Centrs has its own writer lock. The no-replace link lets an existing
				// file win, and centrs detects a changed revision before it publishes.
				try {
					linkSync(stagedCdb, cdb);
				} catch (error) {
					if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
					checkExisting();
				}
			} finally {
				rmSync(staging, { recursive: true, force: true });
			}
		} finally {
			closeSync(lock);
		}
		return true;
	} catch (error) {
		console.error(`t3app: RouterOS CDB: ${failureMessage(error)}`);
		return false;
	}
}
