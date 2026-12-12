import Foundation
import CryptoKit
import SwiftUI
import Security
import UIKit

// Owner credentials are optional, device-only and never copied to UserDefaults,
// logs or public APIs. Production builds never activate this test session.
private enum OwnerTokenStore {
    static func account(for playerID: String) -> String {
        Data(SHA256.hash(data: Data(playerID.utf8))).base64EncodedString()
    }
    private static func query(for playerID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "cc.chaihome.nothing.owner-access",
         kSecAttrAccount as String: "temporary-token." + account(for: playerID)]
    }
    static func load(for playerID: String) -> String? {
        var q = query(for: playerID)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data, let token = String(data: data, encoding: .utf8),
              CompetitionAPI.validOwnerToken(token) else { return nil }
        return token
    }
    static func save(_ token: String, for playerID: String) -> Bool {
        guard CompetitionAPI.validOwnerToken(token) else { return false }
        let data = Data(token.utf8)
        var q = query(for: playerID)
        let updated = SecItemUpdate(q as CFDictionary,
            [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    static func remove(for playerID: String) -> Bool {
        let result = SecItemDelete(query(for: playerID) as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }
}

@MainActor
final class OwnerSyncSession: ObservableObject {
    @Published private var token = ""
    @Published private(set) var remembering = false
    @Published private(set) var automatic = false
    @Published private(set) var busy = false
    @Published private(set) var result = ""
    @Published private(set) var checkpoint: CompetitionCheckpoint?
    @Published private(set) var remainingSeconds = 0
    private var initialized = false
    private var nextAttempt: TimeInterval = 0
    private var deadline: TimeInterval = 0
    private var observedPlayerID: String?
    private var lastAuthenticationEvent: String?
    private var accountGeneration = UUID()
    private var requiresManualRetry = false
    private var transientFailures = 0
    private let store = CompetitionCheckpointStore(ownerMode: true)
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var currentToken: String {
        guard let player = observedPlayerID, GameCenterIdentityProof.isCurrentPlayer(player) else { return "" }
        return token
    }

    func observeAccountChange(_ playerID: String?) -> Bool {
        guard lastAuthenticationEvent != playerID else { return false }
        lastAuthenticationEvent = playerID
        accountGeneration = UUID()
        return true
    }

    func activate(gameCenter: GameCenterAccess, play: PlayModel) {
        guard AttestDeviceDiagnostic.visible else { return }
        let player = gameCenter.verifiedPlayerID
        if !initialized || observedPlayerID != player {
            initialized = true
            observedPlayerID = player
            accountGeneration = UUID()
            let saved = player.flatMap { OwnerTokenStore.load(for: $0) }
            token = saved ?? ""
            remembering = saved != nil
            automatic = remembering && automaticPreference.map { UserDefaults.standard.bool(forKey: $0) } == true
            requiresManualRetry = false
            transientFailures = 0
            nextAttempt = 0
            deadline = 0
            remainingSeconds = 0
            result = ""
            reload(gameCenter: gameCenter)
        }
        if let checkpoint { play.prepareCompetition(checkpoint) }
    }

    private var automaticPreference: String? {
        observedPlayerID.map { "ownerAutoSync." + OwnerTokenStore.account(for: $0) }
    }

    private func persistAutomaticPreference() {
        if let automaticPreference {
            UserDefaults.standard.set(remembering && automatic, forKey: automaticPreference)
        }
    }

    func rememberToken(_ enabled: Bool) {
        guard let player = observedPlayerID, GameCenterIdentityProof.isCurrentPlayer(player) else { return }
        if enabled {
            guard OwnerTokenStore.save(token, for: player) else {
                result = commerceText("無法安全保存金鑰", "Could not securely remember token")
                return
            }
        } else if !OwnerTokenStore.remove(for: player) {
            result = commerceText("無法移除金鑰，請重試", "Could not forget token; retry")
            return
        }
        remembering = enabled
        persistAutomaticPreference()
    }

    func updateToken(_ replacement: String) {
        guard let player = observedPlayerID, GameCenterIdentityProof.isCurrentPlayer(player) else { return }
        if remembering {
            rememberToken(false)
            guard !remembering else { return }
        }
        token = replacement
        requiresManualRetry = false
        transientFailures = 0
        nextAttempt = 0
        result = ""
    }

    func setAutomatic(_ value: Bool) {
        guard let player = observedPlayerID, GameCenterIdentityProof.isCurrentPlayer(player) else { return }
        automatic = value
        requiresManualRetry = false
        transientFailures = 0
        nextAttempt = 0
        persistAutomaticPreference()
    }

    func forget() {
        guard let player = observedPlayerID, GameCenterIdentityProof.isCurrentPlayer(player) else { return }
        rememberToken(false)
        guard !remembering else { return }
        automatic = false
        token = ""
        result = ""
        requiresManualRetry = false
        transientFailures = 0
        persistAutomaticPreference()
    }

    private func reload(gameCenter: GameCenterAccess) {
        do {
            let saved = try store.load()
            checkpoint = saved?.playerID == gameCenter.verifiedPlayerID ? saved : nil
            if saved != nil && checkpoint == nil {
                result = commerceText("請登入原註冊帳號，紀錄仍保留", "Sign in with the enrolled account; records retained")
            }
        } catch {
            checkpoint = nil
            result = commerceText("同步紀錄無法驗證，未清除資料", "Sync records cannot be verified; data retained")
        }
    }

    func tick(gameCenter: GameCenterAccess, play: PlayModel) {
        guard AttestDeviceDiagnostic.visible else { return }
        activate(gameCenter: gameCenter, play: play)
        let seconds = Int(ceil(max(0, deadline - uptime)))
        if seconds != remainingSeconds { remainingSeconds = seconds }
        guard automatic, !requiresManualRetry, !busy, remainingSeconds == 0,
              uptime >= nextAttempt, UIApplication.shared.applicationState == .active,
              let checkpoint,
              CompetitionAPI.validOwnerToken(token) else { return }
        let delta = play.competitionState(for: checkpoint.playerID)
            .flatMap { CompetitionTotals(play: $0).delta(from: checkpoint.baseline) }
        guard checkpoint.pending != nil || (delta?.elapsedMs ?? 0) > 0 else { return }
        nextAttempt = uptime + 30
        let generation = accountGeneration
        Task {
            guard generation == accountGeneration, gameCenter.verifiedPlayerID == checkpoint.playerID else { return }
            await run(enroll: false, gameCenter: gameCenter, play: play, automaticAttempt: true)
        }
    }

    func run(enroll: Bool, gameCenter: GameCenterAccess, play: PlayModel, automaticAttempt: Bool = false) async {
        activate(gameCenter: gameCenter, play: play)
        guard !busy, AttestDeviceDiagnostic.visible,
              UIApplication.shared.applicationState == .active,
              let player = gameCenter.verifiedPlayerID,
              CompetitionAPI.validOwnerToken(token) else { return }
        if !enroll && remainingSeconds > 0 { return }
        nextAttempt = uptime + 30
        busy = true
        requiresManualRetry = false
        if !automaticAttempt { transientFailures = 0 }
        result = commerceText("處理中…", "Working…")
        let generation = accountGeneration
        let sameAccount = {
            generation == self.accountGeneration && gameCenter.verifiedPlayerID == player
        }
        let canContinue = { sameAccount() && UIApplication.shared.applicationState == .active }
        defer {
            busy = false
            if gameCenter.verifiedPlayerID == player {
                if !sameAccount() {
                    result = commerceText("登入狀態已變更，請重試", "Sign-in changed; retry sync")
                }
                reload(gameCenter: gameCenter)
            }
            activate(gameCenter: gameCenter, play: play)
        }
        do {
            let checkedSnapshot: () throws -> PlayState = {
                guard canContinue() else { throw CompetitionSyncRunner.Failure.interrupted }
                return try play.persistedCompetitionSnapshot(playerID: player, enrolling: enroll)
            }
            let api = try CompetitionAPI(origin: CompetitionAPI.ownerOrigin, ownerToken: token)
            if enroll {
                let runner = CompetitionEnrollmentRunner(api: api, snapshot: checkedSnapshot,
                    identityStillCurrent: { $0 == player && sameAccount() })
                let outcome = try await runner.runExplicitEnrollment()
                guard sameAccount() else { return }
                switch outcome {
                case .enrolled: result = commerceText("測試裝置已註冊", "Test device enrolled")
                case .alreadyEnrolled: result = commerceText("測試裝置已註冊，無須重複", "Already enrolled")
                case .recovered: result = commerceText("已確認先前的註冊", "Enrollment recovered")
                }
            } else {
                let runner = CompetitionSyncRunner(api: api, snapshot: checkedSnapshot,
                    observedStatus: { status in
                        guard sameAccount() else { return }
                        let now = api.serverTimeMs ?? Int64(Date().timeIntervalSince1970 * 1000)
                        self.setCooldown(ms: status.lastSyncMs + 300_000 - now)
                    }, identityStillCurrent: { $0 == player && canContinue() })
                let outcome = try await runner.runExplicitSync()
                guard sameAccount() else { return }
                transientFailures = 0
                switch outcome {
                case .notEnrolled:
                    result = commerceText("請先註冊", "Enroll first")
                    requiresManualRetry = true
                case .noNewData:
                    result = commerceText("沒有新紀錄", "No new data")
                case .synchronized:
                    result = commerceText("私人同步成功", "Private sync succeeded")
                case .coolingDown(let ms):
                    setCooldown(ms: ms)
                    result = commerceText("同步冷卻中，紀錄已保留", "Cooling down; records retained")
                case .restricted:
                    result = commerceText("測試帳號受限", "Test account restricted")
                    requiresManualRetry = true
                case .resetRequired, .mismatch:
                    result = commerceText("紀錄不一致，已停止", "Record mismatch; stopped")
                    requiresManualRetry = true
                }
            }
        } catch where sameAccount() && UIApplication.shared.applicationState != .active {
            result = commerceText("同步已暫停，回前景可重試", "Sync paused; retry in the foreground")
        } catch let CompetitionAPI.Failure.rejected(status, code) {
            guard sameAccount() else { return }
            if status == 429 || (status == 409 && code == "unavailable") {
                result = commerceText("伺服器暫不接受同步，紀錄已保留", "Server not accepting sync yet; records retained")
                backOff()
            } else if status == 404 {
                requiresManualRetry = true
                result = commerceText("私人授權已失效或尚未啟用", "Private authorization expired or unavailable")
            } else {
                let safe = code.utf8.count <= 64 && code.utf8.allSatisfy {
                    (97...122).contains($0) || (48...57).contains($0) || $0 == 95
                } ? code : "unavailable"
                result = commerceText("同步未完成，紀錄已保留", "Sync incomplete; records retained") + " (HTTP \(status) · \(safe))"
                if status < 500 { requiresManualRetry = true }
                else { backOff() }
            }
        } catch let error as URLError {
            guard sameAccount() else { return }
            result = commerceText("網路暫時無法使用，紀錄已保留", "Network unavailable; records retained") + " (\(error.errorCode))"
            backOff()
        } catch {
            guard sameAccount() else { return }
            requiresManualRetry = true
            result = commerceText("驗收未完成，紀錄已保留", "Test incomplete; records retained") + " (\((error as NSError).code))"
        }
    }

    private func backOff() {
        transientFailures += 1
        if transientFailures >= 5 {
            requiresManualRetry = true
            result += commerceText("。請手動重試。", ". Retry manually.")
        } else {
            nextAttempt = uptime + Double(30 << (transientFailures - 1))
        }
    }

    private func setCooldown(ms: Int64) {
        let bounded = max(0, min(300_000, ms))
        deadline = uptime + Double(bounded) / 1000
        remainingSeconds = Int((bounded + 999) / 1000)
    }
}
