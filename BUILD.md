# Building and running AetherShell

This guide takes you from a fresh clone to a drawing made on a Nintendo DSi appearing in augmented reality on an iPhone.

Running AetherShell costs nothing. ngrok and Cloudflare tunnels are used on their free plans, and the Gemini API key is optional: without it, every drawing is still rendered and animated, and the description in the app reads "AI Offline".

To understand why the system is built the way it is (two tunnels, one of them unencrypted), read [ARCHITECTURE.md](ARCHITECTURE.md).

## What you need

| For | You need |
|---|---|
| The DS app | A Nintendo DSi with a homebrew launcher such as [TWiLight Menu++](https://github.com/DS-Homebrew/TWiLightMenu), and its SD card |
| The DS connection | A **2.4 GHz** Wi-Fi network with WPA2 or WPA (a normal home network), or one without a password |
| The hub | A computer running macOS, Linux or Windows, with Java 21 or newer, Python 3.10 or newer (not needed with a [release download](#release-downloads)), ngrok (free account) and cloudflared |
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

- the DS's address and the hub's key: the lines for `config.txt` (`SERVER_HOST=...`, `SERVER_KEY=...`), and the short code and key to type on the DS instead
- a QR code for the iPhone app, which holds the tunnel ID and the key

The same information is saved to `hub/CONNECTION_INFO.txt`. Leave the window open while you use AetherShell. Press Ctrl+C to stop it; this stops the hub, the worker and both tunnels.

Each start creates new tunnel addresses, so the DS's address and the iPhone connection must be updated every time the hub restarts. On the DS, press SELECT and type the short code; the SD card can stay in the console. The key does not change: the hub creates it on its first start, saves it in `hub/aethershell-key.txt`, and uses it every time, so the DS and the iPhone only need it once. [ARCHITECTURE.md](ARCHITECTURE.md) explains why this cannot be avoided on the free plan.

| Setting | Effect |
|---|---|
| `AETHERSHELL_TUNNEL_TIMEOUT=180` | Wait longer than the default 90 seconds for the tunnels |
| `AETHERSHELL_NO_OPEN=1` | Do not open `CONNECTION_INFO.txt` automatically |

Logs are written to `hub/logs/`: `hub.log`, `worker.log`, and `setup.log` for the first-run setup.

### Release downloads

Instead of cloning, you can download a ready-made folder from the [releases page](https://github.com/das-bhaskar/AetherShell/releases): `AetherShell-macOS-AppleSilicon.zip` (Macs with an M1 or newer chip), `AetherShell-Linux-x64.zip` or `AetherShell-Windows-x64.zip`. It holds the hub, the vision worker and the DS app already built, so Python is not needed and the first start takes seconds. Java, ngrok and cloudflared are still needed (step 1). On an Intel Mac, use a clone.

Unzip it and start `Start_Mac.command`, `Start_Linux.sh` or `Start_Windows.bat` from the unzipped `AetherShell` folder. The programs are not signed: if macOS blocks them, open System Settings > Privacy & Security and choose Open Anyway; if Windows SmartScreen warns, choose More info, then Run anyway.

In a release folder, `CONNECTION_INFO.txt` and `.env` are in the folder itself, and the logs and the key file are in its `backend/` folder.

## 3. Get the DS app

**Download it.** Release folders include `aethershell.nds`, and every build of `main` produces the ROM as the `AetherShell-ROM` artifact of the [CI workflow](https://github.com/das-bhaskar/AetherShell/actions/workflows/ci.yml) (downloading artifacts requires a GitHub account).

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

1. **Wi-Fi.** The DSi joins 2.4 GHz networks only, and cannot join a network that allows WPA3 alone. In the DSi's System Settings, under Internet > Connection Settings, save your network:
   - **With a password (WPA2 or WPA):** use **Advanced Setup**, Connection 4, 5 or 6. This needs AetherShell to run in DSi mode, which TWiLight Menu++ uses by default.
   - **Without a password:** any of Connections 1 to 6. If you open a network only for the DSi, turn it off when you are done.
2. **Copy the app.** Copy `aethershell.nds` to the SD card, in the folder your launcher lists ROMs from (TWiLight Menu++ users often use `/roms/nds/`).
3. **Configure it.** Either copy `config.example.txt` from this repository to the **root** of the SD card as `config.txt` and replace its `SERVER_HOST` and `SERVER_KEY` lines with the ones the hub printed (`SERVER_PORT` stays `80`), or skip this step and type the address and key on the DS the first time it starts. The DS saves what you type to `config.txt`.

## 5. Connect the iPhone

Open the AetherShell app and scan the QR code shown by the launcher or saved in `hub/CONNECTION_INFO.txt`. It fills in the tunnel ID and the key, and the app remembers the key. Without a camera, type the ID and the key the launcher shows.

## 6. Draw

1. Start `aethershell.nds` from your launcher. The top screen shows the saved server address: press **A** to use it, or **X** to type a new one with the on-screen keyboard. The short code the launcher printed is enough, such as `0d73f1232f32`: the DS adds the rest (`.ngrok-free.app` or `.ngrok-free.dev`) from the saved address. A full address also works. The DS then asks for the hub's key if it does not have it yet. **SELECT** changes the address or key later; pressing Enter without typing keeps the saved one.
2. The DSi joins Wi-Fi using its saved connections, and the top screen shows `Wi-Fi: connected`. If it cannot connect, it says why; press **START** to try again.
3. Press **Y** to start a new session. The top screen shows its ID.
4. Draw on the bottom screen, then press **A** to send the drawing. The DS shows `Frame 1 stored` once the hub has it. Repeat for each drawing, up to 100; each becomes one frame of the animation. If the hub cannot be reached or refuses a frame, the DS says why and keeps the drawing, so you can send it again.
5. Press **X** to finish. The DS waits while the hub renders the frames, up to a minute, then shows `Animation ready` and Gemini's description. Press **B** to stop waiting; the hub carries on. The iPhone app shows the animation in AR, with Gemini's description. The app can be opened before X is pressed: it waits for the session to finish.

## Optional: AI descriptions with Gemini

1. Create an API key at [Google AI Studio](https://aistudio.google.com/apikey).
2. Copy `.env.example` in the repository root (or in the release folder) to `.env` in the same folder, and set `GEMINI_API_KEY` to your key. `.env` is ignored by git; never commit it.
3. Restart the launcher. The key is read when the worker starts.

## Building the iOS app

Users install the app from the App Store. To work on it, you need a Mac with Xcode 26.2 or newer. Open `iAetherShell/iAetherShell.xcodeproj`, select your own team under Signing & Capabilities, and run it on a physical iPhone or iPad: the AR view needs a camera. In the simulator, where AR is not available, the app plays the animation flat instead. Debug builds also accept `localhost:<port>` as the tunnel ID, to reach a hub on the same Mac without a tunnel, for example `localhost:8443`.

## Troubleshooting

| Symptom | What to check |
|---|---|
| The launcher reports a port already in use | Another program is using port 8080, 8443 or 5001. The launcher names it when it can. Stop that program and start again. |
| "ngrok (the DS tunnel) did not report an address" | Run `ngrok config add-authtoken <your token>`, and make sure no other ngrok agent is running: the free plan limits how many can run at once. |
| "cloudflared (the iPhone tunnel) did not report an address" | Check the computer's internet connection, then start again. |
| The DS cannot connect to Wi-Fi | Check that the network is 2.4 GHz and in range, and that a network with a password is saved in Advanced Setup (Connection 4, 5 or 6), then press START on the DS. |
| The DS says `config.txt` was not found, or that a line in it is wrong | Press X and type the address, or put `config.txt` in the root of the SD card with a `SERVER_HOST` line holding only the hostname, such as `abcd-1234.ngrok-free.app`. |
| The DS says the hub did not accept the key | The key on the DS does not match `SERVER_KEY` in the launcher's output. Press SELECT, press Enter to keep the address, and type the key. |
| The iPhone app says the hub did not accept the key | Scan the QR code again, or type the key the launcher shows. |
| The DS says it could not find the server, or that the server answered 404 | The DS still has the address from an earlier start. Press SELECT and type the short code the launcher printed. |
| The DS says the server did not accept the connection, or that the hub did not answer | Check that the launcher is still running and that its tunnels started. |
| The launcher says macOS blocked `backend/vision_engine` | The release folder's programs are not signed. Open System Settings > Privacy & Security, choose Open Anyway for `vision_engine`, then start again and choose Open when macOS asks. |
| Something else | Read `hub/logs/hub.log` and `hub/logs/worker.log` (`backend/logs/` in a release folder). |
