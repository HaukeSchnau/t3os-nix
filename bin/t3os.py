"""Servers and other long commands that keep running after the agent's session.

  t3os run [--keep] NAME -- COMMAND...   start one and print its addresses
  t3os ps                                what runs, where, and for how long
  t3os logs NAME [-f]                    its output
  t3os stop NAME                         stop it
  t3os vm [--keep] [--memory GB] [--flake FOLDER] NAME
                                         start a throwaway copy of this machine
  t3os ssh NAME [COMMAND...]             run something there, with the options of ssh
  t3os browser                           where to sign in, for the browser that keeps its logins

A command runs in the current folder with the environment of the shell. It stops by itself after 3 days, or
with --keep at the next restart of the machine.

The copy is made from /etc/nixos. To try a change of the system, make it in a copy of that folder, and give the
folder with --flake. The machine starts without your logins, secrets and files, and `t3os stop NAME` deletes it
with everything in it.
"""

import argparse
import contextlib
import fcntl
import getpass
import glob
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import time

PREFIX = "t3os-run-"
DAYS = 3
WAIT = 20  # seconds for the server to open a port
VMS = ".cache/t3os/vm"  # in the home folder
VM = "t3os vm"  # the description of their units
VM_WAIT = 300  # seconds for a copy of the machine to start
# Without the settings of the user, which could send this to another machine with the same name.
SSH = ["ssh", "-F", "none", "-l", getpass.getuser(), "-o", "ProxyCommand=nc 127.0.0.1 \"$(cat ~/.cache/t3os/vm/%n/port)\"",
       "-o", "IdentityFile=~/.cache/t3os/vm/%n/key", "-o", "IdentitiesOnly=yes", "-o", "StrictHostKeyChecking=no",
       "-o", "UserKnownHostsFile=/dev/null", "-o", "LogLevel=ERROR"]
# They belong to the session. The agent screens stop every program with their DISPLAY at its end.
SESSION = re.compile(r"DISPLAY|XAUTHORITY|T3OS_.*|CLAUDE.*|CODEX.*|BASH_ENV|SSH_.*|TERM|SHLVL|OLDPWD|PWD|_")


def systemctl(*args):
    return subprocess.run(["systemctl", "--user", *args], capture_output=True, text=True)


def show(unit):
    keys = ("ActiveState", "Result", "WorkingDirectory", "RuntimeMaxUSec", "ActiveEnterTimestampMonotonic", "ControlGroup", "Description")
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


@contextlib.contextmanager
def reserve(name):
    """Nobody else can start something with this name in the meantime."""
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,40}", name):
        sys.exit("A name has only small letters, digits and hyphens.")
    locks = f"/run/user/{os.getuid()}/t3os"
    os.makedirs(locks, exist_ok=True)
    with open(f"{locks}/{name}.lock", "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            sys.exit(f"Somebody else is starting {name} right now. Take another name.")
        info = show(f"{PREFIX}{name}.service")
        if info["ActiveState"] in ("active", "activating"):
            sys.exit(f"{name} already runs in {info['WorkingDirectory']}. Stop it first: t3os stop {name}")
        if info["ActiveState"] == "deactivating":
            sys.exit(f"{name} is still stopping. Try again.")
        yield


def start(name, command, keep, *options):
    """Starts the command as a unit, and returns its name."""
    unit = f"{PREFIX}{name}.service"
    systemctl("reset-failed", unit)
    started = subprocess.run(["systemd-run", "--user", "--quiet", f"--unit={unit}", "--slice=t3os-run.slice",
                              # Some wrappers start the server and end.
                              "--expand-environment=no", "--property=ExitType=cgroup", *([] if keep else [f"--property=RuntimeMaxSec={DAYS}d"]),
                              *options, "--", *command])
    if started.returncode:
        sys.exit(started.returncode)
    return unit


def stop_if_failed(name, unit):
    info = show(unit)
    # A command that failed can leave a child behind, which keeps the unit active.
    if info["ActiveState"] not in ("active", "activating") or info["Result"] != "success":
        systemctl("stop", unit)
        subprocess.run(log(name, "-n", "30", "--no-pager"))
        sys.exit(f"{name} ended ({info['Result']}). Its last output is above.")
    return info


def run(args):
    keep = args[:1] == ["--keep"]
    args = args[keep:]
    if len(args) < 3 or args[1] != "--":
        sys.exit(__doc__)
    name = args[0]
    with reserve(name):
        # systemd refuses other names, such as those of exported Bash functions.
        environment = [f"--setenv={k}" for k in os.environ if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", k) and not SESSION.fullmatch(k)]
        unit = start(name, args[2:], keep, "--same-dir", *environment)
        listening, deadline = False, time.monotonic() + WAIT
        while listening or time.monotonic() < deadline:
            # Look again after the port opens: the command can still fail right after it.
            time.sleep(1.5 if listening else 0.5)
            here, others = urls(stop_if_failed(name, unit))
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


def vm(args):
    parser = argparse.ArgumentParser(prog="t3os vm", add_help=False, usage=__doc__)
    parser.add_argument("name")
    parser.add_argument("--keep", action="store_true")
    parser.add_argument("--memory", type=int, metavar="GB", default=4)
    parser.add_argument("--flake", default="/etc/nixos")
    args = parser.parse_args(args)
    name, folder = args.name, os.path.expanduser(f"~/{VMS}/{args.name}")
    if not os.access("/dev/kvm", os.R_OK | os.W_OK):
        sys.exit("This machine cannot start virtual machines: there is no /dev/kvm. Many rented servers have none.")
    with open("/proc/meminfo") as f:
        memory = int(re.search(r"MemAvailable:\s+(\d+)", f.read())[1]) / 1024**2
    if memory < args.memory:
        sys.exit(f"Only {memory:.0f} GB of memory are free. Stop something, or use less with --memory.")
    vms = os.path.expanduser(f"~/{VMS}")
    os.makedirs(vms, mode=0o700, exist_ok=True)
    if shutil.disk_usage(vms).free < 15e9:
        sys.exit("Less than 15 GB are free on the disk.")
    for number in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(number, lambda *_: sys.exit(1))
    with reserve(name):
        shutil.rmtree(folder, ignore_errors=True)
        try:
            start_vm(args, folder)
        except BaseException:  # also a signal. It is ready, or it is gone
            systemctl("stop", f"{PREFIX}{name}.service")
            shutil.rmtree(folder, ignore_errors=True)
            raise
    print(f"""{name} is running
  run something   t3os ssh {name} COMMAND
  copy a project  rsync -a -e "t3os ssh" ~/Code/PROJECT {name}:Code/
  see a server    t3os ssh -N -L 3000:localhost:3000 {name}
  delete it       t3os stop {name}""")


def start_vm(args, folder):
    name, memory = args.name, f"{args.memory}G"
    os.mkdir(folder, mode=0o700)
    print("Building a copy of this machine from its configuration. The first time takes some minutes.", flush=True)
    flake, _, machine = args.flake.partition("#")
    if os.path.exists(flake):
        flake = f"path:{os.path.realpath(flake)}"
    # The link keeps the garbage collection away from what the copy runs.
    if subprocess.run(["nix", "build", "--out-link", f"{folder}/system",
                       f"{flake}#nixosConfigurations.{machine or socket.gethostname()}.config.system.build.vm"]).returncode:
        sys.exit("The configuration does not build, see above.")
    subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "t3os-vm", "-f", f"{folder}/key"], check=True)
    with socket.socket() as free:
        free.bind(("127.0.0.1", 0))
        port = free.getsockname()[1]
    with open(f"{folder}/port", "w") as f:
        f.write(str(port))
    # Only these, because the script of NixOS also takes folders to share and options from the environment.
    settings = {"PATH": os.environ["PATH"], "T3OS_VM_PORT": port, "NIX_DISK_IMAGE": f"{folder}/disk.qcow2",
                "TMPDIR": folder, "USE_TMPDIR": 1, "SHARED_DIR": f"{folder}/xchg", "QEMU_NET_OPTS": "",
                # The shared folders need the memory as an object of the same size.
                "QEMU_OPTS": f"-m {memory} -object memory-backend-memfd,id=t3os,size={memory},share=on -machine memory-backend=t3os"}
    unit = start(name, glob.glob(f"{folder}/system/bin/run-*-vm"), args.keep, f"--description={VM}", f"--working-directory={os.path.expanduser('~')}",
                 *(f"--setenv={key}={value}" for key, value in settings.items()),
                 # It runs in the home folder, whose path can have a space in it.
                 f"--property=ExecStopPost={shutil.which('rm')} -rf {VMS}/{name}")
    deadline = time.monotonic() + VM_WAIT
    while True:
        with contextlib.suppress(subprocess.TimeoutExpired):
            if subprocess.run([*SSH, "-o", "ConnectTimeout=5", name, "true"], stdin=subprocess.DEVNULL, capture_output=True,
                              timeout=20).returncode == 0:
                return
        stop_if_failed(name, unit)
        if time.monotonic() > deadline:
            sys.exit(f"{name} did not answer for {VM_WAIT // 60} minutes, so it is deleted. t3os logs {name} shows what it did.")
        time.sleep(1)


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
        name = unit["unit"][len(PREFIX):-8]
        where = f"t3os ssh {name}" if info["Description"] == VM else " ".join(others or here) or "-"
        print(f"{name:16} {where:30} {duration(age):>7}  {state:16} {info['WorkingDirectory']}")


def browser():
    if show("t3os-browser.service")["ActiveState"] != "active":
        sys.exit("It does not run. Set t3os.browser.signedIn = true in the configuration to have one.")
    tunnel = f"ssh -N -L 5999:localhost:5999 {getpass.getuser()}@{socket.gethostname()}, then vnc://localhost:5999"
    # T3OS's tools know if the port leads to the screen, and the name of this machine in the tailnet.
    sys.path.append("/run/current-system/sw/lib/t3os")
    from desktop_mcp import tailnet_host
    if host := tailnet_host(5999):
        print(f"Sign in here    vnc://{host}:5999 on your tailnet")
        print(f"  without one   {tunnel}")
    else:
        print(f"Sign in here    {tunnel}")
    print("VNC password    ~/.config/t3os/vnc-password on this machine")
    print("Agents connect  http://localhost:9222")


def main():
    command, args = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    if command == "run" and args not in ([], ["--help"]):
        run(args)
    elif command == "vm" and args not in ([], ["--help"]):
        vm(args)
    elif command == "ssh" and args not in ([], ["--help"]):
        os.execvp("ssh", [*SSH, *args])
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
