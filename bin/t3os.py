"""Servers and other long commands that keep running after the agent's session.

  t3os run [--keep] NAME -- COMMAND...   start one and print its addresses
  t3os ps                                what runs, where, and for how long
  t3os logs NAME [-f]                    its output
  t3os stop NAME                         stop it
  t3os browser                           where to sign in, for the browser that keeps its logins

A command runs in the current folder with the environment of the shell. It stops by itself after 3 days, or
with --keep at the next restart of the machine.
"""

import json
import os
import re
import socket
import subprocess
import sys
import time
import urllib.request

PREFIX = "t3os-run-"
DAYS = 3
WAIT = 20  # seconds for the server to open a port
# They belong to the session. The agent screens stop every program with their DISPLAY at its end.
SESSION = re.compile(r"DISPLAY|XAUTHORITY|T3OS_.*|CLAUDE.*|CODEX.*|BASH_ENV|SSH_.*|TERM|SHLVL|OLDPWD|PWD|_")


def systemctl(*args):
    return subprocess.run(["systemctl", "--user", *args], capture_output=True, text=True)


def show(unit):
    keys = ("ActiveState", "Result", "WorkingDirectory", "RuntimeMaxUSec", "ActiveEnterTimestampMonotonic", "ControlGroup")
    out = systemctl("show", unit, "-p", ",".join(keys), "--timestamp=unix").stdout
    return dict(line.split("=", 1) for line in out.splitlines() if "=" in line)


def urls(info):
    """Where the unit's processes listen: URLs for this machine, and URLs for others."""
    pids = set()
    for folder, _, files in os.walk(f"/sys/fs/cgroup{info['ControlGroup']}") if info.get("ControlGroup") else ():
        with open(f"{folder}/cgroup.procs") as f:
            pids |= set(f.read().split())
    here, others = set(), set()
    for line in subprocess.run(["ss", "-ltnpH"], capture_output=True, text=True).stdout.splitlines():
        if not pids & set(re.findall(r"pid=(\d+)", line)):
            continue
        address, port = line.split()[3].rsplit(":", 1)
        address = re.sub(r"%[^]]*", "", address)  # 127.0.0.1%lo
        if address in ("0.0.0.0", "*", "[::]"):
            here.add(f"http://localhost:{port}")
            others.add(f"http://{socket.gethostname()}:{port}")
        elif address in ("127.0.0.1", "[::1]", "[::ffff:127.0.0.1]"):
            here.add(f"http://localhost:{port}")
        elif address.startswith(("127.", "[::ffff:127.")):
            here.add(f"http://{address}:{port}")
        else:
            others.add(f"http://{address}:{port}")
    return sorted(here), sorted(others)


def duration(seconds):
    for size, unit in ((86400, "d"), (3600, "h"), (60, "min")):
        if seconds >= size:
            return f"{seconds / size:.0f} {unit}"
    return f"{seconds:.0f} s"


def log(name, *args):
    return ["journalctl", "--user", "-u", PREFIX + name, "-o", "cat", *args]


def run(args):
    keep = args[:1] == ["--keep"]
    args = args[keep:]
    if len(args) < 3 or args[1] != "--":
        sys.exit(__doc__)
    name, command = args[0], args[2:]
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,40}", name):
        sys.exit("A name has only small letters, digits and hyphens.")
    unit = f"{PREFIX}{name}.service"
    if show(unit)["ActiveState"] in ("active", "activating"):
        sys.exit(f"{name} already runs in {show(unit)['WorkingDirectory']}. Stop it first: t3os stop {name}")
    systemctl("reset-failed", unit)
    # systemd refuses other names, such as those of exported Bash functions.
    environment = [f"--setenv={k}" for k in os.environ if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", k) and not SESSION.fullmatch(k)]
    started = subprocess.run(["systemd-run", "--user", "--quiet", f"--unit={unit}", "--slice=t3os-run.slice", "--same-dir",
                              # Some wrappers start the server and end.
                              "--expand-environment=no", "--property=ExitType=cgroup", *([] if keep else [f"--property=RuntimeMaxSec={DAYS}d"]),
                              *environment, "--", *command])
    if started.returncode:
        sys.exit(started.returncode)
    listening, deadline = False, time.monotonic() + WAIT
    while listening or time.monotonic() < deadline:
        # Look again after the port opens: the command can still fail right after it.
        time.sleep(1.5 if listening else 0.5)
        info = show(unit)
        # A command that failed can leave a child behind, which keeps the unit active.
        if info["ActiveState"] not in ("active", "activating") or info["Result"] != "success":
            systemctl("stop", unit)
            subprocess.run(log(name, "-n", "30", "--no-pager"))
            sys.exit(f"{name} ended ({info['Result']}). Its last output is above.")
        here, others = urls(info)
        listening, was_listening = bool(here or others), listening
        if listening and was_listening:
            print(f"{name} is running")
            for url in here:
                print(f"  this machine    {url}")
            for url in others or ["no, it listens only on localhost. Most servers have a --host 0.0.0.0"]:
                print(f"  other machines  {url}")
            return
    print(f"{name} is running, but opened no port in {WAIT} seconds. t3os ps shows its address later, and")
    print(f"t3os logs {name} what it does.")


def ps():
    units = json.loads(systemctl("list-units", f"{PREFIX}*.service", "--output=json").stdout or "[]")
    for unit in units:
        info = show(unit["unit"])
        age = time.clock_gettime(time.CLOCK_MONOTONIC) - int(info["ActiveEnterTimestampMonotonic"]) / 1e6
        if info["ActiveState"] != "active" or info["Result"] != "success":
            state = "failed"
        elif info["RuntimeMaxUSec"] == "infinity":
            state = "kept"
        else:
            state = f"stops in {duration(DAYS * 86400 - age)}"
        here, others = urls(info)
        where = " ".join(others or here) or "-"
        print(f"{unit['unit'][len(PREFIX):-8]:16} {where:30} {duration(age):>7}  {state:16} {info['WorkingDirectory']}")


def browser():
    try:
        urllib.request.urlopen("http://127.0.0.1:9222/json/version", timeout=5).read()
    except OSError:
        sys.exit("It does not run. Set t3os.browser.signedIn = true in the configuration to have one.")
    host = socket.gethostname()
    print(f"Sign in here    vnc://{host}:5999 on your tailnet, or ssh -L 5999:localhost:5999 and vnc://localhost:5999")
    print("VNC password    ~/.config/t3os/vnc-password on this machine")
    print("Agents connect  http://localhost:9222")


def main():
    command, args = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    if command == "run" and args not in ([], ["--help"]):
        run(args)
    elif command == "ps" and not args:
        ps()
    elif command == "logs" and args:
        os.execvp("journalctl", log(args[0], *(args[1:] or ["-n", "200", "--no-pager"])))
    elif command == "browser" and not args:
        browser()
    elif command == "stop" and len(args) == 1:
        if show(f"{PREFIX}{args[0]}.service")["ActiveState"] == "inactive":
            sys.exit(f"{args[0]} does not run.")
        systemctl("stop", f"{PREFIX}{args[0]}.service")
        systemctl("reset-failed", f"{PREFIX}{args[0]}.service")
    else:
        print(__doc__)
        sys.exit(0 if "--help" in sys.argv else 1)


main()
