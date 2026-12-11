import Foundation
import SwiftUI
import Security
import UIKit

// Owner credentials are optional, device-only and never copied to UserDefaults,
// logs or public APIs. Production builds never activate this test session.
private enum OwnerTokenStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "cc.chaihome.nothing.owner-access",
         kSecAttrAccount as String: "temporary-token"]
    }
    static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data, let token = String(data: data, encoding: .utf8),
              CompetitionAPI.validOwnerToken(token) else { return nil }
        return token
    }
    static func save(_ token: String) -> Bool {
        guard CompetitionAPI.validOwnerToken(token) else { return false }
        let data = Data(token.utf8)
        let updated = SecItemUpdate(query as CFDictionary,
            [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    @discardableResult static func remove() -> Bool {
        let result = SecItemDelete(query as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }
}

@MainActor
final class OwnerSyncSession: ObservableObject {
    @Published var token = ""
    @Published private(set) var remembering = false
    @Published var automatic = false
    @Published private(set) var busy = false
    @Published private(set) var result = ""
    @Published private(set) var checkpoint: CompetitionCheckpoint?
    @Published private(set) var remainingSeconds = 0
    private var initialized = false
    private var nextAttempt: TimeInterval = 0
    private var deadline: TimeInterval = 0
    private var observedPlayerID: String?
    private var requiresManualRetry = false
    private let store = CompetitionCheckpointStore(ownerMode: true)
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func activate(gameCenter: GameCenterAccess) {
        guard AttestDeviceDiagnostic.visible else { return }
        if !initialized {
            initialized = true
            if let saved = OwnerTokenStore.load() {
                token = saved
                remembering = true
                automatic = UserDefaults.standard.bool(forKey: "ownerAutoSync")
            }
            reload(gameCenter: gameCenter)
        }
        if observedPlayerID != gameCenter.verifiedPlayerID {
            observedPlayerID = gameCenter.verifiedPlayerID
            requiresManualRetry = false
            nextAttempt = 0
            deadline = 0
            remainingSeconds = 0
            result = ""
            reload(gameCenter: gameCenter)
        }
    }

    func rememberToken(_ enabled: Bool) {
        if enabled {
            guard OwnerTokenStore.save(token) else {
                result = commerceText("無法安全保存金鑰", "Could not securely remember token")
                return
            }
        } else if !OwnerTokenStore.remove() {
            result = commerceText("無法移除金鑰，請重試", "Could not forget token; retry")
            return
        }
        remembering = enabled
        UserDefaults.standard.set(enabled && automatic, forKey: "ownerAutoSync")
    }

    func tokenChanged() {
        requiresManualRetry = false
        nextAttempt = 0
        if remembering {
            // Editing a saved credential invalidates the stored credential.
            // Save the replacement only after the user explicitly opts in again.
            rememberToken(false)
        }
    }

    func setAutomatic(_ value: Bool) {
        automatic = value
        requiresManualRetry = false
        nextAttempt = 0
        UserDefaults.standard.set(remembering && value, forKey: "ownerAutoSync")
    }

    func forget() {
        rememberToken(false)
        guard !remembering else { return }
        automatic = false
        token = ""
        result = ""
        requiresManualRetry = false
        UserDefaults.standard.set(false, forKey: "ownerAutoSync")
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

    func tick(gameCenter: GameCenterAccess, snapshot: @escaping () throws -> PlayState) {
        guard AttestDeviceDiagnostic.visible else { return }
        activate(gameCenter: gameCenter)
        let seconds = Int(ceil(max(0, deadline - uptime)))
        if seconds != remainingSeconds { remainingSeconds = seconds }
        guard automatic, !requiresManualRetry, !busy, remainingSeconds == 0,
              uptime >= nextAttempt, UIApplication.shared.applicationState == .active,
              gameCenter.verifiedPlayerID != nil, checkpoint != nil,
              CompetitionAPI.validOwnerToken(token) else { return }
        nextAttempt = uptime + 30
        Task { await run(enroll: false, gameCenter: gameCenter, snapshot: snapshot) }
    }

    func run(enroll: Bool, gameCenter: GameCenterAccess, snapshot: @escaping () throws -> PlayState) async {
        guard !busy, AttestDeviceDiagnostic.visible,
              UIApplication.shared.applicationState == .active,
              let player = gameCenter.verifiedPlayerID,
              CompetitionAPI.validOwnerToken(token) else { return }
        if !enroll && remainingSeconds > 0 { return }
        nextAttempt = uptime + 30
        busy = true
        requiresManualRetry = false
        result = commerceText("處理中…", "Working…")
        defer {
            busy = false
            reload(gameCenter: gameCenter)
        }
        do {
            let checkedSnapshot: () throws -> PlayState = {
                guard gameCenter.verifiedPlayerID == player else { throw CompetitionSyncRunner.Failure.wrongAccount }
                return try snapshot()
            }
            let api = try CompetitionAPI(origin: CompetitionAPI.ownerOrigin, ownerToken: token)
            if enroll {
                let runner = CompetitionEnrollmentRunner(api: api, snapshot: checkedSnapshot)
                switch try await runner.runExplicitEnrollment() {
                case .enrolled: result = commerceText("測試裝置已註冊", "Test device enrolled")
                case .alreadyEnrolled: result = commerceText("測試裝置已註冊，無須重複", "Already enrolled")
                case .recovered: result = commerceText("已確認先前的註冊", "Enrollment recovered")
                }
            } else {
                let runner = CompetitionSyncRunner(api: api, snapshot: checkedSnapshot, observedStatus: { [weak self] status in
                    guard let self, gameCenter.verifiedPlayerID == player else { return }
                    let now = api.serverTimeMs ?? Int64(Date().timeIntervalSince1970 * 1000)
                    self.setCooldown(ms: status.lastSyncMs + 300_000 - now)
                })
                switch try await runner.runExplicitSync() {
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
        } catch let CompetitionAPI.Failure.rejected(status, code) {
            if status == 429 || (status == 409 && code == "unavailable") {
                nextAttempt = uptime + 30
                result = commerceText("伺服器暫不接受同步，紀錄已保留", "Server not accepting sync yet; records retained")
            } else if status == 404 {
                requiresManualRetry = true
                result = commerceText("私人授權已失效或尚未啟用", "Private authorization expired or unavailable")
            } else {
                let safe = code.utf8.count <= 64 && code.utf8.allSatisfy {
                    (97...122).contains($0) || (48...57).contains($0) || $0 == 95
                } ? code : "unavailable"
                result = commerceText("同步未完成，紀錄已保留", "Sync incomplete; records retained") + " (HTTP \(status) · \(safe))"
                if status < 500 { requiresManualRetry = true }
            }
        } catch let error as URLError {
            nextAttempt = uptime + 30
            result = commerceText("網路暫時無法使用，紀錄已保留", "Network unavailable; records retained") + " (\(error.errorCode))"
        } catch {
            requiresManualRetry = true
            result = commerceText("驗收未完成，紀錄已保留", "Test incomplete; records retained") + " (\((error as NSError).code))"
        }
    }

    private func setCooldown(ms: Int64) {
        let bounded = max(0, min(300_000, ms))
        deadline = uptime + Double(bounded) / 1000
        remainingSeconds = Int((bounded + 999) / 1000)
    }
}
