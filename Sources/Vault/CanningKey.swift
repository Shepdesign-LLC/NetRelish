// CanningKey.swift — the key that signs a canned jar's record, and the pins that keep each
// canned jar's fingerprint apart from its record (ADR 0043, after ADR 0030).
//
// The key is made in this Mac's Secure Enclave where it can be: it never leaves the chip,
// and every signature asks for Touch ID or the Mac's password. Making one needs the
// keychain-access-groups entitlement, which ADR 0006 leaves to the App Store submission, so
// until then (and on a Mac without the chip) the key is a P-256 key in the login Keychain,
// and the Mac asks for Touch ID or its password before it signs. The record says which.
//
// Both live in the login Keychain like the Me card (VaultStore): one service, never
// synchronizable, ACL'd to the app's code signature. Nothing here talks to a network.

import CryptoKit
import Foundation
import LocalAuthentication
import Pantry
import Security

/// The app's signer: the Secure Enclave key, else the Keychain key.
struct MacCanSigner: CanSigner {
    static let live = MacCanSigner(keychain: CanningKeychain(service: "com.shepdesign.netrelish.canning"))

    let keychain: CanningKeychain

    /// What the Touch ID or password prompt says after "NetRelish is trying to…".
    static let reason = "sign the record of the jar you’re canning"

    func sign(_ record: Data) async throws -> CanSignature {
        let context = LAContext()
        context.localizedReason = Self.reason
        if SecureEnclave.isAvailable, let key = try? enclaveKey(context) {
            // Signing with this key is what asks for Touch ID; a Cancel there stops canning.
            let publicKey = key.publicKey.x963Representation
            let data = try CanSignature.signingData(record: record, publicKey: publicKey, signer: .secureEnclave)
            let signature = try key.signature(for: data)
            return CanSignature(signature: signature.derRepresentation,
                                publicKey: publicKey, signer: .secureEnclave)
        }
        // No Secure Enclave key: the Mac asks first, then the Keychain key signs.
        _ = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: Self.reason)
        let key = try keychainKey()
        let publicKey = key.publicKey.x963Representation
        let data = try CanSignature.signingData(record: record, publicKey: publicKey, signer: .keychain)
        return CanSignature(signature: try key.signature(for: data).derRepresentation,
                            publicKey: publicKey, signer: .keychain)
    }

    /// This Mac's Secure Enclave key, made the first time. Making it or reading it back
    /// asks nothing; signing with it does.
    private func enclaveKey(_ context: LAContext) throws -> SecureEnclave.P256.Signing.PrivateKey {
        if let stored = try keychain.read("secure-enclave-key") {
            return try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: stored, authenticationContext: context)
        }
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                           [.privateKeyUsage, .userPresence], &error) else {
            throw error.map { $0.takeRetainedValue() as Error } ?? VaultError(status: errSecParam)
        }
        let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access, authenticationContext: context)
        // Only an encrypted handle the chip can use: the key itself never leaves it.
        try keychain.write(key.dataRepresentation, "secure-enclave-key")
        return key
    }

    /// The Keychain key, made the first time.
    private func keychainKey() throws -> P256.Signing.PrivateKey {
        if let stored = try keychain.read("keychain-key") {
            return try P256.Signing.PrivateKey(rawRepresentation: stored)
        }
        let key = P256.Signing.PrivateKey()
        try keychain.write(key.rawRepresentation, "keychain-key")
        return key
    }
}

/// Each canned jar's pin, as a Keychain item named for the jar.
struct KeychainCanPins: CanPins {
    static let live = KeychainCanPins(keychain: CanningKeychain(service: "com.shepdesign.netrelish.canning"))

    let keychain: CanningKeychain

    /// The existing pin items are the registry: older installs need no database-led backfill.
    func jarIds() throws -> Set<String> {
        Set(try keychain.accounts().filter { $0.hasPrefix("pin:") }.map { String($0.dropFirst(4)) })
    }

    func pin(_ pin: CanPin, for jarId: String) throws {
        try keychain.write(try JSONEncoder().encode(pin), Self.account(for: jarId))
    }

    func pin(for jarId: String) -> CanPin? {
        guard let data = try? keychain.read(Self.account(for: jarId)) else { return nil }
        return try? JSONDecoder().decode(CanPin.self, from: data)
    }

    func unpin(_ jarId: String) throws {
        try keychain.delete(Self.account(for: jarId))
    }

    static func account(for jarId: String) -> String { "pin:\(jarId)" }
}

/// Generic-password items under one service in the login Keychain, never synchronizable.
struct CanningKeychain: Sendable {
    let service: String

    func accounts() throws -> [String] {
        var q = query("")
        q.removeValue(forKey: kSecAttrAccount as String)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let items = out as? [[String: Any]] else {
            throw VaultError(status: status)
        }
        return try items.map { item in
            guard let account = item[kSecAttrAccount as String] as? String else {
                throw VaultError(status: errSecDecode)
            }
            return account
        }
    }

    func read(_ account: String) throws -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = out as? Data else { throw VaultError(status: status) }
        return data
    }

    func write(_ data: Data, _ account: String) throws {
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query(account) as CFDictionary, update as CFDictionary)
        switch status {
        case errSecSuccess: return
        case errSecItemNotFound:
            var add = query(account)
            add[kSecValueData as String] = data
            let added = SecItemAdd(add as CFDictionary, nil)
            guard added == errSecSuccess else { throw VaultError(status: added) }
        default: throw VaultError(status: status)
        }
    }

    func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError(status: status) }
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }
}
