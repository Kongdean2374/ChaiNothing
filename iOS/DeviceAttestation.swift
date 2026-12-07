import Foundation
import DeviceCheck
import CryptoKit

// Not called by the UI until a trusted enrollment/sync endpoint exists.
// The caller must retain the key ID securely and use server-issued challenges.
enum DeviceAttestation {
    enum Failure: Error { case unavailable, invalidInput }
    static var supported: Bool { DCAppAttestService.shared.isSupported }

    static func generateKey() async throws -> String {
        guard supported else { throw Failure.unavailable }
        return try await DCAppAttestService.shared.generateKey()
    }

    static func attest(keyId: String, challenge: Data) async throws -> Data {
        guard supported else { throw Failure.unavailable }
        guard !keyId.isEmpty, challenge.count == 32 else { throw Failure.invalidInput }
        return try await DCAppAttestService.shared.attestKey(keyId,
            clientDataHash: Data(SHA256.hash(data: challenge)))
    }

    static func assert(keyId: String, requestBytes: Data) async throws -> Data {
        guard supported else { throw Failure.unavailable }
        guard !keyId.isEmpty, !requestBytes.isEmpty, requestBytes.count <= 16384 else { throw Failure.invalidInput }
        return try await DCAppAttestService.shared.generateAssertion(keyId,
            clientDataHash: Data(SHA256.hash(data: requestBytes)))
    }
}
