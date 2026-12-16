#!/usr/bin/env python3
# Stand-in for ngrok and cloudflared in the launcher smoke test (macOS, Linux).
# Installed under both names; prints the line the real tool prints when its
# tunnel is up, then stays running like the real tool. No network is used.
#   FAKE_NGROK_CFG     path reported by `ngrok config check`
#   FAKE_NGROK_SILENT  ngrok never reports an address
#   FAKE_CF_SILENT     cloudflared never reports an address
import os
import sys
import time

name = os.path.basename(sys.argv[0])
args = sys.argv[1:]

if name == "ngrok" and args[:2] == ["config", "check"]:
    cfg = os.environ.get("FAKE_NGROK_CFG", "")
    if cfg:
        print("Valid configuration file at " + cfg)
        sys.exit(0)
    print("ERROR: no configuration file")
    sys.exit(1)

if name == "ngrok":
    if not os.environ.get("FAKE_NGROK_SILENT"):
        print('t=0 lvl=info msg="started tunnel" obj=tunnels name=command_line '
              'addr=http://localhost:8080 url=http://fakeabc123.ngrok-free.app', flush=True)
elif not os.environ.get("FAKE_CF_SILENT"):
    print("2026-01-01T00:00:00Z INF |  https://fake-quiet-test-words.trycloudflare.com  |", flush=True)

time.sleep(3600)
