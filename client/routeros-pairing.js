// routeros-pairing.js: RouterOS pairing help on T3 Code's pairing screen (#18).
//
// The image adds one <script> tag for this file to the upstream client's
// index.html (Dockerfile); nothing else in the upstream web build changes.
// When T3's token form (#pairing-token) is on screen, this adds a panel
// after the form with the RouterOS command that prints a fresh token. It
// adds and removes only its own node and never touches React's nodes. If an
// upstream release renames the input, the panel just stops appearing; the
// pairing screen itself is unaffected.
//
// Keep COMMAND in step with README.md "Pairing with the web UI" (a test
// checks both).
//
// HOST picks the instructions. The image ships "routeros"; vm/build.sh ships
// a copy with "vm" and mounts it over this file, so the image stays the same.
(() => {
	const HOST = "routeros";
	const COMMAND = ':put [/container/shell app-t3code cmd="t3app pairing" as-value]';
	const PANEL_ID = "routeros-pairing-help";

	const css = `
#${PANEL_ID}{margin-top:24px;padding:12px;border:1px solid color-mix(in srgb,currentColor 15%,transparent);border-radius:8px;font-size:13px;line-height:20px}
#${PANEL_ID} h2{margin:0 0 4px;font-size:14px;font-weight:600}
#${PANEL_ID} p{margin:4px 0;opacity:.8}
#${PANEL_ID} .rph-cmd{margin:8px 0;padding:8px 10px;border:1px solid color-mix(in srgb,currentColor 15%,transparent);border-radius:6px}
#${PANEL_ID} code{font-family:ui-monospace,SF Mono,Menlo,Consolas,monospace;font-size:12px}
#${PANEL_ID} .rph-cmd code{overflow-wrap:anywhere;-webkit-user-select:all;user-select:all}
#${PANEL_ID} .rph-cmd code:focus-visible{outline:2px solid currentColor;outline-offset:2px;border-radius:2px}
#${PANEL_ID} p.rph-note{margin-top:8px;font-size:11px;line-height:16px;opacity:.6}
#${PANEL_ID} p.rph-note code{font-size:11px}`;

	function el(tag, text) {
		const node = document.createElement(tag);
		if (text) node.textContent = text;
		return node;
	}

	// A paragraph from strings and nodes; strings stay text (never HTML).
	function para(...parts) {
		const node = el("p");
		node.append(...parts);
		return node;
	}

	// A secondary, smaller line: most installs paste the README's /app/add
	// as-is, so the default container name is right.
	function note(...parts) {
		const node = para(...parts);
		node.className = "rph-note";
		return node;
	}

	const HOSTS = {
		routeros: {
			label: "Get a pairing token from RouterOS",
			title: "Running on MikroTik RouterOS?",
			where: "Open a RouterOS terminal (WinBox, WebFig or SSH) and run:",
			command: COMMAND,
			after: () => [
				"Paste the value after ",
				el("code", "Token:"),
				" into the Pairing token field above, or open the ",
				el("code", "Pair URL:"),
				" link if it prints one. A token expires after about five minutes; run the command again for a new one.",
			],
			note: () => ["Renamed the app? Use its container name (", el("code", "/container/print"), ") in place of ", el("code", "app-t3code"), "."],
		},
		vm: {
			label: "Get a sign-in link from the VM console",
			title: "Need a sign-in link?",
			where: "In the VM's console window (UTM, Proxmox or QEMU), run:",
			command: "pair",
			after: () => [
				"Open the link it prints, or paste the token into the field above. Each link works once and expires after about five minutes; run ",
				el("code", "pair"),
				" again for a new one.",
			],
			note: () => ["The console needs no password: it belongs to whoever runs the VM."],
		},
	};

	function buildPanel() {
		const host = HOSTS[HOST];
		const panel = el("section");
		panel.id = PANEL_ID;
		panel.setAttribute("aria-label", host.label);
		const style = el("style", css);
		panel.append(style, el("h2", host.title), el("p", host.where));
		const row = el("div");
		row.className = "rph-cmd";
		// Tab reaches the command and focus selects all of it, so keyboard
		// users copy it with Ctrl/Cmd+C; no clipboard API (plain HTTP has none).
		const command = el("code", host.command);
		command.tabIndex = 0;
		command.addEventListener("focus", () => window.getSelection()?.selectAllChildren(command));
		row.append(command);
		panel.append(row, para(...host.after()), note(...host.note()));
		return panel;
	}

	let scheduled = false;
	function sync() {
		scheduled = false;
		const input = document.getElementById("pairing-token");
		const existing = document.getElementById(PANEL_ID);
		if (!input) {
			existing?.remove();
			return;
		}
		const form = input.closest("form");
		if (!form) return;
		if (existing && existing.previousElementSibling === form) return;
		existing?.remove();
		form.after(buildPanel());
	}

	function schedule() {
		if (scheduled) return;
		scheduled = true;
		requestAnimationFrame(sync);
	}

	function start() {
		new MutationObserver(schedule).observe(document.body, { childList: true, subtree: true });
		schedule();
	}

	if (document.body) start();
	else document.addEventListener("DOMContentLoaded", start, { once: true });
})();
