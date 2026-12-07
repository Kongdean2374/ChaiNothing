# Security

The source is intentionally public. Security must not rely on secret source code.

- Keep Apple App Store Connect private keys, signing certificates, passwords, provisioning profiles, Cloudflare API tokens, App Attest server credentials, and developer unlock signing private keys outside Git. Use least-privilege GitHub Actions secrets / protected environments or Cloudflare Worker secrets.
- Never put server credentials in an app, Info.plist, bundled configuration, build logs, artifacts, screenshots, or commit history. Only public keys and public endpoints belong in the client.
- The local HMAC key is randomly generated on device and stored in Keychain, never committed. HMAC detects accidental corruption and some editing, not a fully compromised client or rollback.
- Offline play is untrusted for competition. No Game Center score or achievement submission until a real server verifies authenticated batches. Server secrets never ship in the app. App Attest is not proof of genuine foreground time or touches.
- Use signed, scoped, expiring, replay-protected developer unlock authorization; no universal unlock password. Server-side bans cannot depend solely on local storage.
- Never erase legitimate purchases as a cheat penalty. Clock anomalies or missing files alone do not prove cheating.
- Report vulnerabilities privately through a GitHub private vulnerability report if enabled. Do not disclose player data or credentials in public issues.
- If a credential leaks, revoke/rotate it immediately; deleting the file is insufficient.
