// Canning.swift — Can This Jar (ADR 0043, after ADR 0030): a signed record of every page
// sealed in a jar, the lock that keeps the jar as it was, and the check that tells when
// anything in it has changed since.
//
// Canning is tamper-evident, not tamper-proof (ADR 0025), and it encrypts nothing. The
// record lists each sealed page's id, title, address, seal date and the fingerprint of its
// saved copy as it is on disk at canning. It is signed with a key this Mac keeps (in its
// Secure Enclave where it can). The signature binds the record, key and signing origin;
// its fingerprint, key, origin and format are pinned apart from it in the Keychain. A
// record edited, replaced or deleted is noticed as surely as a saved copy that changed.
//
// The record is a file beside the saved copies, not a field on `Jar` (ADR 0043): it is the
// evidence, kept outside the database it vouches for, and the model doesn't change.

import CryptoKit
import Foundation
import GRDB

// MARK: - The record

/// What a canned jar held when it was canned. Its `canonicalData()` bytes are kept
/// exactly in `CannedJar.record` and bound into its signed envelope.
public struct CanRecord: Codable, Equatable, Sendable {
    /// One sealed page, as it was at canning.
    public struct Page: Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let url: String?
        public let sealedAt: Date
        /// SHA-256 of the saved copy, in hex, as `Provenance.fingerprint(of:)` takes it.
        public let fingerprint: String

        public init(id: String, title: String, url: String?, sealedAt: Date, fingerprint: String) {
            self.id = id
            self.title = title
            self.url = url
            self.sealedAt = sealedAt
            self.fingerprint = fingerprint
        }
    }

    /// The record's format.
    public let version: Int
    public let jarId: String
    public let jarName: String
    public let cannedAt: Date
    /// Every page sealed in the jar, in the order they were sealed.
    public let pages: [Page]

    public init(jarId: String, jarName: String, cannedAt: Date, pages: [Page]) {
        version = 1
        self.jarId = jarId
        self.jarName = jarName
        self.cannedAt = cannedAt
        self.pages = pages
    }

    /// The bytes that are signed: JSON with its keys sorted and its dates to the second, so
    /// the same record always makes the same bytes.
    public func canonicalData() throws -> Data {
        try CanRecord.encoder.encode(self)
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Who signed a jar's record.
public enum CanSignerKind: String, Codable, Sendable {
    /// A key made in this Mac's Secure Enclave: it never leaves the chip.
    case secureEnclave
    /// A key kept in this Mac's Keychain, where there's no Secure Enclave to make one in.
    case keychain
    /// A key that only lived for a test.
    case test
}

/// A record's signature, and the public half of the key that made it.
public struct CanSignature: Equatable, Sendable {
    /// P-256 ECDSA over SHA-256 of the versioned signing data, DER.
    public let signature: Data
    /// The P-256 public key, X9.63.
    public let publicKey: Data
    public let signer: CanSignerKind
    /// Nil only for envelopes made before signer provenance was authenticated.
    public let signatureVersion: Int?

    public init(signature: Data, publicKey: Data, signer: CanSignerKind, signatureVersion: Int? = 2) {
        self.signature = signature
        self.publicKey = publicKey
        self.signer = signer
        self.signatureVersion = signatureVersion
    }

    /// Domain-separated, unambiguous bytes shared by the trusted signers and verifier.
    /// The signer kind must come from the key path used, never from a file's claim.
    public static func signingData(record: Data, publicKey: Data, signer: CanSignerKind) throws -> Data {
        struct Envelope: Encodable {
            let purpose = "netrelish.canned-jar"
            let version = 2
            let record: Data
            let publicKey: Data
            let signer: CanSignerKind
        }
        return try CanRecord.encoder.encode(Envelope(record: record, publicKey: publicKey, signer: signer))
    }
}

/// Signs a jar's record. The app's signer may ask for Touch ID or the Mac's password, so
/// it is never called on the main thread.
public protocol CanSigner: Sendable {
    func sign(_ record: Data) async throws -> CanSignature
}

/// A signer whose key lives only as long as it does: for tests, and nothing else.
public struct EphemeralCanSigner: CanSigner {
    private let key: Data

    public init() {
        key = P256.Signing.PrivateKey().rawRepresentation
    }

    public func sign(_ record: Data) async throws -> CanSignature {
        let key = try P256.Signing.PrivateKey(rawRepresentation: key)
        let publicKey = key.publicKey.x963Representation
        let data = try CanSignature.signingData(record: record, publicKey: publicKey, signer: .test)
        return CanSignature(signature: try key.signature(for: data).derRepresentation,
                            publicKey: publicKey, signer: .test)
    }
}

/// A canned jar's fingerprint and key, kept apart from its record, so a record replaced or
/// deleted on disk doesn't go unnoticed.
public struct CanPin: Codable, Equatable, Sendable {
    public let fingerprint: String
    public let publicKey: Data

    /// Nil on old pins: those pins cannot authenticate a signing origin.
    public let signer: CanSignerKind?
    public let signatureVersion: Int?

    public init(fingerprint: String, publicKey: Data, signer: CanSignerKind? = nil, signatureVersion: Int? = nil) {
        self.fingerprint = fingerprint
        self.publicKey = publicKey
        self.signer = signer
        self.signatureVersion = signatureVersion
    }
}

/// Where pins are kept. The app keeps them in the Keychain.
public protocol CanPins: Sendable {
    /// Enumerates trusted identities without consulting the database. Errors must not look empty.
    func jarIds() throws -> Set<String>
    func pin(_ pin: CanPin, for jarId: String) throws
    func pin(for jarId: String) -> CanPin?
    func unpin(_ jarId: String) throws
}

/// Pins kept in memory: for tests.
public final class MemoryCanPins: CanPins, @unchecked Sendable {
    private let lock = NSLock()
    private var pins: [String: CanPin] = [:]

    public init() {}

    public func jarIds() throws -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(pins.keys)
    }

    public func pin(_ pin: CanPin, for jarId: String) throws {
        lock.lock()
        defer { lock.unlock() }
        pins[jarId] = pin
    }

    public func pin(for jarId: String) -> CanPin? {
        lock.lock()
        defer { lock.unlock() }
        return pins[jarId]
    }

    public func unpin(_ jarId: String) throws {
        lock.lock()
        defer { lock.unlock() }
        pins[jarId] = nil
    }
}

/// A canned jar as it is kept: the record exactly as it was signed, its signature, and the
/// public half of the key that signed it.
public struct CannedJar: Codable, Equatable, Sendable {
    /// The record's bytes, exactly as signed.
    public let record: Data
    public let signature: Data
    public let publicKey: Data
    public let signer: CanSignerKind
    /// Missing on legacy envelopes, whose signer label was not signed.
    public let signatureVersion: Int?

    public init(record: Data, signature: CanSignature) {
        self.record = record
        self.signature = signature.signature
        self.publicKey = signature.publicKey
        self.signer = signature.signer
        self.signatureVersion = signature.signatureVersion
    }

    /// The jar's fingerprint: SHA-256 of the record.
    public var fingerprint: String { Provenance.fingerprint(of: record) }

    /// The record, read back.
    public func decodedRecord() throws -> CanRecord {
        try CanRecord.decoder.decode(CanRecord.self, from: record)
    }

    /// Whether the signature is the key's, over exactly these bytes.
    public var isSigned: Bool {
        guard let key = try? P256.Signing.PublicKey(x963Representation: publicKey),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: signature) else { return false }
        let data: Data
        switch signatureVersion {
        case nil: data = record // Legacy content verification only; never authenticates signer.
        case 2:
            guard let envelope = try? CanSignature.signingData(record: record, publicKey: publicKey, signer: signer) else {
                return false
            }
            data = envelope
        default: return false
        }
        return key.isValidSignature(signature, for: data)
    }

    /// What its pin should say. Never promote an unsigned legacy label into a trusted pin.
    public var pin: CanPin {
        CanPin(fingerprint: fingerprint, publicKey: publicKey,
               signer: signatureVersion == 2 ? signer : nil, signatureVersion: signatureVersion)
    }

    /// A signature alone is a self-assertion, not proof of key origin. The app's trusted
    /// signing path must also have pinned this exact origin and key in the Keychain.
    public func verifiedSigner(matching pin: CanPin?) -> CanSignerKind? {
        guard signatureVersion == 2, isSigned, pin == self.pin else { return nil }
        return signer
    }
}

// MARK: - Where records are kept

/// Canned jars' records: one `<jar id>.can` file each, in a folder beside the saved copies.
public struct CanShelf: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The file for a jar, or nil for an id that isn't a plain file name.
    func location(of jarId: String) -> URL? {
        let name = "\(jarId).can"
        guard directory.isFileURL, SnapshotStore.isPlainFileName(jarId), SnapshotStore.isPlainFileName(name) else { return nil }
        return directory.appendingPathComponent(name, isDirectory: false)
    }

    /// Discovers records independently of database rows, including unreadable records.
    public func jarIds() throws -> Set<String> {
        do {
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            return Set(files.filter { $0.pathExtension == "can" }.map { $0.deletingPathExtension().lastPathComponent })
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return [] // A fresh Pantry has no Cans directory yet.
        }
    }

    /// Whether a record is kept for the jar.
    public func contains(_ jarId: String) -> Bool {
        guard let url = location(of: jarId) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// The jar's record, or nil when it was never canned. Throws when a record is there
    /// but can't be read.
    public func read(_ jarId: String) throws -> CannedJar? {
        guard let url = location(of: jarId), FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try NSData(contentsOfFile: url.path, options: []) as Data
        return try JSONDecoder().decode(CannedJar.self, from: data)
    }

    /// Keeps a record. It never replaces one: a jar is canned once.
    func write(_ canned: CannedJar, for jarId: String) throws {
        guard let url = location(of: jarId) else { throw SnapshotStore.Failure.outsideTheStore(jarId) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(canned).write(to: url, options: .withoutOverwriting)
    }

    /// Takes back a record that was just written, when canning couldn't finish.
    func remove(_ jarId: String) {
        guard let url = location(of: jarId) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Marks the jar's record read-only on disk, so an accidental write fails.
    func lock(_ jarId: String) {
        guard let url = location(of: jarId) else { return }
        try? FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
    }
}

extension SnapshotStore {
    /// Marks a saved copy read-only on disk (Finder calls it Locked), so an accidental write
    /// fails. Tamper-resistant, where the record is tamper-evident (ADR 0030).
    func lock(_ path: String) {
        guard let url = try? location(of: path) else { return }
        try? FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
    }
}

// MARK: - The check

/// Something about a canned jar that no longer matches its record.
public enum CanProblem: Hashable, Sendable {
    /// A trusted canned identity no longer has a database row.
    case jarMissing
    /// Identity discovery or verification failed; never treat this as an empty inventory.
    case verificationUnavailable
    /// The record is gone, though its pin says the jar was canned.
    case recordMissing
    /// The record is there but can't be read.
    case recordUnreadable
    /// The record's bytes aren't what its key signed.
    case signatureInvalid
    /// The record, or the key that signed it, isn't the one pinned when the jar was canned.
    case pinMismatch
    /// A page's saved copy or signed metadata has changed since canning.
    case pageChanged(String)
    /// A page in the record is gone from the jar, or its saved copy is.
    case pageMissing(String)
    /// A page sealed in the jar isn't in the record.
    case pageAdded(String)
}

/// A canned jar, checked: what it was canned with, and anything that no longer matches.
public struct CanCheck: Equatable, Sendable {
    public let canned: CannedJar?
    public let record: CanRecord?
    public let problems: [CanProblem]
    /// Only the origin authenticated by both the signature and the trusted pin.
    public let verifiedSigner: CanSignerKind?

    public init(canned: CannedJar?, record: CanRecord?, problems: [CanProblem], pin: CanPin? = nil) {
        self.canned = canned
        self.record = record
        self.problems = problems
        self.verifiedSigner = canned?.verifiedSigner(matching: pin)
    }

    /// Everything still matches.
    public var isIntact: Bool { problems.isEmpty }
}

// MARK: - Can, lock and check

extension PantryStore {
    /// Why a jar can't be canned, or why a canned jar turned something away.
    public enum CanningError: Error, Equatable {
        case noSuchJar
        case alreadyCanned
        /// There's nothing sealed in the jar to vouch for.
        case nothingSealed
        /// A page's saved copy is gone. Its title.
        case copyMissing(String)
        /// A page's saved copy no longer matches the fingerprint taken when it was sealed.
        case copyChanged(String)
        /// The jar changed between building the record and signing it, or the signature is bad.
        case changedWhileSigning
        /// A canned jar takes nothing new and gives nothing up. Its id.
        case jarIsCanned(String)
        /// A canned jar is missing from the database, so every jar stays locked until it's
        /// restored. The jar that was turned away was never canned itself.
        case pantryLocked
    }

    /// Whether a jar is canned: a record is kept for it.
    public func isCanned(_ jarId: String) -> Bool {
        cans.contains(jarId)
    }

    /// The trusted canned identities: every kept record and every Keychain pin, read apart
    /// from the database. Throws, rather than look empty, when either can't be read.
    public func canInventory(pins: any CanPins) throws -> Set<String> {
        try cans.jarIds().union(pins.jarIds())
    }

    /// The jars to lock, from the trusted identities and the jars the database holds. When a
    /// trusted identity is absent, no database row can safely be assumed to be a new jar: an
    /// attacker can change page IDs too. So every jar stays locked until it is restored.
    public static func lockedJarIds(known: Set<String>, current: Set<String>) -> Set<String> {
        known.isSubset(of: current) ? known : known.union(current)
    }

    /// Reconcile the database with both independent sources of canned identities.
    public func cannedJarIds(_ db: Database, pins: any CanPins) throws -> Set<String> {
        let current = Set(try Jar.fetchAll(db).map(\.id))
        return Self.lockedJarIds(known: try canInventory(pins: pins), current: current)
    }

    /// Checks all identities, even those removed or rekeyed in SQLite. Orphaned evidence is
    /// also surfaced on every remaining board, rather than hidden under an unreachable ID.
    public func checkCans(_ db: Database, pins: any CanPins) throws -> [String: CanCheck] {
        try checkCans(db, pins: pins, known: try canInventory(pins: pins))
    }

    /// The same, against an inventory already read (`canInventory`), so a caller that keeps
    /// the inventory reads the Keychain once for both.
    public func checkCans(_ db: Database, pins: any CanPins, known: Set<String>) throws -> [String: CanCheck] {
        let current = Set(try Jar.fetchAll(db).map(\.id))
        let missing = known.subtracting(current)
        var checks: [String: CanCheck] = [:]
        for id in current.union(known).sorted() {
            let pin = pins.pin(for: id)
            let checked = try checkCan(db, jarId: id, pin: pin)
            var problems = checked?.problems ?? (known.contains(id) ? [.recordMissing] : [])
            if !missing.isEmpty {
                problems.removeAll { $0 == .jarMissing }
                problems.insert(.jarMissing, at: 0)
            }
            if checked != nil || !problems.isEmpty {
                checks[id] = CanCheck(canned: checked?.canned, record: checked?.record,
                                      problems: problems, pin: pin)
            }
        }
        return checks
    }

    /// Store writes refuse a canned jar, and every jar while a canned one is missing,
    /// whoever calls: the Bench, Shortcuts or a test. Both inventories count, the records and
    /// the Keychain pins, so deleting a jar's record doesn't unlock it while its pin is there.
    /// An inventory that can't be read refuses too: it never passes for an empty one.
    func requireUncanned(_ db: Database, jarId: String, pins: any CanPins) throws {
        let known = try canInventory(pins: pins)
        guard !known.contains(jarId) else { throw CanningError.jarIsCanned(jarId) }
        let current = Set(try Jar.fetchAll(db).map(\.id))
        guard known.isSubset(of: current) else { throw CanningError.pantryLocked }
    }

    /// The pages a canned jar's record covers: every item sealed in the jar with a saved
    /// copy, in the order they were sealed.
    func canPages(_ db: Database, jarId: String) throws -> [Item] {
        try Item.filter(Item.Columns.jarId == jarId && Item.Columns.state == ItemState.sealed
                        && Item.Columns.snapshotPath != nil)
            .order(Item.Columns.sealedAt, Item.Columns.id)
            .fetchAll(db)
    }

    /// The record Can This Jar would sign, from the jar as it is now: each saved copy is
    /// fingerprinted from disk. A copy that's gone, or that no longer matches the fingerprint
    /// taken when it was sealed, stops canning: a broken page can't be vouched for.
    /// A jar pinned in the Keychain counts as canned even with its record gone, so it can't
    /// be canned again over its pin.
    public func canRecord(_ db: Database, jarId: String, now: Date = Date(), pins: any CanPins) throws -> CanRecord {
        guard let jar = try Jar.fetchOne(db, key: jarId) else { throw CanningError.noSuchJar }
        guard !isCanned(jarId) else { throw CanningError.alreadyCanned }
        do {
            try requireUncanned(db, jarId: jarId, pins: pins)
        } catch CanningError.jarIsCanned(_) {
            throw CanningError.alreadyCanned
        }
        let sealed = try canPages(db, jarId: jarId)
        guard !sealed.isEmpty else { throw CanningError.nothingSealed }
        var pages: [CanRecord.Page] = []
        for item in sealed {
            let name = item.title.isEmpty ? (item.url ?? "Untitled") : item.title
            guard let path = item.snapshotPath, let copy = try? snapshots.read(path) else {
                throw CanningError.copyMissing(name)
            }
            let fingerprint = Provenance.fingerprint(of: copy)
            if let recorded = item.provenance, recorded.fingerprint != fingerprint {
                throw CanningError.copyChanged(name)
            }
            pages.append(CanRecord.Page(id: item.id, title: item.title, url: item.url,
                                        sealedAt: item.sealedAt ?? item.createdAt, fingerprint: fingerprint))
        }
        return CanRecord(jarId: jarId, jarName: jar.name, cannedAt: now, pages: pages)
    }

    /// Can This Jar's write. The jar must still hold exactly what was signed; then the record
    /// is kept, its fingerprint and key pinned, and the record and every saved copy in the
    /// jar marked read-only. From here the jar is locked for good. Returns the canned jar.
    @discardableResult
    public func can(_ db: Database, record: Data, signature: CanSignature, pins: any CanPins) throws -> CannedJar {
        let canned = CannedJar(record: record, signature: signature)
        let signed = try canned.decodedRecord()
        let current = try canRecord(db, jarId: signed.jarId, now: signed.cannedAt, pins: pins)
        guard canned.signatureVersion == 2, canned.isSigned, try current.canonicalData() == record else { throw CanningError.changedWhileSigning }

        try cans.write(canned, for: signed.jarId)
        do {
            try pins.pin(canned.pin, for: signed.jarId)
        } catch {
            cans.remove(signed.jarId)
            throw error
        }
        cans.lock(signed.jarId)
        for item in try canPages(db, jarId: signed.jarId) {
            if let path = item.snapshotPath { snapshots.lock(path) }
        }
        return canned
    }

    /// Checks a canned jar: its record against its signature and its pin, and every page
    /// in the jar against the record. Nil for a jar that was never canned.
    public func checkCan(_ db: Database, jarId: String, pin: CanPin?) throws -> CanCheck? {
        let canned: CannedJar?
        do {
            canned = try cans.read(jarId)
        } catch {
            return CanCheck(canned: nil, record: nil, problems: [.recordUnreadable])
        }
        guard let canned else {
            return pin == nil ? nil : CanCheck(canned: nil, record: nil, problems: [.recordMissing])
        }
        var problems: [CanProblem] = []
        if try Jar.fetchOne(db, key: jarId) == nil { problems.append(.jarMissing) }
        if !canned.isSigned { problems.append(.signatureInvalid) }
        if pin != canned.pin { problems.append(.pinMismatch) }
        guard let record = try? canned.decodedRecord() else {
            return CanCheck(canned: canned, record: nil, problems: problems + [.recordUnreadable])
        }

        let current = try canPages(db, jarId: jarId)
        let byId = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let recorded = Set(record.pages.map(\.id))
        for page in record.pages {
            let name = page.title.isEmpty ? (page.url ?? "Untitled") : page.title
            guard let item = byId[page.id], let path = item.snapshotPath, let copy = try? snapshots.read(path) else {
                problems.append(.pageMissing(name))
                continue
            }
            let currentPage = CanRecord.Page(id: item.id, title: item.title, url: item.url,
                                             sealedAt: item.sealedAt ?? item.createdAt,
                                             fingerprint: Provenance.fingerprint(of: copy))
            // Compare exactly what was signed, including the encoder's whole-second dates.
            // A matching saved copy alone says nothing about the database's evidence metadata.
            if try CanRecord.encoder.encode(currentPage) != CanRecord.encoder.encode(page) {
                problems.append(.pageChanged(name))
            }
        }
        for item in current where !recorded.contains(item.id) {
            problems.append(.pageAdded(item.title.isEmpty ? (item.url ?? "Untitled") : item.title))
        }
        return CanCheck(canned: canned, record: record, problems: problems,
                        pin: pin)
    }
}
