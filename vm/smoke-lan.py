"""Drive `lan` on a smoke-test VM's console and check T3 on its LAN adapter.

    smoke-lan.py <console socket> <forwarded port>

Closed by default, open after `lan on`, and after `lan off` closed again, also
for a connection that was already open. `lan on` comes in between so that a
dead adapter cannot pass for a closed one.
"""

import socket
import sys
import threading
import time

console = socket.socket(socket.AF_UNIX)
console.connect(sys.argv[1])
port = int(sys.argv[2])
HEAD = b"GET / HTTP/1.1\r\nHost: smoke\r\n"


def drain():
    """An unread console would fill up and stall the guest."""
    while console.recv(65536):
        pass


threading.Thread(target=drain, daemon=True).start()


def ask(conn, rest=HEAD + b"\r\n", timeout=5):
    """True if anything at all comes back, whatever the HTTP status."""
    conn.settimeout(timeout)
    try:
        conn.sendall(rest)
        return conn.recv(65536) != b""
    except OSError:
        return False


def connect():
    return socket.create_connection(("127.0.0.1", port), 5)


def wait_for(wanted, seconds):
    end = time.time() + seconds
    while time.time() < end:
        with connect() as conn:
            if ask(conn) == wanted:
                return True
        time.sleep(1)
    return False


def check(ok, what):
    print(("ok: " if ok else "FAILED: ") + what, flush=True)
    if not ok:
        sys.exit(1)


with connect() as conn:
    check(not ask(conn), "closed on the LAN adapter by default")

# Ctrl-C leaves the greeting's prompt. Repeated, because a slow guest may still
# be printing the greeting.
for _ in range(20):
    console.sendall(b"\x03\rlan on\r")
    if wait_for(True, 15):
        break
with connect() as conn:
    check(ask(conn), "open after lan on")

# Two half-sent requests. The first shows that T3 itself keeps one this long.
with connect() as control, connect() as conn:
    control.sendall(HEAD)
    conn.sendall(HEAD)
    time.sleep(15)
    check(ask(control, b"\r\n"), "a connection held for 15 s still works")
    console.sendall(b"\rlan off\r")
    check(wait_for(False, 30), "closed after lan off")
    check(not ask(conn, b"\r\n"), "a connection that was open is cut by lan off")
