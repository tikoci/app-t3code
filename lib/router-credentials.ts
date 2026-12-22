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

export interface HostCdbStatus {
	/** The RouterOS host's address, or null off RouterOS (the placeholder is unexpanded). */
	host: string | null;
	/** CENTRS_CDB_FILE, or centrs's default. Whether it holds the host is centrs's to say. */
	addressBook: string;
	exists: boolean;
	/** The operator's own setting that makes startup leave the address book alone. */
	seedSkippedBy: "CENTRS_CDB_FILE" | "CENTRS_CDB_PASSWORD" | null;
}

/** Operator-owned locations and value-based keys stay outside the bootstrap. */
function seedSkippedBy(env: NodeJS.ProcessEnv): HostCdbStatus["seedSkippedBy"] {
	if (env["CENTRS_CDB_FILE"]) return "CENTRS_CDB_FILE";
	return env["CENTRS_CDB_PASSWORD"] !== undefined ? "CENTRS_CDB_PASSWORD" : null;
}

/** For `t3app status`: reads paths only and never runs centrs. */
export function buildHostCdbStatus(env: NodeJS.ProcessEnv = process.env, uid: number | undefined = process.getuid?.()): HostCdbStatus {
	const host = env[ROUTER_IP];
	const addressBook = env["CENTRS_CDB_FILE"] || join(appHome(env, uid), ".config", "tikoci", "winbox.cdb");
	return { host: host && isIP(host) ? host : null, addressBook, exists: existsSync(addressBook), seedSkippedBy: seedSkippedBy(env) };
}

export function formatHostCdbStatus(status: HostCdbStatus): string {
	if (!status.host) return "not on RouterOS (no host address)";
	const missing = status.seedSkippedBy ? "missing" : "missing (created at start; see the log)";
	const skipped = status.seedSkippedBy ? `; ${status.seedSkippedBy} is set, so startup does not add the host` : "";
	return `host ${status.host}; centrs address book ${status.addressBook}: ${status.exists ? "present" : missing}${skipped}`;
}

function pathInfo(path: string) {
	try {
		return lstatSync(path);
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") return undefined;
		throw error;
	}
}

/** Only create the default CDB on a RouterOS start with a resolved host and a file-based key. */
export function initHostCdb(env: NodeJS.ProcessEnv = process.env, centrs: readonly string[] = BAKED_CENTRS, timeoutMs = CENTRS_TIMEOUT_MS): boolean {
	const home = env["HOME"];
	const host = env[ROUTER_IP];
	const key = env[CDB_KEY_FILE];
	if (!home || !host || !isIP(host)) return true; // The image alone has an unexpanded RouterOS placeholder.

	const dir = join(home, ".config", "tikoci");
	const cdb = join(dir, "winbox.cdb");
	const config = join(env["XDG_CONFIG_HOME"] || join(home, ".config"), "tikoci", "centrs.env");

	function run(args: readonly string[]): Buffer {
		const result = Bun.spawnSync([...centrs, ...args, "--json"], { cwd: home, env, stdin: "ignore", stderr: "pipe", timeout: timeoutMs });
		if (result.exitedDueToTimeout) throw new Error(`centrs ${args.slice(0, 2).join(" ")} timed out after ${timeoutMs / 1000} s`);
		if (!result.success) {
			// Centrs sends JSON errors to stderr. Copy only the error code to the container log.
			let code: unknown;
			try {
				code = JSON.parse(result.stderr.toString()).error?.code;
			} catch {
				// A launch failure need not have a centrs envelope.
			}
			const detail = typeof code === "string" && /^[a-z0-9-]+\/[a-z0-9-]+$/.test(code) ? ` (${code})` : "";
			throw new Error(`centrs ${args.slice(0, 2).join(" ")} failed${detail}`);
		}
		return result.stdout;
	}

	/**
	 * Check that centrs can read an address book we did not write, and leave it
	 * alone. A centrs command run before the seed finishes can create one
	 * without the host, so say when it has no record for it.
	 */
	function checkExisting(): void {
		// Naming the file makes a CDB that disappears after the check an error
		// (cdb/not-found), not an empty default list.
		const records: unknown = JSON.parse(run(["devices", "list", "--cdb-file", cdb]).toString()).data;
		if (Array.isArray(records) && !records.some((record) => record?.target === host)) {
			console.error(`t3app: RouterOS CDB: the address book has no record for ${host}; add it with: centrs devices add ${host} --group host`);
		}
	}

	try {
		if (seedSkippedBy(env)) return true;
		// Centrs settings get reads the file even when ordinary commands skip it.
		const skipConfig = /^(1|true|yes|on)$/i.test(env["CENTRS_SKIP_ENV_FILE"]?.trim() ?? "");
		if (!skipConfig && pathInfo(config) && JSON.parse(run(["settings", "get", "CENTRS_CDB_FILE"]).toString()).data?.value) return true;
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
		const code = (error as NodeJS.ErrnoException).code;
		const message = code ? `file operation failed (${code})` : error instanceof Error ? error.message : "initialization failed";
		console.error(`t3app: RouterOS CDB: ${message}`);
		return false;
	}
}
