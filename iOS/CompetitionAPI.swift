import Foundation

// Not instantiated on launch, not connected to UI until the server is ready.
// Origin is developer-controlled; no endpoint discovery or user-provided URL.
final class CompetitionAPI {
    enum Failure: Error { case invalidOrigin, invalidResponse, responseTooLarge, rejected(Int, String) }
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    struct Challenge: Decodable {
        let ok: Bool
        let nonce: String
        let expiresMs: Int64
        func bytes() throws -> Data {
            let chars = Array(nonce.utf8)
            guard ok, chars.count == 64 else { throw Failure.invalidResponse }
            func digit(_ c: UInt8) -> UInt8? {
                if (48...57).contains(c) { return c - 48 }
                if (97...102).contains(c) { return c - 87 }
                return nil
            }
            var result = Data()
            for i in stride(from: 0, to: 64, by: 2) {
                guard let a = digit(chars[i]), let b = digit(chars[i+1]) else { throw Failure.invalidResponse }
                result.append(a * 16 + b)
            }
            return result
        }
    }
    struct Enrollment: Decodable {
        let ok: Bool
        let sequence: Int64
        let elapsedMs: Int64
        let taps: Int64
        let startedAtMs: Int64
    }
    private struct StatusEnvelope: Decodable { let ok: Bool }
    private struct FailureEnvelope: Decodable { let code: String?; let error: String? }
    private struct IdentityRequest: Encodable {
        let proof: GameCenterIdentityProof
        let keyId: String
    }
    private struct EnrollmentRequest: Encodable {
        let proof: GameCenterIdentityProof
        let keyId: String
        let nonce: String
        let attestation: String
    }
    private struct SyncRequest: Encodable {
        let proof: GameCenterIdentityProof
        let keyId: String
        let nonce: String
        let batch: CompetitionBatch
        let assertion: String
    }
    private struct SyncEnvelope: Decodable { let ok: Bool }
    static let ownerOrigin = URL(string: "https://api.nothing.chaihome.cc")!
    private let ownerToken: String?
    var ownerMode: Bool { ownerToken != nil }
    static func validOwnerToken(_ token: String) -> Bool {
        token.utf8.count == 64 && token.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    // HTTPS response time is used for cooldown hints, never for authorization.
    private(set) var serverTimeMs: Int64?
    private let origin: URL
    private let session: URLSession
    init(origin: URL, ownerToken: String? = nil) throws {
        guard let c = URLComponents(url: origin, resolvingAgainstBaseURL: false),
              c.scheme == "https", let host = c.host, !host.isEmpty,
              c.user == nil, c.password == nil, c.port == nil || c.port == 443,
              c.path.isEmpty || c.path == "/", c.query == nil, c.fragment == nil
        else { throw Failure.invalidOrigin }
        if let ownerToken {
            guard origin == Self.ownerOrigin, Self.validOwnerToken(ownerToken) else { throw Failure.invalidOrigin }
        }
        self.ownerToken = ownerToken
        self.origin = origin
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    private func post<T: Encodable>(_ path: String, _ payload: T) async throws -> Data {
        let url = origin.appendingPathComponent(ownerMode ? "owner-test/" + path : path)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        if let ownerToken { req.setValue("Bearer " + ownerToken, forHTTPHeaderField: "Authorization") }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONEncoder().encode(payload)
        guard let count = req.httpBody?.count, count <= 96 * 1024 else { throw Failure.invalidResponse }
        let (stream, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        if http.expectedContentLength > 16 * 1024 { throw Failure.responseTooLarge }
        var data = Data()
        for try await byte in stream {
            guard data.count < 16 * 1024 else { throw Failure.responseTooLarge }
            data.append(byte)
        }
        serverTimeMs = nil
        if let header = http.value(forHTTPHeaderField: "Date") {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let date = formatter.date(from: header) {
                serverTimeMs = Int64(date.timeIntervalSince1970 * 1000)
            }
        }
        guard http.statusCode == 200 else {
            let detail = try? JSONDecoder().decode(FailureEnvelope.self, from: data)
            throw Failure.rejected(http.statusCode, detail?.code ?? detail?.error ?? "unavailable")
        }
        return data
    }
    func challenge(proof: GameCenterIdentityProof, keyID: String, enrollment: Bool) async throws -> Challenge {
        let data = try await post(enrollment ? "v1/enrollment/challenge" : "v1/sync/challenge",
                                  IdentityRequest(proof: proof, keyId: keyID))
        let result = try JSONDecoder().decode(Challenge.self, from: data)
        _ = try result.bytes()
        return result
    }
    func enroll(proof: GameCenterIdentityProof, keyID: String, challenge: Challenge,
                attestation: Data) async throws -> Enrollment {
        _ = try challenge.bytes()
        guard !attestation.isEmpty, attestation.count <= 65536 else { throw Failure.invalidResponse }
        let data = try await post("v1/enroll", EnrollmentRequest(proof: proof, keyId: keyID,
                                  nonce: challenge.nonce, attestation: attestation.base64EncodedString()))
        let result = try JSONDecoder().decode(Enrollment.self, from: data)
        guard result.ok, result.sequence == 0, result.elapsedMs == 0, result.taps == 0,
              (0...competitiveMax).contains(result.startedAtMs) else { throw Failure.invalidResponse }
        return result
    }
    func status(proof: GameCenterIdentityProof, keyID: String) async throws -> CompetitionStatus {
        let data = try await post("v1/status", IdentityRequest(proof: proof, keyId: keyID))
        let decoder = JSONDecoder()
        guard try decoder.decode(StatusEnvelope.self, from: data).ok else { throw Failure.invalidResponse }
        let status = try decoder.decode(CompetitionStatus.self, from: data)
        guard status.valid else { throw Failure.invalidResponse }
        return status
    }
    func sync(proof: GameCenterIdentityProof, keyID: String, challenge: Challenge,
              batch: CompetitionBatch, assertion: Data) async throws {
        _ = try challenge.bytes()
        guard batch.valid, !assertion.isEmpty, assertion.count <= 8192 else { throw Failure.invalidResponse }
        let data = try await post("v1/sync", SyncRequest(proof: proof, keyId: keyID,
                                  nonce: challenge.nonce, batch: batch, assertion: assertion.base64EncodedString()))
        guard try JSONDecoder().decode(SyncEnvelope.self, from: data).ok else { throw Failure.invalidResponse }
        // Caller still MUST reconcile authenticated status before acknowledging pending.
    }
}
