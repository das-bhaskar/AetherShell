# Building and running AetherShell

This guide takes you from a fresh clone to a drawing made on a Nintendo DSi appearing in augmented reality on an iPhone.

Running AetherShell costs nothing. ngrok and Cloudflare tunnels are used on their free plans, and the Gemini API key is optional: without it, every drawing is still rendered and animated, and the description in the app reads "AI Offline".

To understand why the system is built the way it is (two tunnels, one of them unencrypted), read [ARCHITECTURE.md](ARCHITECTURE.md).

## What you need

| For | You need |
|---|---|
| The DS app | A Nintendo DSi with a homebrew launcher such as [TWiLight Menu++](https://github.com/DS-Homebrew/TWiLightMenu), and its SD card |
| The DS connection | A Wi-Fi network **without a password**, such as a phone hotspot with security set to none |
| The hub | A computer running macOS, Linux or Windows, with Java 21 or newer, Python 3.10 or newer, ngrok (free account) and cloudflared |
| Viewing in AR | An iPhone or iPad with the [AetherShell app](https://apps.apple.com/app/aethershell/id6757910723) |
| Building the DS app yourself (optional) | devkitPro with devkitARM |

## 1. Install the hub prerequisites

- **Java 21 or newer.** For example [Eclipse Temurin 21](https://adoptium.net/). Check with `java -version`.
- **Python 3.10 or newer** from [python.org](https://www.python.org/downloads/). On Windows, tick "Add python.exe to PATH" in the installer. On Debian or Ubuntu, also install the venv module: `sudo apt install python3-venv`.
- **ngrok**, from [ngrok.com/download](https://ngrok.com/download) (macOS: `brew install ngrok`). ngrok needs a free account. After signing up, copy your authtoken from the [ngrok dashboard](https://dashboard.ngrok.com/get-started/your-authtoken) and run once:

  ```bash
  ngrok config add-authtoken <your token>
  ```

- **cloudflared**, from [Cloudflare's download page](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/) (macOS: `brew install cloudflared`). No account is needed.

Both `ngrok` and `cloudflared` must be on your `PATH`. Maven does not need to be installed: the hub builds with the Maven wrapper in `hub/`.

## 2. Start the hub

```bash
git clone https://github.com/das-bhaskar/AetherShell.git
cd AetherShell/hub
```

Then start the launcher for your platform:

| Platform | Command |
|---|---|
| macOS | `./Start_Mac.command`, or double-click it in Finder |
| Linux | `./Start_Linux.sh` |
| Windows | `Start_Windows.bat`, or double-click it in Explorer |

The launcher checks the prerequisites and tells you what is missing. The first run takes a few minutes: it creates a Python environment in `hub/venv`, installs the worker's packages, and builds the hub with Maven. Later runs start in seconds and only repeat a step when its inputs change.

When the hub is ready, the launcher prints:

- the lines for the DS's `config.txt` (`SERVER_HOST=...`)
- a QR code for the iPhone app

The same information is saved to `hub/CONNECTION_INFO.txt`. Leave the window open while you use AetherShell. Press Ctrl+C to stop it; this stops the hub, the worker and both tunnels.

Each start creates new tunnel addresses, so `config.txt` and the iPhone connection must be updated every time the hub restarts. [ARCHITECTURE.md](ARCHITECTURE.md) explains why this cannot be avoided on the free plan.

| Setting | Effect |
|---|---|
| `AETHERSHELL_TUNNEL_TIMEOUT=180` | Wait longer than the default 90 seconds for the tunnels |
| `AETHERSHELL_NO_OPEN=1` | Do not open `CONNECTION_INFO.txt` automatically |

Logs are written to `hub/logs/`: `hub.log`, `worker.log`, and `setup.log` for the first-run setup.

## 3. Get the DS app

**Download it.** Every build of `main` produces the ROM as the `AetherShell-ROM` artifact of the [CI workflow](https://github.com/das-bhaskar/AetherShell/actions/workflows/ci.yml) (downloading artifacts requires a GitHub account).

**Or build it.** Install devkitPro by following its [getting started guide](https://devkitpro.org/wiki/Getting_Started) and install the NDS development packages (`nds-dev`). Then, from the repository root:

```bash
make
```

This produces `aethershell.nds`. The build is reproducible: the toolchain below produces a byte-identical ROM to the one CI builds in the `devkitpro/devkitarm:20260610` image.

| Package | Version |
|---|---|
| devkitARM | r68 |
| libnds | 2.0.2 |
| calico | 1.2.0 |
| dswifi | 2.1.0 |
| libfat-nds | 2.1.0 |
| ndstool | 2.3.1 |

## 4. Prepare the DSi

1. **Wi-Fi.** The DSi cannot join networks protected with WPA2 or WPA3 from this app. Use a network without a password; a phone hotspot with security set to none is the easiest. In the DSi's System Settings, under Internet > Connection Settings, set up one of Connections 1 to 3 for that network. Turn the open network off when you are done.
2. **Copy the app.** Copy `aethershell.nds` to the SD card, in the folder your launcher lists ROMs from (TWiLight Menu++ users often use `/roms/nds/`).
3. **Configure it.** Copy `config.example.txt` from this repository to the **root** of the SD card as `config.txt`, and replace its `SERVER_HOST` line with the one the hub printed. `SERVER_PORT` stays `80`. Pasting all of the lines the hub prints also works; the DS ignores the `SCHEME` line.

## 5. Connect the iPhone

Open the AetherShell app and scan the QR code shown by the launcher or saved in `hub/CONNECTION_INFO.txt`.

## 6. Draw

1. Start `aethershell.nds` from your launcher. The top screen shows the controls once the DSi has joined the Wi-Fi network.
2. Press **Y** to start a new session.
3. Draw on the bottom screen, then press **A** to send the drawing. Repeat for each drawing, up to 100; each becomes one frame of the animation.
4. Press **X** to finish. The hub renders the frames and the iPhone app shows the animation in AR, with Gemini's description. The app can be opened before X is pressed: it waits for the session to finish.

## Optional: AI descriptions with Gemini

1. Create an API key at [Google AI Studio](https://aistudio.google.com/apikey).
2. Copy `.env.example` in the repository root to `.env` in the same folder, and set `GEMINI_API_KEY` to your key. `.env` is ignored by git; never commit it.
3. Restart the launcher. The key is read when the worker starts.

## Building the iOS app

Users install the app from the App Store. To work on it, you need a Mac with Xcode 26.2 or newer. Open `iAetherShell/iAetherShell.xcodeproj`, select your own team under Signing & Capabilities, and run it on a physical iPhone or iPad: the AR view needs a camera. In the simulator, where AR is not available, the app plays the animation flat instead. Debug builds also accept `localhost:<port>` as the tunnel ID, to reach a hub on the same Mac without a tunnel, for example `localhost:8443`.

## Troubleshooting

| Symptom | What to check |
|---|---|
| The launcher reports a port already in use | Another program is using port 8080, 8443 or 5001. The launcher names it when it can. Stop that program and start again. |
| "ngrok (the DS tunnel) did not report an address" | Run `ngrok config add-authtoken <your token>`, and make sure no other ngrok agent is running: the free plan limits how many can run at once. |
| "cloudflared (the iPhone tunnel) did not report an address" | Check the computer's internet connection, then start again. |
| The DS never shows the controls | The DSi has not joined the Wi-Fi network. Check that the network has no password and is set up in Connections 1 to 3. |
| The DS says "File Not Found on SD." | `config.txt` must be in the root of the SD card. |
| Drawings never reach the hub | `config.txt` still holds the address from an earlier start. Copy the new `SERVER_HOST` line. |
| Something else | Read `hub/logs/hub.log` and `hub/logs/worker.log`. |
