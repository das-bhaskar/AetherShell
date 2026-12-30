# AetherShell

**Draw on your Nintendo DSi. Watch it come alive in AR on your iPhone.**

[![AetherShell Demo](https://img.youtube.com/vi/I389PbAJmVE/0.jpg)](https://www.youtube.com/watch?v=I389PbAJmVE)

Draw an animation frame by frame on a 2008 Nintendo DSi. A hub on your computer turns it into an animation, AI can guess what you drew, and the iPhone app plays it on your desk in AR.

<p align="left">
  <a href="https://github.com/das-bhaskar/AetherShell/releases/latest">
    <img src="https://img.shields.io/badge/DOWNLOAD-AetherShell_v2_for_macOS%2C_Windows_%26_Linux-blue?style=for-the-badge&logo=github&logoColor=white" alt="Download AetherShell v2 for macOS, Windows and Linux" height="40">
  </a>
  <a href="https://apps.apple.com/app/aethershell/id6757910723">
    <img src="https://img.shields.io/badge/Download_on_the-App_Store-black?style=for-the-badge&logo=apple&logoColor=white" alt="Download AetherShell on the App Store" height="40">
  </a>
</p>

**You need:** a Nintendo DSi that runs homebrew, an iPhone or iPad on iOS 26.2 or newer, and a Mac, Windows or Linux computer. It is free to run.

[![Featured on Hackaday](https://img.shields.io/badge/Featured%20on-Hackaday-yellow?style=for-the-badge&logo=hackaday&logoColor=white)](https://hackaday.com/2026/01/25/augmented-reality-project-utilizes-the-ancient-nintendo-dsi/)

> "Sometimes it’s really fun to play with an old console and do weird things with it... We love to see more." — *Hackaday*

---

## Get Started Now
AetherShell v2 is out for macOS, Windows and Linux. The [release page](https://github.com/das-bhaskar/AetherShell/releases/latest) has a step-by-step setup guide. To run AetherShell from source instead, follow [BUILD.md](BUILD.md). It costs nothing to run: the tunnels use free plans, and the Gemini API key is optional.

### What's new in v2
* **Downloads for macOS, Windows and Linux**, with the vision engine built in, so Python is no longer needed. One launcher also sets everything up from a clone.
* **Home Wi-Fi works:** the DSi joins 2.4 GHz networks protected with WPA2, so an open hotspot is no longer needed.
* **A key protects your hub**, so only your own DSi and iPhone can use it.
* **Type the address on the DSi** with the on-screen keyboard, instead of editing a file on the SD card.
* **Scan once:** the iPhone app reads the hub's address and key from one QR code and remembers the key.
* **AI labels for about 100 common drawings and written numbers** (optional).
* **Better AR:** drawings stand upright with their real proportions, on a table or in mid-air.

The DS app, the hub and the iOS app changed together: v2 needs the DS app from the same release and version 2.0 or newer of the iOS app.

---

## Features
* **Touch Screen Sketching:** Draw an animation frame by frame with the DSi stylus.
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

**Where to start:** pick an issue labelled [good first issue](https://github.com/das-bhaskar/AetherShell/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22good%20first%20issue%22) or [help wanted](https://github.com/das-bhaskar/AetherShell/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22help%20wanted%22), and comment on it to claim it.

**How to contribute:** read [CONTRIBUTING.md](CONTRIBUTING.md), then fork the repository, create a branch, and open a **Pull Request** for review. Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

Note: As the project maintainer, I manually review and approve all merges into the main branch to ensure system stability.

**Current Roadmap:**
- [x] Windows and Linux support (run from source)
- [x] Windows and Linux standalone downloads
- [ ] Android companion app
- [x] AI descriptions of drawings with Gemini (optional)

---

## Community and Support
Have questions or want to share feedback? Please connect:
* [**GitHub Discussions**](https://github.com/das-bhaskar/aethershell/discussions) - Ask questions and share ideas.
* [**Issues**](https://github.com/das-bhaskar/aethershell/issues) - Report bugs. Feature ideas start in Discussions.

To hear about new versions, click **Watch** at the top of the repository, then **Custom**, and tick **Releases**.

---

## License
Distributed under the MIT License. See LICENSE for more information.

Built by [Bhaskar Das](https://github.com/das-bhaskar)

*AetherShell is an unofficial fan project. Please read the [Legal Disclaimer](DISCLAIMER.md) regarding third-party tools and Nintendo trademarks.*
