"""Checks a built vision_engine executable, run by CI on each platform.

Places the executable as a release folder does (backend/vision_engine, with
.env in the folder above), starts it from another directory, and checks:

  1. It listens on port 5001, renders a session's frames to PNG files in
     static/output/ next to the executable, and answers "AI Offline" when
     there is no .env.
  2. It refuses a malformed request with 400.
  3. With a placeholder GEMINI_API_KEY in .env, it reads the key and calls
     Gemini, which refuses the key: the answer is "?" and the log shows that
     Gemini was reached, so the packaged Gemini client works. No real key is
     used.
  4. Stopping it frees port 5001.

usage: python .github/release/check_worker.py path/to/vision_engine[.exe]
"""
import http.client
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time

WIN = os.name == "nt"
failures = []


def log(msg):
    print(msg, flush=True)


def check(name, cond, detail=""):
    log(f"  {'ok  ' if cond else 'FAIL'} {name}" + (f" - {detail}" if detail else ""))
    if not cond:
        failures.append(name)
    return cond


def port_busy():
    s = socket.socket()
    s.settimeout(0.5)
    try:
        return s.connect_ex(("127.0.0.1", 5001)) == 0
    finally:
        s.close()


def post(payload):
    c = http.client.HTTPConnection("127.0.0.1", 5001, timeout=60)
    c.request("POST", "/process_vram", body=json.dumps(payload), headers={"Content-Type": "application/json"})
    r = c.getresponse()
    data = r.read()
    c.close()
    return r.status, json.loads(data)


def start(exe, folder, tag):
    out = open(os.path.join(folder, tag + ".log"), "w")
    # Without GEMINI_API_KEY in the environment, so the key can come only from .env.
    env = {k: v for k, v in os.environ.items() if k != "GEMINI_API_KEY"}
    p = subprocess.Popen([exe], cwd=folder, env=env, stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT)
    end = time.time() + 120
    while time.time() < end and p.poll() is None and not port_busy():
        time.sleep(0.5)
    return p, out


def stop(p, out, tag):
    if WIN:
        # The executable unpacks itself and runs as a child process; stop both.
        subprocess.run(["taskkill", "/PID", str(p.pid), "/T", "/F"], capture_output=True)
    else:
        p.terminate()
    try:
        p.wait(30)
    except subprocess.TimeoutExpired:
        p.kill()
    out.close()
    end = time.time() + 15
    while time.time() < end and port_busy():
        time.sleep(0.5)
    check(f"{tag}: stopping it frees port 5001", not port_busy())


def read(folder, tag):
    with open(os.path.join(folder, tag + ".log"), encoding="utf-8", errors="replace") as f:
        return f.read()


exe_src = os.path.abspath(sys.argv[1])
assert os.path.isfile(exe_src), f"{exe_src} not found"
assert not port_busy(), "port 5001 is busy before the test"
root = tempfile.mkdtemp(prefix="aethershell-worker-")
backend = os.path.join(root, "backend")
os.makedirs(backend)
exe = os.path.join(backend, os.path.basename(exe_src))
shutil.copy2(exe_src, exe)
output = os.path.join(backend, "static", "output")
log(f"executable at {exe}")

# ----------------------------------------------------------- 1 and 2: no .env
log("1. a session without .env")
p, out = start(exe, root, "no-env")
if check("no-env: listening on port 5001", p.poll() is None and port_busy(), f"exit code {p.poll()}"):
    t = time.time()
    status, result = post({"session_id": "abcd1234", "frames": ["10,10;20,20;255,255;30,30;", "40,40;60,60;"]})
    names = result.get("images", [])
    files = [os.path.join(output, n) for n in names]
    pngs = [open(f, "rb").read(8) == b"\x89PNG\r\n\x1a\n" for f in files if os.path.exists(f)]
    check("no-env: renders both frames next to the executable and answers AI Offline",
          status == 200 and result.get("status") == "success" and result.get("ai_description") == "AI Offline"
          and names == ["abcd1234_frame_0.png", "abcd1234_frame_1.png"] and pngs == [True, True],
          f"{status} {result} in {time.time() - t:.1f}s")
    log("2. a malformed request")
    status, result = post({"session_id": "../x", "frames": ["10,10;"]})
    check("bad-request: refused with 400", status == 400 and result == {"error": "Invalid session_id"}, f"{status} {result}")
stop(p, out, "no-env")
if failures:
    log(read(root, "no-env"))

# ----------------------------------------------------------- 3: a placeholder key
log("3. a placeholder key in .env, one folder above the executable")
before = len(failures)
with open(os.path.join(root, ".env"), "w") as f:
    f.write("GEMINI_API_KEY=placeholder-key-for-the-ci-check\n")
p, out = start(exe, root, "with-env")
if check("with-env: listening on port 5001", p.poll() is None and port_busy(), f"exit code {p.poll()}"):
    status, result = post({"session_id": "beef5678", "frames": ["10,10;50,50;"]})
    text = read(root, "with-env")
    log("".join(f"  | {line}\n" for line in text.splitlines() if "Gemini Vision Error" in line)[:600])
    check("with-env: reads the key and reaches Gemini, which refuses it",
          status == 200 and result.get("ai_description") == "?" and "Gemini Vision Error" in text
          and "No module named" not in text and "ImportError" not in text,
          f"{status} {result}")
stop(p, out, "with-env")
if len(failures) > before:
    log(read(root, "with-env"))

shutil.rmtree(root, ignore_errors=True)
log("")
if failures:
    log(f"{len(failures)} check(s) failed: {failures}")
    sys.exit(1)
log("all checks passed")
