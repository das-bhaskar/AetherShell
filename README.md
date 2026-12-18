# AetherShell

**Draw on your Nintendo DSi. Watch it come alive in AR on your iPhone.**

The first ever bridge between the Nintendo DSi and Augmented Reality.

| [ ![Hackaday Featured](https://img.shields.io/badge/Featured%20on-Hackaday-yellow?style=for-the-badge&logo=hackaday&logoColor=white) ](https://hackaday.com/2026/01/25/augmented-reality-project-utilizes-the-ancient-nintendo-dsi/) |
| :--- |
| **"Sometimes it’s really fun to play with an old console and do weird things with it... We love to see more."** — *Hackaday* |

---

<p align="left">
  <img src="https://img.shields.io/badge/Open_Source-AetherShell-brightgreen?style=for-the-badge&logo=opensourceinitiative&logoColor=white" alt="AetherShell Open Source" height="50">
</p>

AetherShell is an open-source platform that brings your Nintendo DSi sketches to life over the internet. 
By connecting 20-year-old handheld hardware to a modern app, your drawings are interpreted, animated, made to dance & projected into your physical space using AR.

[![AetherShell Demo](https://img.youtube.com/vi/I389PbAJmVE/0.jpg)](https://www.youtube.com/watch?v=I389PbAJmVE)

---
*AetherShell is an unofficial fan project. Please read the [Legal Disclaimer](DISCLAIMER.md) regarding third-party tools and Nintendo trademarks.*
---

## Get Started Now
AetherShell v2.0.0 is out for macOS, Windows and Linux.

<p align="left">
  <a href="https://github.com/das-bhaskar/AetherShell/releases/tag/v2.0.0">
    <img src="https://img.shields.io/badge/DOWNLOAD-AetherShell_v2.0.0_for_macOS%2C_Windows_%26_Linux-blue?style=for-the-badge&logo=github&logoColor=white" alt="Download AetherShell" height="50">
  </a>
</p>

The release page has a step-by-step setup guide. To run AetherShell from source instead, follow [BUILD.md](BUILD.md). It costs nothing to run: the tunnels use free plans, and the Gemini API key is optional.

---

## Features
* **Zero-Lag Sketching:** Draw naturally on your DSi touch screen.
* **AR Integration:** View your creations through the official [iOS Companion App](https://apps.apple.com/app/aethershell/id6757910723).
* **Runs Anywhere:** Ready-to-run downloads for macOS, Windows and Linux, or one launcher that sets up and starts everything from a clone.
* **Free to Run:** Free ngrok and Cloudflare tunnels; AI descriptions with Gemini are optional.

**Privacy note:** traffic between the DSi and the hub is unencrypted and should be treated as public. The DSi cannot use HTTPS; [ARCHITECTURE.md](ARCHITECTURE.md) explains the design.

---

## Documentation
* [BUILD.md](BUILD.md): install, build and run every part, step by step.
* [ARCHITECTURE.md](ARCHITECTURE.md): how the parts fit together, and why there are two tunnels.
* [CONTRIBUTING.md](CONTRIBUTING.md): how to build, test and submit changes.
* [SECURITY.md](SECURITY.md): how to report a vulnerability privately, and the known limitations.

---

## For Developers and Contributors
I am looking for contributors to help expand the AetherShell ecosystem.

**How to contribute:** read [CONTRIBUTING.md](CONTRIBUTING.md), then fork the repository, create a branch, and open a **Pull Request** for review.

Note: As the project maintainer, I manually review and approve all merges into the main branch to ensure system stability.

**Current Roadmap:**
- [x] Windows and Linux support (run from source)
- [x] Windows and Linux standalone downloads
- [ ] Android Companion APP
- [ ] Infrastructure for AI implementation is already set up, refer dev logs.

---

## Community and Support
Have questions or want to share feedback? Please connect:
* [**GitHub Discussions**](https://github.com/das-bhaskar/aethershell/discussions) - Ask questions and share ideas.
* [**Issues**](https://github.com/das-bhaskar/aethershell/issues) - Report bugs or request features.

---

## License
Distributed under the MIT License. See LICENSE for more information.

Built by [Bhaskar Das](https://github.com/das-bhaskar)
