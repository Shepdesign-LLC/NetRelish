// PantryStore.swift — the one database. SQLite on disk via GRDB; the source of truth
// on this Mac. Nothing here talks to a network (CLAUDE.md non-negotiable 5).

import Foundation
import GRDB

public final class PantryStore: Sendable {
    public let dbQueue: DatabaseQueue

    /// The app's Pantry: `~/Library/Containers/…/Application Support/NetRelish/pantry.sqlite`
    /// inside the sandbox. Created and migrated on first access.
    public static let shared: PantryStore = {
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let dir = support.appendingPathComponent("NetRelish", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return try PantryStore(path: dir.appendingPathComponent("pantry.sqlite").path)
        } catch {
            fatalError("NetRelish cannot open its Pantry: \(error)")
        }
    }()

    /// Sealed pages, beside the database.
    public let snapshots: SnapshotStore

    /// Canned jars' signed records, beside the sealed pages (ADR 0043).
    public let cans: CanShelf

    /// A Pantry on disk at `path`.
    public init(path: String) throws {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        snapshots = SnapshotStore(directory: folder.appendingPathComponent("Snapshots", isDirectory: true))
        cans = CanShelf(directory: folder.appendingPathComponent("Cans", isDirectory: true))
        var config = Configuration()
        config.foreignKeysEnabled = true
        dbQueue = try DatabaseQueue(path: path, configuration: config)
        try migrate()
    }

    /// A throwaway in-memory Pantry, for tests.
    public init(inMemory: Void = ()) throws {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("NetRelishTest-\(UUID().uuidString)", isDirectory: true)
        snapshots = SnapshotStore(directory: scratch.appendingPathComponent("Snapshots", isDirectory: true))
        cans = CanShelf(directory: scratch.appendingPathComponent("Cans", isDirectory: true))
        var config = Configuration()
        config.foreignKeysEnabled = true
        dbQueue = try DatabaseQueue(configuration: config)
        try migrate()
    }

    private func migrate() throws {
        var migrator = DatabaseMigrator()
        #if DEBUG
        // Pre-release: V1 is still moving with the diagram. A dev Pantry whose schema
        // no longer matches is thrown away rather than migrated. Removed before 1.0.
        migrator.eraseDatabaseOnSchemaChange = true
        #endif
        PantryMigrations.register(in: &migrator)
        try migrator.migrate(dbQueue)
    }

    // MARK: The root

    /// The `NetRelish` row — the workbench. Mirrors the diagram's `start` behavior:
    /// if the singleton is missing it is created.
    ///
    /// ```javascript
    /// function start() {
    ///   const NetRelish = this.require('NetRelish');
    ///   if (!this.require('pantry')) {
    ///     new NetRelish({ _id: 'pantry' });
    ///   }
    /// }
    /// ```
    public func root(_ db: Database) throws -> NetRelish {
        if let existing = try NetRelish.fetchOne(db, key: NetRelish.singletonId) { return existing }
        var fresh = NetRelish(id: NetRelish.singletonId, tagline: "Savor the web. Get more done.")
        try fresh.insert(db)
        return fresh
    }

    // MARK: Convenience

    public func read<T>(_ block: (Database) throws -> T) throws -> T {
        try dbQueue.read(block)
    }

    public func write<T>(_ block: (Database) throws -> T) throws -> T {
        try dbQueue.write(block)
    }

    /// Full-text search over title, excerpt and body. Returns items, best match first.
    public func search(_ db: Database, _ query: String, limit: Int? = nil) throws -> [Item] {
        guard let pattern = FTS5Pattern(matchingAllPrefixesIn: query) else { return [] }
        let sql = """
            SELECT items.* FROM items
            JOIN items_fts ON items_fts.rowid = items.rowid
            WHERE items_fts MATCH ?
            ORDER BY bm25(items_fts)
            """
        guard let limit else { return try Item.fetchAll(db, sql: sql, arguments: [pattern]) }
        return try Item.fetchAll(db, sql: sql + " LIMIT ?", arguments: [pattern, max(0, limit)])
    }

    // MARK: The Panel

    /// The Pantry's item for a page: its sealed copy if there is one, else the newest capture.
    public func item(_ db: Database, url: String) throws -> Item? {
        try Item.filter(Item.Columns.url == url)
            .order(Item.Columns.sealedAt.desc, Item.Columns.createdAt.desc)   // NULL sealedAt sorts last
            .fetchOne(db)
    }

    /// Puts a label on an item, by name. A label that already exists under that name, in any
    /// case, is reused, so "Client" and "client" are one label. Labelling a sealed item adds a
    /// row beside it; the item and its snapshot are untouched (non-negotiable 3).
    @discardableResult
    public func addLabel(_ db: Database, named name: String, to item: Item) throws -> Label? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // GRDB's lowercased is Swift's, so "Éclair" and "éclair" match; SQLite's lower() only folds ASCII.
        var label = try Label.filter(Label.Columns.name.lowercased == trimmed.lowercased()).fetchOne(db)
            ?? Label(name: trimmed)
        if try !label.exists(db) { try label.insert(db) }
        let ids = try item.labels(db).map(\.id)
        if !ids.contains(label.id) { try item.setLabels(ids + [label.id], db) }
        return label
    }

    /// Takes a label off an item. The label itself stays, for the other items that carry it.
    public func removeLabel(_ db: Database, _ label: Label, from item: Item) throws {
        try item.setLabels(try item.labels(db).map(\.id).filter { $0 != label.id }, db)
    }

    // MARK: Capture and Seal, shared by the app and Shortcuts

    /// A page Item in Brine, the way ⌘D makes one, but saying where it came from (the Panel
    /// shows it): `.shortcut` for Shortcuts and Siri. The title is the URL until a seal fills it.
    /// Announced once the write commits.
    @discardableResult
    public func capture(_ db: Database, url: String, title: String? = nil, source: CaptureSource, now: Date = Date()) throws -> Item {
        let given = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var item = Item(
            createdAt: now,
            domain: URL(string: url)?.host,
            kind: .page,
            source: source,
            state: .brined,
            title: given.isEmpty ? url : given,
            updatedAt: now,
            url: url
        )
        try item.insert(db)
        let saved = item
        db.afterNextTransaction { _ in NetRelish.onCapture.emit(saved) }
        return item
    }

    /// Seal (non-negotiable 3), in one place for ⌘S and Shortcuts: a new page Item in the jar,
    /// its `.webarchive` frozen beside it, `sealedAt` stamped, `onSeal` fired, and the jar's
    /// default Recipe run. Nothing changes the snapshot afterwards. `pins` are the canned
    /// jars' Keychain pins: a canned jar is refused even when its record is gone.
    @discardableResult
    public func sealPage(_ db: Database, url: String?, title: String, body: String?, excerpt: String?,
                         archive: Data, jarId: String, source: CaptureSource, pins: any CanPins,
                         now: Date = Date()) throws -> Item {
        // A canned jar takes nothing new, a new seal of a page it holds included (ADR 0043).
        try requireUncanned(db, jarId: jarId, pins: pins)
        var item = Item(
            body: body?.isEmpty == false ? body : nil,
            createdAt: now,
            domain: url.flatMap { URL(string: $0)?.host },
            excerpt: excerpt?.isEmpty == false ? excerpt : nil,
            kind: .page,
            source: source,
            state: .brined,
            title: title,
            updatedAt: now,
            url: url,
            jarId: jarId
        )
        try item.insert(db)
        // The id names the file, so the archive is written after the insert.
        item.snapshotPath = try snapshots.write(archive, for: item.id)
        try item.update(db)
        let sealed = try root(db).seal(db, item: item)

        // The jar's default Recipe, if it has one.
        if let jar = try Jar.fetchOne(db, key: jarId), let recipeId = jar.defaultRecipeId,
           let recipe = try Recipe.fetchOne(db, key: recipeId),
           let current = try Item.fetchOne(db, key: item.id) {
            _ = try root(db).runRecipe(db, recipe: recipe, items: [current])
        }
        return try Item.fetchOne(db, key: item.id) ?? sealed
    }

    /// Unseal (ADR 0041): a sealed page leaves its jar and sinks into Brine. Its saved copy,
    /// `sealedAt`, fingerprint and timestamp stay exactly as they were: nothing touches the
    /// snapshot (non-negotiable 3). The page just stops being sealed, so it no longer counts
    /// as proof. When it was unsealed, and the jar it left, go into `meta`, so Brine can say
    /// so and Restore takes it back to that jar. Sealing the page again makes a new seal with
    /// its own date and copy (Reseal); this one is never stamped again.
    ///
    /// Reads the item fresh. Returns the unsealed item, or nil, writing nothing, when the
    /// item is gone, isn't sealed, or is in a canned jar, which gives nothing up (ADR 0043),
    /// counting a jar whose record is gone but whose Keychain pin (`pins`) is there.
    @discardableResult
    public func unseal(_ db: Database, itemId: String, pins: any CanPins, now: Date = Date()) throws -> Item? {
        guard var item = try Item.fetchOne(db, key: itemId), item.state == .sealed,
              !(item.jarId.map(isCanned) ?? false) else { return nil }
        do { try requireUncanned(db, jarId: item.jarId ?? "", pins: pins) } catch { return nil }
        var meta = (item.meta.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) ?? [:]
        if let jarId = item.jarId { meta[Tab.MetaKey.originJar] = jarId }
        meta[Item.unsealedAtMetaKey] = ISO8601DateFormatter().string(from: now)
        item.meta = try JSONSerialization.data(withJSONObject: meta, options: [.sortedKeys])
        item.state = .brined
        item.jarId = nil
        item.updatedAt = now
        try item.update(db)
        return item
    }

    // MARK: Jar notes (ADR 0042)

    /// A note you write in a jar (ADR 0042): markdown, kept as the item's body. Its first line
    /// names it and the lines after show on its card, so the Pantry's search finds it like
    /// anything else. On a sealed page it only says so, in its own `meta`: the page itself is
    /// never touched, so a note written later is never part of that seal (non-negotiable 3)
    /// and can't pass for something that was sealed. A page that isn't there attaches nothing.
    @discardableResult
    public func addNote(_ db: Database, text: String, jarId: String, attachedTo pageId: String? = nil,
                        now: Date = Date()) throws -> Item {
        var meta: Data?
        if let pageId, try Item.fetchOne(db, key: pageId) != nil {
            meta = try JSONSerialization.data(withJSONObject: [Item.attachedToMetaKey: pageId], options: [.sortedKeys])
        }
        var item = Item(
            body: text,
            createdAt: now,
            excerpt: Item.noteExcerpt(text),
            kind: .note,
            meta: meta,
            source: .browse,
            state: .jarred,
            title: Item.noteTitle(text),
            updatedAt: now,
            jarId: jarId
        )
        try item.insert(db)
        return item
    }

    /// Rewrites a note: its text, and the name and card lines that come from it. Reads the
    /// note fresh. Returns nil, writing nothing, for anything that isn't a note, and for a
    /// note a Recipe has sealed, which stays as it was sealed.
    @discardableResult
    public func updateNote(_ db: Database, itemId: String, text: String, now: Date = Date()) throws -> Item? {
        guard var item = try Item.fetchOne(db, key: itemId), item.kind == .note, item.state != .sealed else { return nil }
        item.body = text
        item.title = Item.noteTitle(text)
        item.excerpt = Item.noteExcerpt(text)
        item.updatedAt = now
        try item.update(db)
        return item
    }

    /// Deletes a note for good; its labels go with it. Only a note, and never a sealed one:
    /// pages sink into Brine instead, and a seal is never undone. True when it's gone.
    @discardableResult
    public func deleteNote(_ db: Database, itemId: String) throws -> Bool {
        guard let item = try Item.fetchOne(db, key: itemId), item.kind == .note, item.state != .sealed else { return false }
        return try item.delete(db)
    }

    /// The notes on one page, oldest first, from any jar.
    public func notes(_ db: Database, attachedTo pageId: String) throws -> [Item] {
        try Item.filter(Item.Columns.kind == ItemKind.note)
            .order(Item.Columns.createdAt, Item.Columns.id)
            .fetchAll(db)
            .filter { $0.attachedTo == pageId }
    }

    /// The jar a Shortcut seals into when it doesn't name one: the jar the page was last
    /// captured or sealed into, else the active jar, else the first on the Shelf.
    public func jarForSealing(_ db: Database, url: String) throws -> Jar? {
        if let id = try Item.filter(Item.Columns.url == url && Item.Columns.jarId != nil)
            .order(Item.Columns.updatedAt.desc).fetchOne(db)?.jarId,
           let jar = try Jar.fetchOne(db, key: id) {
            return jar
        }
        let root = try root(db)
        if let active = try root.activeJar(db) { return active }
        return try root.jars(db).first
    }

    // MARK: The Share extension

    /// The longest address taken from the Share inbox, in bytes: the extension's own limit.
    static let sharedAddressLimit = ShareInbox.addressLimit
    /// The longest title taken from the Share inbox: what the extension itself cuts to.
    static let sharedTitleLimit = 300

    /// Pages shared from another app's Share menu, into Brine: page Items with "The Share menu"
    /// as their source, each announced like a ⌘D capture once the write commits. Only web pages come in. A page
    /// already waiting in Brine isn't added a second time, so sharing twice is harmless.
    @discardableResult
    public func receive(_ db: Database, _ pages: [SharedPage], now: Date = Date()) throws -> [Item] {
        var received: [Item] = []
        for page in pages {
            // What's in the inbox isn't trusted to be what the extension wrote: an address
            // longer than any real one is skipped, the title is cut to what the extension
            // itself allows, and the date is kept between a year ago and now.
            guard page.url.utf8.count <= PantryStore.sharedAddressLimit,
                  let url = URL(string: page.url), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { continue }
            let inBrine = try Item.filter(Item.Columns.url == page.url && Item.Columns.jarId == nil
                                          && Item.Columns.state == ItemState.brined).fetchCount(db) > 0
            if inBrine { continue }
            let title = String(page.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(PantryStore.sharedTitleLimit))
            // Never in the future, whatever the other clock said. And never further back than
            // a year: a real share doesn't wait that long, and a date from another era is one
            // the Pantry couldn't read back.
            let at = min(max(page.sharedAt, now.addingTimeInterval(-365 * 86_400)), now)
            var item = Item(
                createdAt: at,
                domain: url.host,
                kind: .page,
                source: .shareExtension,
                state: .brined,
                title: title.isEmpty ? page.url : title,
                updatedAt: at,
                url: page.url
            )
            try item.insert(db)
            received.append(item)
        }
        // Announced only once they're saved: a write that rolls back, and leaves the pages in
        // the inbox for the next try, has announced nothing.
        if !received.isEmpty {
            let saved = received
            db.afterNextTransaction { _ in saved.forEach(NetRelish.onCapture.emit) }
        }
        return received
    }

    // MARK: Smart jars — queries, never places (non-negotiable 2). Nothing moves into one.

    /// Today: everything that came into the Pantry since midnight, in any jar, newest first.
    public func today(_ db: Database, now: Date = Date(), calendar: Calendar = .current) throws -> [Item] {
        try Item.filter(Item.Columns.createdAt >= calendar.startOfDay(for: now))
            .order(Item.Columns.createdAt.desc).fetchAll(db)
    }

    /// Sealed: every sealed item, most recently sealed first.
    public func sealed(_ db: Database) throws -> [Item] {
        try Item.filter(Item.Columns.state == ItemState.sealed)
            .order(Item.Columns.sealedAt.desc, Item.Columns.createdAt.desc).fetchAll(db)
    }

    /// What a jar keeps: every item in it, most recently changed first. A query, like the
    /// smart jars: the jar board reads it, and nothing moves.
    public func kept(_ db: Database, inJar jarId: String) throws -> [Item] {
        try Item.filter(Item.Columns.jarId == jarId)
            .order(Item.Columns.updatedAt.desc).fetchAll(db)
    }

    /// How many items each jar keeps, by jar id. A jar that keeps nothing is absent.
    public func keptCounts(_ db: Database) throws -> [String: Int] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT jarId, COUNT(*) FROM \(Item.databaseTableName) WHERE jarId IS NOT NULL GROUP BY jarId
            """)
        var counts: [String: Int] = [:]
        for row in rows {
            let jarId: String = row[0]
            let count: Int = row[1]
            counts[jarId] = count
        }
        return counts
    }

    /// Sinking soon: open tabs, in any jar, in the last tenth of their shelf life.
    public func sinkingSoon(_ db: Database, now: Date = Date()) throws -> [Tab] {
        ShelfLife.sinkingSoon(try Tab.fetchAll(db), jars: try Jar.fetchAll(db), now: now)
    }
}

extension Item {
    /// The key inside `Item.meta` that says when a sealed page was unsealed (ADR 0041).
    public static let unsealedAtMetaKey = "unsealedAt"

    /// When this page was unsealed, if it ever was. An unsealed page no longer counts as
    /// proof: its saved copy is kept, but nothing vouches for it any more.
    public var unsealedAt: Date? {
        guard let meta, let obj = try? JSONSerialization.jsonObject(with: meta) as? [String: Any],
              let stamp = obj[Item.unsealedAtMetaKey] as? String else { return nil }
        return ISO8601DateFormatter().date(from: stamp)
    }
}

extension Item {
    /// The key inside a note's `meta` that names the page it's on (ADR 0042).
    public static let attachedToMetaKey = "attachedTo"

    /// The id of the page this note is on, if it's on one.
    public var attachedTo: String? {
        guard kind == .note, let meta,
              let obj = try? JSONSerialization.jsonObject(with: meta) as? [String: Any] else { return nil }
        return obj[Item.attachedToMetaKey] as? String
    }

    /// What a note is called: its first line with the markdown marks taken off, so
    /// "# Pricing **call**" is "Pricing call". "Untitled note" when there are no words yet.
    public static func noteTitle(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        guard let first = lines.lazy.map(plainNoteLine).first(where: { !$0.isEmpty }) else { return "Untitled note" }
        return first.count > 120 ? String(first.prefix(119)) + "…" : first
    }

    /// The words after a note's first line, as one line for its card, or nil when there
    /// are none.
    public static func noteExcerpt(_ text: String) -> String? {
        let lines = text.components(separatedBy: .newlines).map(plainNoteLine).filter { !$0.isEmpty }
        guard lines.count > 1 else { return nil }
        let rest = lines.dropFirst().joined(separator: " ")
        return rest.count > 280 ? String(rest.prefix(279)) + "…" : rest
    }

    /// One line of a note without its markdown: no heading or quote marks, no list or
    /// to-do markers, no bold or code marks. A fence or a rule is no words at all.
    static func plainNoteLine(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("```") || text.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) { return "" }
        for prefix in ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] ", "* [X] "] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        while text.hasPrefix("#") || text.hasPrefix(">") { text.removeFirst() }
        text = text.trimmingCharacters(in: .whitespaces)
        for prefix in ["- ", "* ", "+ "] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        for mark in ["**", "__", "`"] { text = text.replacingOccurrences(of: mark, with: "") }
        return text.trimmingCharacters(in: .whitespaces)
    }
}
