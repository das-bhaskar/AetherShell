"""Launcher smoke test, run by CI on Linux, macOS and Windows.

Runs this platform's launcher with stand-in ngrok and cloudflared programs,
so no real tunnel is ever opened, and checks:

  1. First run: from a clean checkout, creates the Python environment and
     builds the hub; from a release folder, uses its prebuilt hub and worker.
     Then reports both tunnel addresses, writes CONNECTION_INFO.txt, serves a
     full DS session (two frames, /session/done, results and image on the iOS
     port), and Ctrl+C stops everything it started.
  2. A tunnel that never reports an address fails within the timeout, names
     that tunnel, and leaves nothing running.
  3. A port already in use is reported through the platform's wrapper script
     with a non-zero exit, and the program holding the port keeps running.

usage: python .github/launcher-test/smoke.py                   (the checkout, source mode)
       python .github/launcher-test/smoke.py --release FOLDER    (an extracted release, release mode)
"""
import http.client
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time

WIN = os.name == "nt"
MAC = sys.platform == "darwin"
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
RELEASE = len(sys.argv) == 3 and sys.argv[1] == "--release"
assert RELEASE or len(sys.argv) == 1, __doc__
# The folder holding the Start_ scripts, and the one the hub and worker run in.
HUB = os.path.abspath(sys.argv[2]) if RELEASE else os.path.join(ROOT, "hub")
RUN = os.path.join(HUB, "backend") if RELEASE else HUB
LOGS = os.path.join(RUN, "logs")
WORK = tempfile.mkdtemp(prefix="aethershell-smoke-")
FAKE = os.path.join(WORK, "bin")
failures = []
# Logs can hold any character (a byte order mark, the QR code); never let
# printing them end the test on a console with a narrow code page.
sys.stdout.reconfigure(encoding="utf-8", errors="replace")


def log(msg):
    print(msg, flush=True)


def check(name, cond, detail=""):
    log(f"  {'ok  ' if cond else 'FAIL'} {name}" + (f" - {detail}" if detail else ""))
    if not cond:
        failures.append(name)
    return cond


def port_busy(port):
    s = socket.socket()
    s.settimeout(0.5)
    try:
        return s.connect_ex(("127.0.0.1", port)) == 0
    finally:
        s.close()


def request(port, method, path, body=None, key=None):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=60)
    headers = {"Authorization": f"Bearer {key}"} if key else {}
    c.request(method, path, body=body, headers=headers)
    r = c.getresponse()
    data = r.read()
    c.close()
    return r.status, r.getheader("Content-Type"), data


def our_processes():
    """Processes started from this checkout or from the stand-in folder."""
    me = os.getpid()
    rows = []
    if WIN:
        # Without PowerShell 7's module folders (inherited from the CI shell),
        # which stop Windows PowerShell from loading Get-CimInstance.
        env = {k: v for k, v in os.environ.items() if k.upper() != "PSMODULEPATH"}
        out = subprocess.run(
            ["powershell", "-NoProfile", "-Command",
             "Get-CimInstance Win32_Process | ForEach-Object { \"$($_.ProcessId)`t$($_.Name)`t$($_.CommandLine)\" }"],
            capture_output=True, text=True, errors="replace", env=env, check=True).stdout
        assert "python" in out.lower(), "the process list does not include this test"
        for line in out.splitlines():
            parts = line.split("\t", 2)
            if len(parts) != 3 or not parts[0].strip().isdigit():
                continue
            pid, name, cmd = int(parts[0]), parts[1].lower(), parts[2]
            if pid != me and (HUB.lower() in cmd.lower() or name in ("ngrok.exe", "cloudflared.exe")):
                rows.append((pid, f"{name} {cmd}"))
    else:
        out = subprocess.run(["ps", "-A", "-o", "pid=", "-o", "command="], capture_output=True, text=True).stdout
        for line in out.splitlines():
            pid, _, cmd = line.strip().partition(" ")
            if int(pid) != me and (HUB in cmd or FAKE in cmd) and not cmd.startswith("ps "):
                rows.append((int(pid), cmd))
    return rows


def nothing_left(tag):
    rows = []
    for _ in range(10):  # allow a few seconds for exits to be reaped
        rows = our_processes()
        if not rows:
            break
        time.sleep(1)
    check(f"{tag}: no launcher process left running", not rows, "; ".join(f"{p} {c[:120]}" for p, c in rows))
    busy = [p for p in (8080, 8443, 5001) if port_busy(p)]
    check(f"{tag}: ports 8080, 8443 and 5001 are free", not busy, str(busy))


def kill_leftovers():
    for pid, _ in our_processes():
        if WIN:
            subprocess.run(["taskkill", "/PID", str(pid), "/T", "/F"], capture_output=True)
        else:
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass


# ----------------------------------------------------------------------- setup
os.makedirs(FAKE)
if WIN:
    csc = os.path.join(os.environ["WINDIR"], "Microsoft.NET", "Framework64", "v4.0.30319", "csc.exe")
    for name in ("ngrok", "cloudflared"):
        subprocess.run([csc, "/nologo", f"/out:{os.path.join(FAKE, name + '.exe')}", os.path.join(HERE, "FakeTunnel.cs")],
                       check=True)
else:
    for name in ("ngrok", "cloudflared"):
        shutil.copy(os.path.join(HERE, "fake_tunnel.py"), os.path.join(FAKE, name))
        os.chmod(os.path.join(FAKE, name), 0o755)

NGROK_CFG = os.path.join(WORK, "ngrok.yml")
with open(NGROK_CFG, "w") as f:
    f.write('version: "3"\nagent:\n  authtoken: placeholder-for-the-smoke-test\n')

BASE_ENV = dict(os.environ)
BASE_ENV["PATH"] = FAKE + os.pathsep + os.environ["PATH"]
BASE_ENV["FAKE_NGROK_CFG"] = NGROK_CFG
BASE_ENV["AETHERSHELL_NO_OPEN"] = "1"
for name in ("ngrok", "cloudflared"):
    found = shutil.which(name, path=BASE_ENV["PATH"])
    assert found and os.path.dirname(os.path.abspath(found)) == FAKE, f"{name} resolves to {found}, not the stand-in"
for port in (8080, 8443, 5001):
    assert not port_busy(port), f"port {port} is busy before the test"
log(f"stand-in tunnels in {FAKE}; {'release folder' if RELEASE else 'checkout'} at {HUB}")
if not WIN:
    t = time.time()
    subprocess.run(["ps", "-A", "-o", "pid=", "-o", "ppid="], capture_output=True)
    log(f"(one ps call takes {time.time() - t:.2f}s on this machine)")


class Launcher:
    def __init__(self, tag, wrapper=False, **extra_env):
        self.tag = tag
        self.out = os.path.join(WORK, tag + ".out")
        env = dict(BASE_ENV)
        env.update(extra_env)
        kw = dict(cwd=ROOT, env=env, stdin=subprocess.DEVNULL, stdout=open(self.out, "w"), stderr=subprocess.STDOUT)
        if WIN:
            if wrapper:
                cmd = ["cmd", "/d", "/c", os.path.join(HUB, "Start_Windows.bat")]
            else:
                cmd = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                       os.path.join(HUB, "launcher", "launch.ps1")]
            kw["creationflags"] = subprocess.CREATE_NEW_CONSOLE   # its own console, so Ctrl+C reaches only it
        else:
            script = "Start_Mac.command" if MAC else "Start_Linux.sh"
            cmd = ["bash", os.path.join(HUB, script)]
            kw["start_new_session"] = True                         # its own process group, like a terminal tab
        self.t0 = time.time()
        self.p = subprocess.Popen(cmd, **kw)

    def text(self):
        with open(self.out, encoding="utf-8", errors="replace") as f:
            return f.read()

    def wait_for(self, pattern, timeout):
        end = time.time() + timeout
        while time.time() < end:
            if re.search(pattern, self.text()):
                return True
            if self.p.poll() is not None:
                return bool(re.search(pattern, self.text()))
            time.sleep(1)
        return False

    def ctrl_c(self):
        if not check(f"{self.tag}: launcher still running when Ctrl+C is sent", self.p.poll() is None,
                     f"exited with code {self.p.returncode}"):
            return
        if WIN:
            # Attach a helper to the launcher's console and send Ctrl+C to it.
            helper = ("import ctypes, sys, time\n"
                      "k = ctypes.WinDLL('kernel32', use_last_error=True)\n"
                      "k.FreeConsole()\n"
                      "if not k.AttachConsole(int(sys.argv[1])): sys.exit('AttachConsole failed: %d' % ctypes.get_last_error())\n"
                      "k.SetConsoleCtrlHandler(None, True)\n"
                      "if not k.GenerateConsoleCtrlEvent(0, 0): sys.exit('GenerateConsoleCtrlEvent failed: %d' % ctypes.get_last_error())\n"
                      "time.sleep(1)\n")
            r = subprocess.run([sys.executable, "-c", helper, str(self.p.pid)],
                               creationflags=subprocess.DETACHED_PROCESS, capture_output=True, text=True)
            check(f"{self.tag}: Ctrl+C delivered", r.returncode == 0, r.stderr.strip())
        else:
            os.killpg(self.p.pid, signal.SIGINT)

    def wait_exit(self, timeout):
        try:
            return self.p.wait(timeout)
        except subprocess.TimeoutExpired:
            return None

    def dump(self):
        log(f"----- {self.tag} launcher output -----")
        log(self.text())
        for name in ("hub.log", "worker.log", "setup.log"):
            path = os.path.join(LOGS, name)
            if os.path.exists(path):
                with open(path, encoding="utf-8", errors="replace") as f:
                    lines = f.read().splitlines()
                log(f"----- {self.tag} {name} (last 40 lines) -----")
                log("\n".join(lines[-40:]))


# ------------------------------------------------- 1. first run, session, Ctrl+C
log(f"1. first run from {'a release folder' if RELEASE else 'a clean checkout'}")
run = Launcher("first-run")
online = run.wait_for(r"AETHERSHELL IS NOW ONLINE", 1200)
out = run.text()
check("first-run: online", online, f"after {time.time() - run.t0:.0f}s")
if RELEASE:
    check("first-run: release mode, using the prebuilt hub and worker",
          "Mode: release (" in out and "Using the prebuilt hub in backend" in out
          and "Creating the Python environment" not in out and "Building the hub" not in out)
else:
    check("first-run: created the Python environment, installed packages, built the hub",
          all(s in out for s in ("Creating the Python environment", "Installing Python packages", "Building the hub")))
if online:
    info_path = os.path.join(HUB, "CONNECTION_INFO.txt")
    with open(info_path, encoding="utf-8-sig") as f:
        info = f.read().replace("\r\n", "\n")
    qr_rows = [l for l in info.splitlines() if "█" in l]
    key_path = os.path.join(RUN, "aethershell-key.txt")
    key = open(key_path, encoding="utf-8").read().strip() if os.path.exists(key_path) else ""
    check("first-run: the hub created its key", bool(re.fullmatch(r"[a-z0-9]{12}", key)), key_path)
    check("first-run: CONNECTION_INFO.txt has the DS settings, key, iPhone URL, ID and QR code",
          bool(key) and f"SERVER_HOST=fakeabc123.ngrok-free.app\nSERVER_PORT=80\nSERVER_KEY={key}\n" in info
          and f"press SELECT and type: fakeabc123\nThen the key: {key}\n" in info
          and "URL: https://fake-quiet-test-words.trycloudflare.com" in info
          and "ID:  fake-quiet-test-words" in info and f"Key: {key} " in info
          and len(qr_rows) >= 20, f"{len(qr_rows)} QR rows")

    refused = [request(port, method, path)[0] for port in (8080, 8443)
               for method, path in (("GET", "/session/latest"), ("POST", "/session/new"), ("GET", "/output/x.png"))]
    wrong = request(8443, "GET", "/session/latest", key="wrongkey1234")[0]
    old_get = request(8080, "GET", "/session/new", key=key)[0]
    check("first-run: requests without the right key are refused, and GET /session/new is not allowed",
          refused == [401] * 6 and wrong == 401 and old_get == 405, f"{refused} {wrong} {old_get}")

    status, _, sid = request(8080, "POST", "/session/new", key=key)
    sid = sid.decode()
    stored = [request(8080, "POST", "/session/frame", body, key=key)[2] for body in
              (b"10,10;20,15;30,20;255,255", b"40,40;60,60;80,70;255,255")]
    status, _, done = request(8080, "POST", "/session/done", key=key)
    result = json.loads(done)
    check("first-run: POST /session/done returns the result",
          bool(re.fullmatch(r"[a-f0-9]{8}", sid)) and stored == [b"Stored", b"Stored"] and status == 200
          and result.get("status") == "success" and result.get("ai_description") == "AI Offline",
          done.decode()[:100])
    _, _, again = request(8443, "GET", f"/session/results/{sid}", key=key)
    image = result["images"][0] if result.get("images") else ""
    status, ctype, png = request(8443, "GET", f"/output/{image}", key=key)
    check("first-run: results and rendered image are served on the iOS port",
          again == done and status == 200 and ctype == "image/png" and png[:8] == b"\x89PNG\r\n\x1a\n",
          f"{image} -> {status} {ctype}")

run.ctrl_c()
code = run.wait_exit(60)
check("first-run: Ctrl+C stops the launcher", code is not None, f"exit code {code}")
check("first-run: PID file removed", not os.path.exists(os.path.join(LOGS, "aethershell.pids")))
nothing_left("first-run")
if failures:
    run.dump()
kill_leftovers()

# ------------------------------------------------- 2. tunnel never reports
log("2. cloudflared never reports an address (25 s timeout)")
before = len(failures)
run = Launcher("timeout", FAKE_CF_SILENT="1", AETHERSHELL_TUNNEL_TIMEOUT="25")
code = run.wait_exit(300)
out = run.text()
check("timeout: exits 1 naming cloudflared and not ngrok",
      code == 1 and "did not finish within 25 seconds" in out
      and "cloudflared (the iPhone tunnel) did not report" in out and "ngrok (the DS tunnel) did not" not in out,
      f"exit code {code} after {time.time() - run.t0:.0f}s")
nothing_left("timeout")
if len(failures) > before:
    run.dump()
kill_leftovers()

# ------------------------------------------------- 3. port in use, via the wrapper
log("3. port 8443 already in use, started through the platform wrapper")
before = len(failures)
blocker = subprocess.Popen([sys.executable, "-c",
                            "import socket, time\n"
                            "s = socket.socket(); s.bind(('127.0.0.1', 8443)); s.listen(); time.sleep(600)"])
time.sleep(2)
run = Launcher("port-in-use", wrapper=True)
code = run.wait_exit(300)
out = run.text()
check("port-in-use: exits non-zero and names port 8443", code not in (None, 0) and "Port 8443 is already in use" in out,
      f"exit code {code}")
check("port-in-use: the program holding the port is still running", blocker.poll() is None)
check("port-in-use: nothing was started", "Starting the vision worker" not in out)
if WIN:
    check("port-in-use: the .bat keeps the reason on screen", "AetherShell stopped. The message above says why." in out)
blocker.kill()
blocker.wait()
nothing_left("port-in-use")
if len(failures) > before:
    run.dump()
kill_leftovers()

log("")
if failures:
    log(f"{len(failures)} check(s) failed: {failures}")
    sys.exit(1)
log("all checks passed")
