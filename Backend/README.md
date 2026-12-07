# ChaiNothing backend (P1 foundation)

No deployment yet. No public write API or Apple submission is enabled.

Storage: one player row and at most one attestation key per player. No per-tap history, spending, names, avatars, analytics, R2 or KV. A dirty version in the player row represents the coalesced publication queue. Initial proposed guardrails: 50 MB logical project budget, 500 accepted batches per UTC day, minimum 5 minutes between syncs per player. These are design budgets, not enforced Cloudflare quotas yet. Account-wide quota is shared.

Before deployment:
1. Implement and test Game Center identity signature verification and Apple's App Attest enrollment/assertion validation (including replay prevention and key counters).
2. Implement atomic D1 updates of player sequence, totals, attestation counter and global budget. Handle races, idempotency, bounded request sizes and unauthenticated abuse.
3. Implement trusted server-side Apple leaderboard/achievement publication, bounded retries, reconciliation, and review/ban/unlock controls.
4. Add actual budget enforcement and monitoring. Fail closed for competition, keep offline play available. Do not trust clock anomalies alone as proof of cheating. Offline records cannot be fully proven genuine.
5. Confirm Cloudflare account headroom and create a dedicated database. Configure secrets separately. Never reuse another service's database.
6. Configure Apple credentials and test Sandbox/production behavior. Never ship private keys in the app.

Run `npm test` from Backend. The example Wrangler configuration is not a live deployment configuration.

P1 update: migration 0002 enforces atomic sequence, device counter, totals and 500 accepted batches/day. This is not a global Cloudflare quota; enrollment, rejected requests and other services still consume resources. GameKit proof verification implements signed teamPlayerID payload and RSA verification using an injected trusted key resolver. Real Apple certificate trust, timestamp units and signed team-to-game player ID mapping need production integration tests. App Attest, public routing, Apple publication, reconciliation and unlock remain disabled. Run python3 Backend/test/atomic_sql.py for SQLite transaction tests.

P1.3 / P2 update: iOS has a native Game Center entry and display name, plus an unused DeviceCheck App Attest client helper. The assertion cryptographic core validates app ID hash, P-256 signature, exact request bytes and increasing counter against an already trusted key. Tests use synthetic signatures only. CBOR decoding, Apple certificate enrollment, genuine Apple test vectors (including signature hashing and newer extensions), one-time challenge consumption and Apple player ID mapping remain prerequisites. No production verification route is enabled. Game Center entitlement and App Store Connect setup are required for device testing; no signing secrets are included.

P1.4/P2: migration 0003 and persistence now consume a 120-second one-time sync challenge in the same SQL statement as accepted totals. Challenge issuance is internal for authenticated enrolled players only; 30-second reissue guard. The 20 achievement catalog and three leaderboard scores are calculated from persisted totals. Apple ES256 JWT and submission adapter are implemented with mock-only tests; no real requests are made. The adapter uses documented App Store Connect submission endpoints and requires a verified gamePlayerID, explicit enablement and server credentials. A real trusted Apple certificate resolver, App Attest enrollment, genuine assertion fixtures, player-ID binding, publication serialization/retry limits, enforcement of total project storage budget, ban/unlock and public routes still need integration. No Cloudflare resources created. Sources: https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server and https://developer.apple.com/documentation/appstoreconnectapi/game-center-leaderboards-scores .
