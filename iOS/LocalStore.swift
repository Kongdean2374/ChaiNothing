import Foundation
import CryptoKit
import Security

struct LocalStore {
    enum StoreError: Error { case keychain(OSStatus), invalidData, missingKey }
    private struct Envelope: Codable { let payload: Data; let mac: Data }
    private let service = "cc.chaihome.nothing.local-state"
    private var url: URL {
        get throws {
            let directory = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
            return directory.appendingPathComponent("play-v1.json")
        }
    }

    private func key(create: Bool) throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "play-v1",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess {
            guard let data = item as? Data, data.count == 32 else { throw StoreError.invalidData }
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound else { throw StoreError.keychain(status) }
        guard create else { throw StoreError.missingKey }
        let generated = SymmetricKey(size: .bits256)
        let data = generated.withUnsafeBytes { Data($0) }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "play-v1",
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]
        let added = SecItemAdd(attributes as CFDictionary, nil)
        if added == errSecDuplicateItem { return try key(create: false) }
        guard added == errSecSuccess else { throw StoreError.keychain(added) }
        return generated
    }

    func load() throws -> PlayState {
        let path = try url
        let bytes: Data
        do { bytes = try Data(contentsOf: path) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain &&
            error.code == NSFileReadNoSuchFileError {
            return PlayState()
        }
        let envelope = try JSONDecoder().decode(Envelope.self, from: bytes)
        let secret = try key(create: false)
        guard HMAC<SHA256>.isValidAuthenticationCode(envelope.mac,
            authenticating: envelope.payload, using: secret) else { throw StoreError.invalidData }
        let state = try JSONDecoder().decode(PlayState.self, from: envelope.payload)
        guard state.isValid else { throw StoreError.invalidData }
        return state
    }

    func save(_ state: PlayState) throws {
        guard state.isValid else { throw StoreError.invalidData }
        let secret = try key(create: true)
        let payload = try JSONEncoder().encode(state)
        let mac = Data(HMAC<SHA256>.authenticationCode(for: payload, using: secret))
        let bytes = try JSONEncoder().encode(Envelope(payload: payload, mac: mac))
        try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
