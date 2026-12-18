# Security policy

## Reporting a vulnerability

Please report security problems privately, not in a public issue. Use GitHub's private vulnerability reporting: open the repository's **Security** tab and choose **Report a vulnerability**, or go directly to [the reporting form](https://github.com/das-bhaskar/AetherShell/security/advisories/new).

Include what is affected, how to reproduce the problem, and what an attacker could do with it. You will receive a reply in the advisory, and credit in the fix if you would like it.

Only the latest code on `main` is supported.

## Known limitations

The following are known and documented. They are tracked publicly, so they do not need a private report, but proposals to address them are welcome in their issues.

- **Unencrypted DS connection.** Traffic between the DS and the hub is plain HTTP over the public internet, because the DS cannot use TLS. Treat everything sent from the DS as public. [ARCHITECTURE.md](ARCHITECTURE.md) explains why this cannot change.
- **The hub's key is sent in the clear by the DS.** Every request must carry the hub's key, which keeps out anyone who only knows a tunnel address. The DS sends it over plain HTTP, so someone who can watch that traffic can read the key and use it. See [ARCHITECTURE.md](ARCHITECTURE.md#security-posture).

## Keeping your setup safe

- Stop the hub (Ctrl+C in the launcher window) when you are not using it. This closes both tunnels.
- Prefer a Wi-Fi network with a password (WPA2) for the DSi. If you open a network without a password for it, turn it off when you are done.
- Do not share `hub/aethershell-key.txt` or `CONNECTION_INFO.txt`. If the hub's key may have been exposed, stop the hub, delete `aethershell-key.txt`, start the hub again, and enter the new key on the DS (SELECT) and in the iPhone app (scan the new QR code).
- Keep your Gemini API key in `.env`, which git ignores, and never commit or share it. If it may have been exposed, revoke it in Google AI Studio and create a new one.
