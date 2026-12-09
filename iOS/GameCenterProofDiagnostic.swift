import Foundation
import SwiftUI
import GameKit
import CryptoKit
import Security
import UIKit

// Diagnostic only: Apple HTTPS certificate download + local signature check.
// Does not establish a server trust chain, authorize enrollment, or upload scores.
final class GameCenterDiagnosticRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class GameCenterProofDiagnostic: ObservableObject {
    @Published private(set) var report = ""
    @Published private(set) var busy = false

    func run() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        var lines = ["ChaiNothing Game Center diagnostic v1",
                     "UTC: \(ISO8601DateFormatter().string(from: Date()))",
                     "Build: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown")",
                     "Authenticated: \(GKLocalPlayer.local.isAuthenticated)"]
        var stage = "identity proof"
        do {
            let proof = try await GameCenterIdentityProof.fetchForCompetition()
            lines.append("Identity proof: received")
            lines.append("Public certificate URL: \(proof.publicKeyURL)")
            stage = "certificate download"
            guard let url = URL(string: proof.publicKeyURL),
                  let sig = Data(base64Encoded: proof.signature),
                  let salt = Data(base64Encoded: proof.salt) else { throw Failure.invalid }
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 12
            config.httpShouldSetCookies = false
            config.urlCache = nil
            let session = URLSession(configuration: config, delegate: GameCenterDiagnosticRedirectGuard(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let (stream, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url == url, http.expectedContentLength <= 8192 else { throw Failure.invalid }
            var der = Data()
            for try await byte in stream {
                guard der.count < 8192 else { throw Failure.invalid }
                der.append(byte)
            }
            guard let cert = SecCertificateCreateWithData(nil, der as CFData),
                  let key = SecCertificateCopyKey(cert) else { throw Failure.invalid }
            lines.append("Public certificate SHA256: \(SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined())")
            lines.append("Public certificate size: \(der.count)")
            stage = "identity signature"
            let bundle = Bundle.main.bundleIdentifier ?? ""
            var stamp = proof.timestamp.bigEndian
            var payload = Data(proof.teamPlayerId.utf8)
            payload.append(Data(bundle.utf8))
            payload.append(withUnsafeBytes(of: &stamp) { Data($0) })
            payload.append(salt)
            let valid = SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                                               payload as CFData, sig as CFData, nil)
            let current = GKLocalPlayer.local.isAuthenticated && GKLocalPlayer.local.teamPlayerID == proof.teamPlayerId
            let age = Date().timeIntervalSince1970 * 1000 - Double(proof.timestamp)
            lines.append("Identity signature matches: \(valid)")
            lines.append("Identity unchanged: \(current)")
            lines.append("Proof fresh: \(age >= -30000 && age <= 300000)")
        } catch {
            let e = error as NSError
            lines.append("Failed stage: \(stage) — \(e.domain) (\(e.code))")
        }
        lines.append("Local diagnostic only. Server trust chain not verified. No player IDs, salts, signatures or scores exported.")
        report = lines.joined(separator: "\n")
    }
    enum Failure: Error { case invalid }
}

struct GameCenterProofDiagnosticView: View {
    @ObservedObject var gameCenter: GameCenterAccess
    @StateObject private var diagnostic = GameCenterProofDiagnostic()
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NothingLabel(commerceText("Game Center 身分驗證", "Game Center identity validation"))
            Button { gameCenter.open(.overview) } label: {
                NothingRow {
                    Text(gameCenter.actionTitle)
                    Spacer()
                    Image(systemName: gameCenter.authenticated ? "checkmark.circle" : "person.crop.circle")
                }
            }.disabled(diagnostic.busy)
            Button { Task { await diagnostic.run() } } label: {
                NothingRow {
                    Text(commerceText("執行身分簽章診斷", "Run identity signature diagnostic"))
                    Spacer()
                    Image(systemName: "checkmark.shield")
                }
            }.disabled(diagnostic.busy)
            if diagnostic.busy { ProgressView() }
            if !diagnostic.report.isEmpty {
                Text(verbatim: diagnostic.report).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                Button(commerceText("複製身分驗證報告", "Copy identity validation report")) {
                    UIPasteboard.general.setItems([["public.utf8-plain-text": diagnostic.report]],
                        options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                }.frame(minHeight: 44)
            }
        }
    }
}
