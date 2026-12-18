"""Builds one platform's release archive, run by CI.

Lays out the release folder the launchers expect in release mode and zips it:

  AetherShell/
    Start_Mac.command | Start_Linux.sh | Start_Windows.bat
    launcher/launch.sh | launcher/launch.ps1
    backend/hub.jar
    backend/vision_engine | backend/vision_engine.exe
    aethershell.nds
    config.example.txt, .env.example, LICENSE, README.txt

Scripts and programs are stored as executable, so the archive works when
extracted with Finder, unzip or a Linux file manager.

usage: python .github/release/package.py --platform macos|linux|windows
           --rom aethershell.nds --jar hub.jar --worker vision_engine[.exe]
           --version v1.2.3 --out dist/
"""
import argparse
import os
import shutil
import stat
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HUB = os.path.join(ROOT, "hub")

PLATFORMS = {
    "macos": {
        "archive": "AetherShell-macOS-AppleSilicon.zip",
        "start": "Start_Mac.command",
        "launcher": "launch.sh",
        "worker": "vision_engine",
        "notes": [
            "For Macs with Apple silicon (M1 or newer). On an Intel Mac, run AetherShell",
            "from a clone of the repository instead (see the guide below).",
            "",
            "Start: double-click Start_Mac.command. The programs are not signed: if macOS",
            "blocks Start_Mac.command or vision_engine, open System Settings > Privacy &",
            "Security, choose Open Anyway, and start it again.",
        ],
    },
    "linux": {
        "archive": "AetherShell-Linux-x64.zip",
        "start": "Start_Linux.sh",
        "launcher": "launch.sh",
        "worker": "vision_engine",
        "notes": [
            "For 64-bit x86 Linux.",
            "",
            "Start: run ./Start_Linux.sh in a terminal.",
        ],
    },
    "windows": {
        "archive": "AetherShell-Windows-x64.zip",
        "start": "Start_Windows.bat",
        "launcher": "launch.ps1",
        "worker": "vision_engine.exe",
        "notes": [
            "For 64-bit Windows 10 and 11.",
            "",
            "Start: double-click Start_Windows.bat. If Windows SmartScreen warns about",
            "it, choose More info, then Run anyway.",
        ],
    },
}

README = """AetherShell {version} for {name}

Draw on a Nintendo DSi and see the drawing animated in AR on an iPhone.

{notes}

Needs Java 21 or newer, ngrok (with its free authtoken) and cloudflared.
Python is not needed: the vision worker is included as backend/{worker}.

Contents
  {start:<22}starts the hub and both tunnels, and shows the settings
  {launcher_path:<22}the launcher it runs
  backend/              the hub (hub.jar) and the vision worker
  aethershell.nds       the DS app: copy it to the DSi's SD card
  config.example.txt    optional DS settings file; the DS can create it itself
  .env.example          optional Gemini API key: copy it to .env in this folder
  LICENSE

Setup and troubleshooting:
https://github.com/das-bhaskar/AetherShell/blob/main/BUILD.md
"""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--platform", required=True, choices=sorted(PLATFORMS))
    ap.add_argument("--rom", required=True)
    ap.add_argument("--jar", required=True)
    ap.add_argument("--worker", required=True)
    ap.add_argument("--version", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    p = PLATFORMS[args.platform]

    os.makedirs(args.out, exist_ok=True)
    folder = os.path.join(args.out, "AetherShell")
    if os.path.exists(folder):
        shutil.rmtree(folder)

    launcher_path = "launcher/" + p["launcher"]
    files = [  # (source, path in the release folder, executable)
        (os.path.join(HUB, p["start"]), p["start"], True),
        (os.path.join(HUB, "launcher", p["launcher"]), launcher_path, p["launcher"].endswith(".sh")),
        (args.jar, "backend/hub.jar", False),
        (args.worker, "backend/" + p["worker"], True),
        (args.rom, "aethershell.nds", False),
        (os.path.join(ROOT, "config.example.txt"), "config.example.txt", False),
        (os.path.join(ROOT, ".env.example"), ".env.example", False),
        (os.path.join(ROOT, "LICENSE"), "LICENSE", False),
    ]
    for src, rel, executable in files:
        dst = os.path.join(folder, *rel.split("/"))
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(src, dst)
        os.chmod(dst, 0o755 if executable else 0o644)

    newline = "\r\n" if args.platform == "windows" else "\n"
    readme = README.format(version=args.version, name={"macos": "macOS", "linux": "Linux", "windows": "Windows"}[args.platform],
                           notes="\n".join(p["notes"]), worker=p["worker"], start=p["start"],
                           launcher_path=launcher_path)
    with open(os.path.join(folder, "README.txt"), "w", newline=newline) as f:
        f.write(readme)
    files.append((None, "README.txt", False))

    archive = os.path.join(args.out, p["archive"])
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for _, rel, executable in sorted(files, key=lambda f: f[1]):
            info = zipfile.ZipInfo.from_file(os.path.join(folder, *rel.split("/")), "AetherShell/" + rel)
            info.create_system = 3  # Unix, so the permission bits below are honoured
            info.external_attr = (stat.S_IFREG | (0o755 if executable else 0o644)) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            with open(os.path.join(folder, *rel.split("/")), "rb") as f:
                z.writestr(info, f.read())
    print(f"{archive}: {os.path.getsize(archive) // 1024} KiB")
    for _, rel, executable in sorted(files, key=lambda f: f[1]):
        print(f"  {'x' if executable else '-'} AetherShell/{rel}")


if __name__ == "__main__":
    main()
