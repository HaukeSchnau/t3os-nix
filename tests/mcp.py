import base64
import glob
import json
import os
import subprocess
import time

MCP = ["/run/current-system/sw/bin/python3", "/run/current-system/sw/lib/t3os/desktop_mcp.py"]
HOOK = "/run/current-system/sw/lib/t3os/agent-shell.sh"


class Session:
    def __init__(self, key):
        self.env = {**os.environ, "CLAUDE_CODE_SESSION_ID": key, "T3OS_AGENT": "claude", "BASH_ENV": HOOK}
        self.server = subprocess.Popen(MCP, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=self.env)
        self.id = 0

    def tool(self, name, **arguments):
        self.id += 1
        request = {"jsonrpc": "2.0", "id": self.id, "method": "tools/call",
                   "params": {"name": name, "arguments": arguments}}
        self.server.stdin.write(json.dumps(request) + "\n")
        self.server.stdin.flush()
        result = json.loads(self.server.stdout.readline())["result"]
        assert not result.get("isError"), result
        return result["content"]

    def shell(self, command):
        return subprocess.run(["bash", "-c", command], env=self.env, capture_output=True, text=True,
                              check=True).stdout.strip()

    def close(self):
        self.server.stdin.close()
        self.server.wait(10)


def until(what, check, seconds=60):
    deadline = time.monotonic() + seconds
    while not (value := check()):
        assert time.monotonic() < deadline, f"timed out: {what}"
        time.sleep(0.5)
    return value


one, two = Session("session-one"), Session("session-two")
assert one.shell("echo $DISPLAY") == "", "a shell has a display before its session has a screen"

assert "downloads in ~/Downloads/screen-1/." in one.tool("screen_info")[0]["text"]
two.tool("screen_info")
displays = one.shell("echo $DISPLAY"), two.shell("echo $DISPLAY")
assert displays == (":101", ":102"), displays

one.shell("tmux new-session -d sleep 600")
subprocess.run(["tmux", "new-session", "-d", "env >/tmp/job; exec sleep 600"], check=True)
job = until("a job in tmux starts", lambda: os.path.exists("/tmp/job") and open("/tmp/job").read())
assert "session-one" not in job, "somebody else's job in tmux belongs to the agent that started tmux first"

one.tool("open_url", url="file:///etc/test/page.html")
title = until("Chrome shows the page",
              lambda: next((w for w in one.tool("windows")[0]["text"].splitlines() if "hello from the page" in w), None))
assert "hello from the page" not in two.tool("windows")[0]["text"], "a window is on the wrong screen"

two.shell("setsid -f xterm -T mine -e sleep 600 >/dev/null 2>&1")  # a shell prompt changes the title
until("a program from the shell is on the session's screen", lambda: "mine" in two.tool("windows")[0]["text"])

two.shell("setsid -f xdg-open file:///etc/test/other.html >/dev/null 2>&1")
until("a link from a program opens on the session's screen", lambda: "hello from the other page" in two.tool("windows")[0]["text"])

one.tool("click", x=700, y=450)
image = base64.b64decode(one.tool("screenshot")[0]["data"])
assert image.startswith(b"\x89PNG") and len(image) > 10_000, len(image)
with open("/tmp/screen.png", "wb") as file:
    file.write(image)

one.close()
until("the first screen waits for its session", lambda: glob.glob("/tmp/t3os-spaces/by-key/session-one.*"))
two.close()
back = Session("session-one")
back.tool("screen_info")
assert back.shell("echo $DISPLAY") == displays[0], "a session that comes back got another screen"
assert "hello from the page" in back.tool("windows")[0]["text"], "a session that comes back lost its windows"
back.close()
print("window:", title)
