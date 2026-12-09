# ChaiNothing release readiness (2026-12-09)

## Implemented in this batch
- Static bilingual website retains the pure black style, preview is labeled illustrative, no fake store link, no analytics or forms. Both support pages explain diagnostics and the absence of public competition. Website CI checks eight canonical routes, language counterparts, static links, sitemap and security headers.
- Native Game Center browsing has explicit achievements and leaderboard destinations. Authentication is still optional; first-time sign-in may require opening again. No client-side score/achievement publication.
- CompetitionEnrollmentRunner persists a separate enrollment journal before Apple's attestation and before sending a registration request. It confirms authenticated zero server totals before establishing a local checkpoint, excludes guest history, and reconciles a lost response using the same identity/key. Ambiguous attestation or unconfirmed enrollment requires recovery; it does not rotate keys or erase guest records. The runner is intentionally not connected to UI or startup.
- Private server composition wires enrollment, status, challenge and sync using explicit trusted dependencies and immutable signed-extension policy. The production Worker stays fail-closed, even if an environment variable is set. Tests use synthetic identity and D1 stubs, not real Apple credentials.
- App Store Screenshot Candidates builds an unsigned real simulator app and captures four home-screen candidates (iPhone medium Dynamic Island and iPad 13-inch, zh-Hant/en). Pixel dimensions are validated and JPEGs are opaque. The workflow does not sign in to an account or submit to Apple; review the content and language manually. It is NOT a substitute for IAP screenshots.
- StoreKit 1008.1 diagnostics and existing product settings stay untouched. TestFlight signing remains explicitly owner-dispatched using ChaiClassics Shared TestFlight with the reviewed source commit.

## Competition acceptance gates (do not bypass)
1. Use a separate, access-controlled test deployment and genuine signed physical device. Confirm Apple Game Center certificate pins/rotation and signature against actual proof; confirm App Attest chain, receipt signer trust, expected signed category/version and real assertion hashing against genuine artifacts. Do not print/store raw identity proofs, keys, receipts or account identifiers in public CI logs.
2. Verify actual D1 migrations, transaction concurrency, one-time nonce, replay, resource budget and enrollment recovery. Test physical devices, reinstall/recovery, wrong account, offline behavior and moderation. No public routes until private acceptance succeeds.
3. Non-Arcade GameKit verification signs teamPlayerID while Apple's server leaderboard submissions require gamePlayerID. Establish a trustworthy documented mapping before enabling publication. Never accept an unsigned player ID from a client, never submit raw guest counters directly, never use player name as identity. Keep the 20 achievements and 3 leaderboard IDs unchanged.
4. Finish publication reconciliation, player recovery and operator moderation; publish bilingual competition rules, privacy policy and App Store privacy disclosures before enabling data transmission. Local guest play remains available with no server. No ban based solely on clock anomaly or tapping speed.
5. Set reviewed server secrets, private test origin, allowlisted build/category and resource limits. No public DNS route, scheduler, or production publication until explicit approval. Existing Cloudflare Foundation must not be rerun to update an existing Worker. Use Cloudflare Private Update only after reviewing the current private version.
6. Game Center components require separate Apple review before public availability.

Apple references:
- https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server
- https://developer.apple.com/documentation/devicecheck/establishing-your-app-s-integrity
- https://developer.apple.com/documentation/gamekit/gklocalplayer/fetchitems(foridentityverificationsignature:)
- https://developer.apple.com/documentation/appstoreconnectapi/game-center-leaderboards-scores
- https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-game-center-components

## Store and release checks
- StoreKit 1 and 2 returned 0/8 in TestFlight on iOS 27.3; App Store Connect product ID, price schedules, 175 territories and localizations have been read back. All eight review screenshots are missing; absence is not proven to cause sandbox catalog failure. Do not change pricing or recreate products to troubleshoot. Re-test existing build on a second device and contact Apple if unresolved.
- Use genuine screenshots showing actual IAP purchase entry once products load. Never fabricate a completed transaction, price or purchase UI.
- Current iOS uses system CryptoKit, Keychain, HTTPS, StoreKit, GameKit and DeviceCheck; no independent encryption package is declared in the XcodeGen project. Apple normally exempts encryption limited to Apple's OS from export documentation. The owner must confirm the classification (and reassess for later dependencies) before setting ITSAppUsesNonExemptEncryption=false; this batch deliberately does not make that legal declaration.
- https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption
- https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption
- https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/

No live App Store submission, pricing mutation, signing asset mutation or production anti-cheat enablement is authorized by this document. CI results and actual deployment must be verified separately.

## Physical-device diagnostic candidate (2026-12-09)
- In a TestFlight sandbox-receipt build, Settings offers a one-time, explicitly confirmed Apple device validation diagnostic. It generates a separate App Attest test key and an assertion; it does not enroll the player, submit scores, upload raw data to the developer, or alter existing save files. The diagnostic journal prevents automatic retry even after interruption. Do not reinstall repeatedly to generate more keys; Apple's fraud metric can count attestations. The receipt filename is a UI hint, not a security boundary.
- The report is intentionally limited to public certificate URL and issuer hash, lengths, public AAGUID, RP ID equality, counter, local signature comparison for both digest interpretations, signed category/version if present, and error domain/code. It does not export player identifiers, salts, signatures, key identifiers, raw attestations or receipts. Local verification against the leaf certificate is diagnostic only; it does not establish trusted chain, nonce or receipt validation.
- A new server-only composition wires the existing pinned Game Center resolver, bundled Apple App Attest CA, pinned CMS receipt verifier and private HTTP services. Independent review of genuine signer certificates and real receipt format remains mandatory; no pins are learned from untrusted client requests. No production Worker route changed.
- Apple WWDC26 explains that assertion extensions are available on iOS 27 and later. The private composition now supports explicit legacy testing with requireExtensions=false AND allowLegacyExtensions=true. Absent extensions cannot establish signed build/category; malformed or unapproved present extensions still fail. The strict policy is unchanged by default. Before production, design an enrollment-bound anti-downgrade policy, test on actual older OS and review whether legacy devices are eligible for competition.
- References: https://developer.apple.com/videos/play/wwdc2026/201/ ; https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server ; https://developer.apple.com/documentation/devicecheck/assessing-fraud-risk .
