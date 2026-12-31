"""Stand-in for the DSi app: sends a drawing session to an AetherShell hub.

It sends the same requests as the DSi app (source/main.cpp and
source/network.cpp): plain HTTP/1.1 over TCP, the same headers, the same frame
format and the same time limits. Use it to work on the hub, the worker and the
iOS app without a Nintendo DSi.

usage:
  python tools/fake_dsi.py                         a hub on this computer, 3 frames
  python tools/fake_dsi.py --frames 5              a longer animation
  python tools/fake_dsi.py --file drawing.txt      your own frames, one per line
  python tools/fake_dsi.py --host abcd-1234.ngrok-free.app --port 80 --key KEY

The key is taken from --key, or else from hub/aethershell-key.txt, which the
hub creates the first time it starts.

A frame is a list of "x,y;" points on the 256x192 touch screen, where "255,255;"
lifts the pen, exactly as the DSi sends it. In a --file, each line is one
frame; empty lines and lines starting with # are skipped.

Only the Python standard library is needed (Python 3.10 or newer).
"""
import argparse
import math
import os
import socket
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KEY_FILE = os.path.join(ROOT, "hub", "aethershell-key.txt")

# The same limits as the DSi app (source/main.cpp).
PEN_LIFT = (255, 255)
MAX_POINTS = 16000
REQUEST_TIMEOUT = 15
DONE_TIMEOUT = 75


def on_canvas(x, y):
    """The drawing area of the DSi app; touches outside it are not recorded."""
    return 3 <= x <= 252 and 3 <= y <= 188


def demo_frame(index, count):
    """A ball bouncing over the ground: a circle and a line, as two strokes."""
    t = index / (count - 1) if count > 1 else 0.0
    cx = round(40 + 176 * t)
    cy = round(150 - 60 * math.sin(math.pi * t))
    points = []
    for step in range(0, 361, 6):
        a = math.radians(step)
        points.append((round(cx + 18 * math.cos(a)), round(cy + 18 * math.sin(a))))
    points.append(PEN_LIFT)
    points += [(x, 172) for x in range(10, 247, 4)]
    points.append(PEN_LIFT)
    return points


def parse_frame(line, number):
    """Reads a frame in the DSi's format, "x,y;x,y;255,255;"."""
    points = []
    for token in line.strip().split(";"):
        if not token.strip():
            continue
        try:
            x, y = (int(v) for v in token.split(","))
        except ValueError:
            sys.exit(f"Frame {number}: '{token}' is not a point in the form x,y")
        if (x, y) != PEN_LIFT and not on_canvas(x, y):
            sys.exit(f"Frame {number}: {x},{y} is outside the drawing area (x 3-252, y 3-188)")
        points.append((x, y))
    return points


def frame_body(points):
    """The request body the DSi sends: drawn points only, ending with a pen lift."""
    kept = []
    for p in points:
        if p != PEN_LIFT and not on_canvas(*p):
            continue
        if kept and kept[-1] == p:
            continue  # the DSi records a point only when the pen moves
        kept.append(p)
    if not kept or kept[-1] != PEN_LIFT:
        kept.append(PEN_LIFT)
    if len(kept) > MAX_POINTS:
        sys.exit(f"A frame can have at most {MAX_POINTS} points, as on the DSi; this one has {len(kept)}")
    return "".join(f"{x},{y};" for x, y in kept)


def unchunk(body):
    """Decodes a body sent with Transfer-Encoding: chunked."""
    out = b""
    while body:
        size_line, _, rest = body.partition(b"\r\n")
        size = int(size_line.split(b";")[0], 16)
        if size == 0:
            break
        out += rest[:size]
        body = rest[size + 2:]
    return out


def http_request(host, port, key, path, body, timeout):
    """Sends a POST exactly as source/network.cpp does. Returns (status, body)."""
    request = f"POST {path} HTTP/1.1\r\nHost: {host}"
    if port != 80:
        request += f":{port}"
    request += "\r\n"
    if key:
        request += f"Authorization: Bearer {key}\r\n"
    if body:
        request += "Content-Type: text/plain\r\n"
    # A POST always says how long its body is, even when it has none.
    request += f"Content-Length: {len(body.encode())}\r\nConnection: close\r\n\r\n{body}"

    deadline = time.monotonic() + timeout
    with socket.create_connection((host, port), timeout=timeout) as sock:
        sock.sendall(request.encode())
        data = b""
        while True:
            sock.settimeout(max(0.1, deadline - time.monotonic()))
            chunk = sock.recv(8192)
            if not chunk:
                break
            data += chunk

    head, _, raw = data.partition(b"\r\n\r\n")
    lines = head.decode("latin-1").split("\r\n")
    if not lines[0].startswith("HTTP/1."):
        raise ConnectionError("the server did not send an HTTP response")
    status = int(lines[0].split()[1])
    headers = {k.strip().lower(): v.strip() for k, _, v in (h.partition(":") for h in lines[1:])}
    if headers.get("transfer-encoding", "").lower() == "chunked":
        raw = unchunk(raw)
    return status, raw.decode("utf-8", errors="replace")


def main():
    parser = argparse.ArgumentParser(description="Send a drawing session to an AetherShell hub, as the DSi app does.")
    parser.add_argument("--host", default="localhost", help="the hub's address (default: localhost)")
    parser.add_argument("--port", type=int, default=8080, help="the hub's port (default: 8080; 80 for an ngrok address)")
    parser.add_argument("--key", help="the hub key (default: read from hub/aethershell-key.txt)")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--frames", type=int, default=3, help="frames of the built-in animation (default: 3)")
    group.add_argument("--file", help="a text file with one frame per line, in the DSi's x,y; format")
    args = parser.parse_args()

    key = args.key
    if key is None:
        if not os.path.exists(KEY_FILE):
            sys.exit(f"No key: pass --key, or start the hub once so that it creates {KEY_FILE}")
        with open(KEY_FILE, encoding="utf-8") as f:
            key = f.read().strip()

    if args.file:
        with open(args.file, encoding="utf-8") as f:
            lines = [l for l in f if l.strip() and not l.lstrip().startswith("#")]
        frames = [parse_frame(l, n) for n, l in enumerate(lines, 1)]
    else:
        if args.frames < 1:
            sys.exit("--frames must be at least 1")
        frames = [demo_frame(i, args.frames) for i in range(args.frames)]
    if not frames:
        sys.exit("No frames to send")

    def send(path, body, timeout):
        try:
            status, text = http_request(args.host, args.port, key, path, body, timeout)
        except socket.gaierror:
            sys.exit(f"Could not find {args.host}. Check the address.")
        except (ConnectionRefusedError, TimeoutError, socket.timeout, ConnectionError, OSError) as e:
            sys.exit(f"{path}: could not reach {args.host}:{args.port} ({e})")
        if status != 200:
            sys.exit(f"{path}: the hub answered {status}: {text.strip()}")
        return text

    session = send("/session/new", "", REQUEST_TIMEOUT).strip()
    print(f"Session {session} started.")
    for n, points in enumerate(frames, 1):
        send("/session/frame", frame_body(points), REQUEST_TIMEOUT)
        print(f"Frame {n} stored.")
    print("Making the animation. This can take up to a minute.")
    print(send("/session/done", "", DONE_TIMEOUT).strip())


if __name__ == "__main__":
    main()
