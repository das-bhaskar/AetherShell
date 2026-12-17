# Security policy

## Reporting a vulnerability

Please report security problems privately, not in a public issue. Use GitHub's private vulnerability reporting: open the repository's **Security** tab and choose **Report a vulnerability**, or go directly to [the reporting form](https://github.com/das-bhaskar/AetherShell/security/advisories/new).

Include what is affected, how to reproduce the problem, and what an attacker could do with it. You will receive a reply in the advisory, and credit in the fix if you would like it.

Only the latest code on `main` is supported.

## Known limitations

The following are known and documented. They are tracked publicly, so they do not need a private report, but proposals to address them are welcome in their issues.

- **Unencrypted DS connection.** Traffic between the DS and the hub is plain HTTP over the public internet, because the DS cannot use TLS. Treat everything sent from the DS as public. [ARCHITECTURE.md](ARCHITECTURE.md) explains why this cannot change.
- **No authentication.** The hub's endpoints accept requests from anyone who knows a tunnel address while the hub is running (#98). Tunnel addresses are random and change on every start, which limits but does not remove this exposure.
- **Further hardening.** Remaining work, such as moving the requests that start and finish a session from GET to POST (#100), is tracked under #58.

## Keeping your setup safe

- Stop the hub (Ctrl+C in the launcher window) when you are not using it. This closes both tunnels.
- Turn off the open Wi-Fi network you use for the DSi when you are done.
- Keep your Gemini API key in `.env`, which git ignores, and never commit or share it. If it may have been exposed, revoke it in Google AI Studio and create a new one.
