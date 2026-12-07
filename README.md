# ChaiNothing

Nothing.

Free, offline-first, native iOS game. Three numbers: active foreground time, taps, and verified spending.

## Scope
- No ads, accounts, background time, analytics dashboard, or additional gameplay.
- Taps (including multi-touch and physical autoclickers) count only on the main play surface.
- Time counts only while the application is active. No wall-clock time is credited.
- Local counters and commerce data remain separate.
- Game Center submissions must remain disabled until server verification is implemented.
- No secrets in this public repository.

## Development
Requires Xcode and XcodeGen. Run `xcodegen generate --spec project.yml` then open ChaiNothing.xcodeproj.
CI builds unsigned for the iOS simulator and runs core tests. Device installation requires signing separately.

## Status
P0 prototype: core interface, foreground clock, touches, haptics, authenticated local persistence, localization. StoreKit, Game Center, online anti-cheat, signing and App Store submission are separate milestones, not claimed complete.

Bundle ID: cc.chaihome.nothing (provisional). Minimum iOS 18.

Nothing.

## Offline-first UX
The app does not initialize Game Center authentication on launch. The trophy opens a local achievements sheet; only an explicit optional Game Center action initializes GameKit authentication. The twenty local achievements are derived from existing play state, without a separate login or additional database. They are not automatically submitted to Apple. StoreKit may independently communicate with Apple's commerce service. Competitive synchronization and backend public routes remain disabled.
