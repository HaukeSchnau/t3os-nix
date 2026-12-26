"""A website sets a cookie in the shared browser. After a restart of the browser, it still gets it back."""
import http.server
import subprocess
import threading
import time
import urllib.request

seen = []


class Website(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/account":
            seen.append(self.headers.get("Cookie", ""))
        self.send_response(200)
        self.send_header("Set-Cookie", "remembered=yes; Max-Age=86400")
        self.send_header("Set-Cookie", "session=open")
        self.end_headers()

    def log_message(self, *_):
        pass


def visit():
    """Opens the page in the shared browser and returns the cookies that it sent."""
    before = len(seen)
    for _ in range(60):
        try:
            request = urllib.request.Request("http://127.0.0.1:9222/json/new?http://localhost:8099/account", method="PUT")
            urllib.request.urlopen(request, timeout=5).read()
            break
        except OSError:
            time.sleep(1)
    for _ in range(60):
        if len(seen) > before:
            return seen[before]
        time.sleep(0.5)
    raise SystemExit("the browser did not open the page")


threading.Thread(target=http.server.ThreadingHTTPServer(("127.0.0.1", 8099), Website).serve_forever, daemon=True).start()
first = visit()
assert first == "", first
time.sleep(2)
subprocess.run(["systemctl", "--user", "restart", "t3os-browser"], check=True)
second = visit()
assert "remembered=yes" in second and "session=open" in second, second
print("after the restart, the website got:", second)
