# Architecture

AetherShell carries a drawing from a Nintendo DSi, over the public internet, to an iPhone that displays it in augmented reality. This document describes the parts of the system, how a drawing moves through them, and the constraints that fix the transport design.

## Components

| Component | Location | Technology | Role |
|---|---|---|---|
| DS app | `source/`, `include/` | C++, libnds, dswifi | Records touchscreen strokes and sends them over Wi-Fi |
| Hub | `hub/src/` | Java 21, Spring Boot | Receives frames, starts both tunnels, coordinates the worker, serves results |
| Worker | `hub/app.py`, `hub/renderer.py`, `hub/analyzer.py` | Python, Flask, Pillow, google-genai | Renders frames to PNG and classifies the drawing with Gemini |
| iOS app | `iAetherShell/` | Swift, SwiftUI, ARKit | Connects by QR code, downloads the frames and animates them in AR |
| Launchers | `hub/Start_*`, `hub/launcher/` | bash, PowerShell | Prepare and start the hub and worker, and stop everything on exit |

```
 Nintendo DSi                                                    iPhone / iPad
      |                                                                ^
      | plain HTTP, port 80                                            | HTTPS
      v                                                                |
 ngrok tunnel (ephemeral, --scheme http)            cloudflared quick tunnel
      |                                                                ^
      v                                                                |
  hub :8080  ------------------  same Spring Boot hub  -------------  hub :8443
      |
      | HTTP, localhost only
      v
  worker 127.0.0.1:5001  -->  PNG files in hub/static/output/  -->  served by the hub at /output/
```

The hub runs on the user's computer. It starts both tunnels itself (`ngrok http 8080 --scheme http` and `cloudflared tunnel --url http://localhost:8443`) and prints the DS configuration and the iPhone QR code once each tunnel reports its address. Both include the hub's key (see Security posture). It stops both tunnels when it shuts down, including after a failed start. Both ports serve the same application; the split exists only so that each tunnel has its own entry point.

## How a drawing moves through the system

Every request carries the hub's key in an `Authorization: Bearer` header.

1. **New session.** The user presses Y. The DS sends `POST /session/new`. The hub creates an eight-character session ID, makes it the current session, and clears earlier output images.
2. **Frames.** For each drawing the user presses A. The DS sends `POST /session/frame` with a `text/plain` body of points, `x,y;x,y;...`. The hub checks the frame and stores it in memory under the current session.
3. **Finish.** The user presses X. The DS sends `POST /session/done`. The hub sends the session's frames to the worker (`POST http://localhost:5001/process_vram`). The worker draws each frame at eight times the DS resolution, starting a new stroke at each pen lift (the point `255,255`), crops every frame of the session to the same area so the frames stay aligned, saves them as PNGs, and sends the last frame to Gemini, which names the drawing with one word from a fixed list of about 100 things people commonly draw (stickman, cat, house, sun, heart and others), or answers `number 42` for a written number. Any other answer becomes `?`. Without a Gemini key the description is `AI Offline`. The hub stores the result. If the worker is not running, fails, or does not answer within 60 seconds, the hub answers with an error status (503, 502 or 504) and a reason, and stores the failure as the session's result.
4. **Viewing.** The QR code holds the quick tunnel's ID and the hub's key, as `<id>#<key>`. The iOS app turns the ID into `https://<id>.trycloudflare.com` and keeps the key in the Keychain. It asks `GET /session/latest` for the current session ID, then polls `GET /session/results/{id}` every two seconds until the session is finished. The result lists the frame images and holds the Gemini description. The app downloads exactly those images from `GET /output/<name>`, a few at a time, keeps them in drawing order, scales each down to at most 512 pixels on its longer side, and animates them in AR on a card with the drawing's proportions. A non-200 answer, a failed session or a session replaced on the DS is shown to the user with the reason and a way to try again.

Sessions and results are held in memory; nothing is stored in a database. The hub keeps the current session's frames and the results of the 10 most recently finished sessions, and output images are deleted when the next session starts.

The hub checks what it receives. A frame must be points of the form `x,y` with values from 0 to 255, at most 128 KB, and a session accepts at most 100 frames. If an upload from the DS is cut off, the points that arrived whole are kept. The worker only accepts session IDs in the form the hub generates, and its error responses carry a reference to the details in its log rather than the details themselves.

The DS sends minimal HTTP/1.1 requests with only the `Host`, `Content-Type`, `Content-Length` and `Connection` headers. Some development logs in `docs/` mention an `ngrok-skip-browser-warning` header; the current firmware does not send one and works on hardware without it.

## Transport constraints

The transport design looks unusual: two tunnels, one of them deliberately unencrypted, and an address that changes on every start. Each of these follows from a hard constraint. The design is settled and is not open for redesign.

1. **The DS leg must be plain HTTP on port 80.** The DS's network stack (dswifi) has no practical TLS implementation, so the console cannot make HTTPS requests. The hub therefore prints `SERVER_PORT=80`, and the DS connects without encryption.
2. **That is why the DS address changes on every start.** ngrok's free plan serves its static and reserved domains over HTTPS only. The only free way to get a plain HTTP endpoint is an ephemeral tunnel started with `--scheme http`, which receives a new random hostname each time. After every start, the new hostname's short code is typed on the DS, which saves it to `config.txt` on the SD card.
3. **The iPhone leg must be HTTPS.** iOS App Transport Security blocks plain HTTP. The iPhone therefore cannot use the DS's tunnel, and a second tunnel is required: a cloudflared quick tunnel, which provides HTTPS and needs no account.
4. **The goal is operation over the public internet.** The DS and the iPhone do not need to be on the same network as the hub. A local-network-only or direct device-to-device version would be a different, much simpler project, and is not what AetherShell is.

Proposals to replace ngrok, merge the two tunnels into one, add TLS to the DS leg, or restrict the system to a local network will not be accepted. Improvements such as authentication and input validation (tracked in #58) must work within this design.

## Security posture

- **Traffic between the DS and the hub is unencrypted** and crosses the public internet. Treat drawings sent from the DS as public.
- **Every request needs the hub's key.** The hub creates a random 12-character key the first time it starts and saves it in `aethershell-key.txt` in its working folder, so it stays the same across restarts. It refuses any request without it with 401, on both ports and for every path, including the images. There is no exception for requests from the hub's own computer, because both tunnels deliver requests from there. The DS saves the key in `config.txt` and the iOS app in the Keychain. Because the DS leg is unencrypted, anyone who can see that traffic can read the key: it keeps out people and programs that only know a tunnel address, not someone watching the network. To change the key, stop the hub, delete `aethershell-key.txt`, and start the hub again.
- **Starting and finishing a session are POST requests,** so link previews, crawlers and browser prefetching, which use GET, cannot start a session or a Gemini call.
- **Web pages cannot call the hub.** The hub refuses cross-origin requests, so a page open in a browser cannot read results or send frames. The DS and the iOS app are not browsers and are not affected.

See [SECURITY.md](SECURITY.md) for how to report a vulnerability.

## Runtime files

In a clone, the hub and the worker both run with `hub/` as their working directory.

| Path | Contents |
|---|---|
| `hub/venv/` | The worker's Python environment, created by the launcher |
| `hub/target/hub.jar` | The hub, built by the launcher with the Maven wrapper |
| `hub/static/output/` | Rendered PNGs, served at `/output/` |
| `hub/logs/` | `hub.log`, `worker.log`, `setup.log`, and the launcher's process list |
| `hub/CONNECTION_INFO.txt` | The DS configuration, the key and the iPhone QR code from the latest start |
| `hub/aethershell-key.txt` | The hub's key, created on its first start; ignored by git. In the release layout it is in `backend/` |
| `.env` (repository root) | Optional `GEMINI_API_KEY`; see `.env.example` |
| `config.txt` (SD card root) | `SERVER_HOST`, `SERVER_PORT` and `SERVER_KEY` for the DS; see `config.example.txt`. The DS rewrites `SERVER_HOST` and `SERVER_KEY` when they are typed on it, keeping the other lines |

The launchers also support a release layout, in which a prebuilt `backend/` folder (hub jar and packaged worker) takes the place of `hub/venv/` and `hub/target/`. CI builds a release folder for macOS (Apple silicon), Linux and Windows on every run: PyInstaller packages the worker from `hub/vision_engine.spec` as one executable, `vision_engine`, which `.github/release/check_worker.py` checks; `.github/release/package.py` adds the hub jar, the launcher and the ROM; and the launcher smoke test runs on the extracted folder. A `v*` tag attaches the folders as release archives to a draft release, which a maintainer publishes after adding the release notes; releases are immutable once published, so their files must be attached first. When packaged, the worker writes frames to `backend/static/output/`, where the hub serves them from, and reads `.env` from the release folder.

## Development logs

`docs/` holds the dated development logs written while the system was built. They are a historical record, not a description of the current code: some describe designs that were later dropped, such as a PostgreSQL database, a LangChain worker, and the `ngrok-skip-browser-warning` header. Where they disagree with this document or the code, the code is correct.
