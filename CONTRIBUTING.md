# Contributing to AetherShell

Thank you for helping. This document explains how work is organised, how to build and test each part, and what a pull request needs before it can be merged.

## Before you start

- Read [ARCHITECTURE.md](ARCHITECTURE.md). The transport design (an unencrypted ngrok tunnel for the DS, a cloudflared tunnel for the iPhone) is settled; changes must work within it.
- Set up a working copy with [BUILD.md](BUILD.md).
- To report a security problem, follow [SECURITY.md](SECURITY.md) instead of opening a public issue.
- Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## Finding work

The maintainer opens the issues that are ready to work on. Each one says what to change, how to test it and when it is done.

- `good first issue`: small and self-contained, a good place to start.
- `help wanted`: larger changes where help is welcome.
- An area label shows which part an issue is about: `hub`, `worker`, `ds`, `ios`, `docs` or `ci`.
- `needs hardware`: the change has to be checked on a real DSi or 3DS. If you don't have one, say so in your pull request, and the maintainer will test it.

To claim an issue, comment on it. If there is no pull request after 2 weeks, it opens up again for someone else.

To report a bug, open an issue with the bug report form. For a new feature, start a discussion in the [Ideas](https://github.com/das-bhaskar/AetherShell/discussions/categories/ideas) category first, and ask questions in [Discussions](https://github.com/das-bhaskar/AetherShell/discussions). Only work agreed in an issue will be merged, so please wait for that before building anything large.

## Building and testing each part

| Part | Build | Test |
|---|---|---|
| DS app | `make` in the repository root | On a DSi. Emulators do not provide the Wi-Fi the app needs. |
| Hub | `cd hub && ./mvnw -B package -DskipTests` | `cd hub && ./mvnw -B test`, then a full session with the launcher |
| Worker | Installed and started by the launcher | `cd hub && venv/bin/python -m unittest discover -s tests` (on Windows, `venv\Scripts\python`), then a full session; the result JSON and PNGs in `hub/static/output/` |
| iOS app | Xcode, `iAetherShell/iAetherShell.xcodeproj` | On an iPhone or iPad; the AR view needs a camera |
| Packaged worker | `cd hub && venv/bin/python -m pip install -r requirements-build.txt && venv/bin/python -m PyInstaller --clean --noconfirm vision_engine.spec` | `python .github/release/check_worker.py hub/dist/vision_engine` (it needs port 5001 free) |
| Launchers | Nothing to build | `python .github/launcher-test/smoke.py`, or `--release <folder>` for an extracted release folder |

No DSi? `python tools/fake_dsi.py` sends a drawing session to a running hub the way the DS app does: the same requests, frame format and time limits. With the hub started by the launcher from this checkout, it needs no options. For a hub started from a release folder, pass its key with `--key`; `--help` lists the other options, such as another address or your own frames. It needs only Python.

The hub tests never open tunnels: `hub/src/test/resources/config/application.properties` sets `aethershell.tunnels.enabled=false` for every test, including `AetherShellHubApplicationTests`, which starts the full application. The worker tests never call Gemini.

The launcher smoke test replaces ngrok and cloudflared with stand-in programs, so it opens no tunnels. It needs ports 8080, 8443 and 5001 to be free.

The DS build is reproducible. A change that is not meant to change the ROM should leave `aethershell.nds` byte-identical; compare its SHA-256 before and after.

## Branches and commits

- Branch from `main` and name the branch after the area and the change, for example `hub/session-timeouts`, `ds/wifi-timeout`, `ios/frame-order`, `ci/run-tests` or `docs/build-guide`.
- Write commit messages in the form `type(scope): summary`, where `type` is one of `feat`, `fix`, `build`, `ci`, `docs`, `chore`, `refactor` or `test`, for example `fix(hub): reject frames without a session`. Use the body to explain why the change is needed and how it was verified.
- Reference issues in the commit body or pull request description with `Refs #123`, or `Closes #123` when the change completes the issue.

## Pull requests

- Keep each pull request to one concern.
- Describe the problem it solves, what changed, and how it was tested. The pull request template lists what to include.
- On your first contribution, CI starts only after the maintainer approves it, so the checks may wait for a while.
- CI must pass. `build-hub` and `build-nds` are required; the `launchers` job runs the launchers on Linux, macOS and Windows, `build-worker` runs the worker tests and packages the worker on each of them, and `package` builds and tests each platform's release folder.
- Changes to the DS app or the iOS app must say whether they were tested on hardware.
- The maintainer reviews and merges every pull request into `main`.

## License

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).
