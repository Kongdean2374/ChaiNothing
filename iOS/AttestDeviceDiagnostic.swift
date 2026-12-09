import Foundation
import SwiftUI
import CryptoKit
import Security
import GameKit
import UIKit

// Diagnostic-only bounded CBOR decoder. It is not a server trust validator.
struct AttestDiagnosticCBOR {
    indirect enum Value {
        case bytes(Data), text(String), unsigned(UInt64), negative(UInt64)
        case array([Value]), map([(Value, Value)])
        var bytes: Data? { if case .bytes(let value) = self { return value }; return nil }
        var text: String? { if case .text(let value) = self { return value }; return nil }
        var array: [Value]? { if case .array(let value) = self { return value }; return nil }
        func field(_ name: String) -> Value? {
            guard case .map(let entries) = self else { return nil }
            let values = entries.filter { $0.0.text == name }
            return values.count == 1 ? values[0].1 : nil
        }
    }
    enum Failure: Error { case malformed }
    private let bytes: [UInt8]
    private var index = 0
    private var nodes = 0
    init(_ data: Data) throws {
        guard !data.isEmpty, data.count <= 65536 else { throw Failure.malformed }
        bytes = Array(data)
    }
    private mutating func byte() throws -> UInt8 {
        guard index < bytes.count else { throw Failure.malformed }
        defer { index += 1 }
        return bytes[index]
    }
    private mutating func length(_ info: UInt8) throws -> UInt64 {
        if info < 24 { return UInt64(info) }
        guard (24...27).contains(info) else { throw Failure.malformed }
        let count = 1 << Int(info - 24)
        var n: UInt64 = 0
        for _ in 0..<count { n = (n << 8) | UInt64(try byte()) }
        return n
    }
    private mutating func read(depth: Int) throws -> Value {
        nodes += 1
        guard depth <= 10, nodes <= 256 else { throw Failure.malformed }
        let head = try byte()
        let n = try length(head & 31)
        switch head >> 5 {
        case 0: return .unsigned(n)
        case 1: return .negative(n)
        case 2, 3:
            guard n <= UInt64(bytes.count - index) else { throw Failure.malformed }
            let data = Data(bytes[index..<(index + Int(n))])
            index += Int(n)
            if head >> 5 == 2 { return .bytes(data) }
            guard let s = String(data: data, encoding: .utf8) else { throw Failure.malformed }
            return .text(s)
        case 4:
            guard n <= 64 else { throw Failure.malformed }
            var values: [Value] = []
            for _ in 0..<Int(n) { values.append(try read(depth: depth + 1)) }
            return .array(values)
        case 5:
            guard n <= 64 else { throw Failure.malformed }
            var values: [(Value, Value)] = []
            for _ in 0..<Int(n) {
                let key = try read(depth: depth + 1)
                let value = try read(depth: depth + 1)
                values.append((key, value))
            }
            return .map(values)
        default: throw Failure.malformed
        }
    }
    mutating func exact() throws -> Value {
        let result = try read(depth: 0)
        guard index == bytes.count else { throw Failure.malformed }
        return result
    }
    static func decode(_ data: Data) throws -> Value {
        var decoder = try Self(data)
        return try decoder.exact()
    }
}

@MainActor
final class AttestDeviceDiagnostic: ObservableObject {
    @Published private(set) var report = ""
    @Published private(set) var busy = false
    private let store = LocalStore(account: "attest-diagnostic-v1")
    private var attempted = false
    // Receipt name is only a UX gate, not an authorization boundary.
    static var visible: Bool { Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" }
    var canRun: Bool { Self.visible && !attempted && !busy && DeviceAttestation.supported }
    init() {
        do {
            if let saved = try store.loadValue(Optional<String>.self, defaultValue: nil) {
                report = saved
                attempted = true
            }
        } catch {
            attempted = true
            report = "Diagnostic journal unavailable; no new key will be generated."
        }
    }

    private static func hash(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
    private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    private static func random() throws -> Data {
        var data = Data(count: 32)
        let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard status == errSecSuccess else { throw AttestDiagnosticCBOR.Failure.malformed }
        return data
    }
    private static func errorCode(_ error: Error) -> String {
        let e = error as NSError
        return "\(e.domain) (\(e.code))"
    }

    func run() async {
        guard canRun else { return }
        attempted = true
        busy = true
        defer { busy = false }
        // Persist BEFORE generating a key. A crash, cancellation or error never
        // triggers a new key automatically. Separate from competition enrollment.
        do { try store.saveValue(Optional("Diagnostic attempted; interrupted before completion.")) }
        catch { report = "Cannot save diagnostic journal; no key generated."; return }
        var lines = [
            "ChaiNothing device validation v1",
            "UTC: \(ISO8601DateFormatter().string(from: Date()))",
            "Build: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown")",
            "OS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "App Attest supported: \(DeviceAttestation.supported)"
        ]
        if GKLocalPlayer.local.isAuthenticated {
            do {
                let proof = try await GameCenterIdentityProof.fetchForCompetition()
                // Certificate URL is public; never include player ID, salt or signature.
                lines.append("Game Center proof: received")
                lines.append("Game Center public certificate URL: \(proof.publicKeyURL)")
            } catch { lines.append("Game Center proof: \(Self.errorCode(error))") }
        } else { lines.append("Game Center proof: not signed in") }

        var stage = "challenge"
        do {
            let challenge = try Self.random()
            stage = "generateKey"
            let keyID = try await DeviceAttestation.generateKey()
            lines.append("Key generated: yes")
            stage = "attestKey"
            let attestation = try await DeviceAttestation.attest(keyId: keyID, challenge: challenge)
            lines.append("Attestation returned: \(attestation.count) bytes")
            stage = "decode attestation"
            let object = try AttestDiagnosticCBOR.decode(attestation)
            guard object.field("fmt")?.text == "apple-appattest",
                  let statement = object.field("attStmt"),
                  let chain = statement.field("x5c")?.array, chain.count == 2,
                  let leaf = chain[0].bytes, let issuer = chain[1].bytes,
                  let receipt = statement.field("receipt")?.bytes,
                  let auth = object.field("authData")?.bytes, auth.count >= 87,
                  let certificate = SecCertificateCreateWithData(nil, leaf as CFData),
                  let key = SecCertificateCopyKey(certificate)
            else { throw AttestDiagnosticCBOR.Failure.malformed }
            let appHash = Self.hash(Data("D2VU5V6WFF.cc.chaihome.nothing".utf8))
            lines.append("Attestation RP ID matches: \(Data(auth.prefix(32)) == appHash)")
            lines.append("Attestation issuer SHA256: \(Self.hex(Self.hash(issuer)))")
            lines.append("Receipt size: \(receipt.count) bytes")
            lines.append("AAGUID: \(Self.hex(Data(auth[37..<53])))")
            stage = "generateAssertion"
            let request = try Self.random()
            let raw = try await DeviceAttestation.assert(keyId: keyID, requestBytes: request)
            lines.append("Assertion returned: \(raw.count) bytes")
            stage = "decode assertion"
            let assertion = try AttestDiagnosticCBOR.decode(raw)
            guard let sig = assertion.field("signature")?.bytes,
                  let data = assertion.field("authenticatorData")?.bytes, data.count >= 37
            else { throw AttestDiagnosticCBOR.Failure.malformed }
            let counter = data[33..<37].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            let nonce = Self.hash(data + Self.hash(request))
            let digestOK = SecKeyVerifySignature(key, .ecdsaSignatureDigestX962SHA256, nonce as CFData, sig as CFData, nil)
            let messageOK = SecKeyVerifySignature(key, .ecdsaSignatureMessageX962SHA256, nonce as CFData, sig as CFData, nil)
            lines.append("Assertion RP ID matches: \(Data(data.prefix(32)) == appHash)")
            lines.append("Assertion counter: \(counter)")
            lines.append("Assertion signature over nonce digest: \(digestOK)")
            lines.append("Assertion signature over SHA256(nonce): \(messageOK)")
            lines.append("Assertion signed extension bytes: \(data.count - 37)")
            if data.count > 37 {
                let ext = try AttestDiagnosticCBOR.decode(Data(data.dropFirst(37)))
                if let cat = ext.field("apple_validation_category_01")?.bytes, cat.count == 4 {
                    let category = cat.enumerated().reduce(UInt32(0)) { $0 | (UInt32($1.element) << UInt32($1.offset * 8)) }
                    lines.append("Signed validation category: \(category)")
                }
                if let version = ext.field("apple_bundle_version_01")?.text,
                   version.utf8.count <= 128,
                   version.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }) {
                    lines.append("Signed bundle version: \(version)")
                }
            }
            lines.append("Diagnostic completed. Certificate chain and receipt trust NOT verified locally.")
        } catch { lines.append("Failed stage: \(stage) — \(Self.errorCode(error))") }
        lines.append("No player IDs, key IDs, raw proofs or receipts exported. No competition enrollment or score upload.")
        report = lines.joined(separator: "\n")
        do { try store.saveValue(Optional(report)) }
        catch { report += "\nDiagnostic result could not be saved." }
    }
}

struct AttestDeviceDiagnosticView: View {
    @StateObject private var model = AttestDeviceDiagnostic()
    @State private var confirm = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NothingLabel(commerceText("測試版裝置驗證", "Test build device validation"))
            Button { confirm = true } label: {
                NothingRow {
                    Text(commerceText("執行一次裝置驗證診斷", "Run one-time device validation"))
                    Spacer()
                    Image(systemName: "checkmark.shield")
                }
            }.disabled(!model.canRun)
            if model.busy { ProgressView() }
            if !model.report.isEmpty {
                Text(verbatim: model.report).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                Button(commerceText("複製裝置驗證報告", "Copy device validation report")) {
                    UIPasteboard.general.setItems([["public.utf8-plain-text": model.report]],
                        options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                }.frame(minHeight: 44)
            }
        }.confirmationDialog(commerceText("執行一次 Apple 裝置驗證？", "Run Apple device validation once?"),
            isPresented: $confirm, titleVisibility: .visible) {
            Button(commerceText("執行診斷", "Run diagnostics")) { Task { await model.run() } }
            Button(commerceText("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(commerceText("建立一把獨立測試金鑰並向 Apple 驗證。不會傳送戰績或加入排行榜，也不會匯出原始驗證資料。每次安裝僅執行一次。", "Creates one separate test key and requests Apple attestation. No competition enrollment, score upload or raw proof export. Runs once per installation."))
        }
    }
}
