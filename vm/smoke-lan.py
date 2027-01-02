"""Drive `lan` on a smoke-test VM's console and check T3 on its LAN adapter.

    smoke-lan.py <console socket> <LAN adapter's port> <trusted adapter's port>

Closed by default, open after `lan on`, and after `lan off` closed again, also
for a connection that was already open. A dead adapter or a slow T3 must not
pass for a closed one: the LAN adapter has its address first, every command
must report success, and the trusted adapter must answer at the same moment.
"""

import re
import signal
import socket
import sys
import threading
import time

signal.alarm(900)  # ends the script whatever it waits for
console = socket.socket(socket.AF_UNIX)
console.connect(sys.argv[1])
LAN, TRUSTED = int(sys.argv[2]), int(sys.argv[3])
HEAD = b"GET / HTTP/1.1\r\nHost: smoke\r\n"
output = b""


def read_console():
    """Always reading: an unread console would fill up and stall the guest."""
    global output
    while data := console.recv(65536):
        output += data


threading.Thread(target=read_console, daemon=True).start()


def check(ok, what):
    print(("ok: " if ok else "FAILED: ") + what, flush=True)
    if not ok:
        sys.exit(1)


def run(command, seconds):
    """True once the command has run on the console and succeeded."""
    mark = str(time.time_ns())
    console.sendall(f"{command}; echo {mark}=$?\r".encode())
    end = time.time() + seconds
    while time.time() < end:
        if done := re.search(rf"{mark}=(\d+)".encode(), output):
            return done[1] == b"0"
        time.sleep(0.5)
    return False


def connect(port):
    return socket.create_connection(("127.0.0.1", port), 5)


def answers(conn, request=HEAD + b"\r\n"):
    """True if anything at all comes back, whatever the HTTP status."""
    conn.settimeout(5)
    try:
        conn.sendall(request)
        return conn.recv(65536) != b""
    except OSError:
        return False


def reachable(port):
    with connect(port) as conn:
        return answers(conn)


def console_ready():
    """Ctrl-C leaves the greeting's prompt, which a slow guest shows late."""
    for _ in range(20):
        console.sendall(b"\x03")
        time.sleep(1)
        if run("true", 15):
            return True
    return False


check(console_ready(), "the console runs commands")
nic = "$(awk '/ lan$/ {print $2; exit}' /run/appliance/slots)"
check(run(f"until ip -4 -o addr show {nic} | grep -q inet; do sleep 1; done", 120), "the LAN adapter has an address")
check(reachable(TRUSTED) and not reachable(LAN), "closed on the LAN adapter by default")
check(run("lan on", 60) and reachable(LAN), "open after lan on")

# Two half-sent requests, finished after `lan off`.
with connect(LAN) as lan, connect(TRUSTED) as trusted:
    lan.sendall(HEAD)
    trusted.sendall(HEAD)
    time.sleep(3)
    check(run("lan off", 60) and not reachable(LAN), "closed after lan off")
    cut = not answers(lan, b"\r\n")
    check(answers(trusted, b"\r\n"), "an equally old connection on the trusted adapter still works")
    check(cut, "a connection that was open is cut by lan off")
