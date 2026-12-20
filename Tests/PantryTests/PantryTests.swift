import CryptoKit
import Foundation
import GRDB
import Testing
@testable import Pantry

/// Every test gets its own in-memory Pantry, migrated and seeded.
private func freshStore() throws -> PantryStore { try PantryStore(inMemory: ()) }

@Suite("Pantry") struct PantryTests {

    @Test("V1 migrates, seeds the components, and start creates the root")
    func migrationAndSeed() throws {
        let store = try freshStore()
        let (tables, jars, readLater, recipe, root) = try store.read { db in
            (try PantrySchema.tables.filter { try db.tableExists($0) } + ["items_labels", "items_fts"].filter { try db.tableExists($0) },
             try Jar.fetchCount(db),
             try Jar.fetchOne(db, key: "read-later"),
             try Recipe.fetchOne(db, key: "seal-summarize"),
             try store.root(db))
        }
        #expect(tables.count == PantrySchema.tables.count + 2)
        #expect(jars == 2)
        #expect(readLater?.name == "Read Later")
        #expect(recipe?.trigger == .onSeal)
        #expect(root.id == "pantry" && root.activeJarId == "read-later")
    }

    @Test("Capture puts a page Item in Brine")
    func capture() throws {
        let store = try freshStore()
        let item = try store.write { db in
            try store.root(db).capture(db, url: "https://developer.apple.com/documentation/swiftui")
        }
        #expect(item.kind == .page && item.state == .brined && item.source == .browse)
        #expect(item.domain == "developer.apple.com")
        #expect(item.jarId == nil)
        let brine = try store.read { db in try store.root(db).brine(db) }
        #expect(brine.map(\.id) == [item.id], "Brine is the query jar == nil && state == brined")
    }

    @Test("Seal stamps sealedAt, is one-way, and FTS finds a body phrase")
    func sealAndSearch() throws {
        let store = try freshStore()
        let item = Item(body: "The invoice terms say net thirty days from receipt.", title: "Kickoff notes", url: "https://example.com/notes")
        let sealed = try store.write { db -> Item in
            var it = item
            try it.insert(db)
            try it.seal(db)
            return it
        }
        #expect(sealed.state == .sealed)
        #expect(sealed.sealedAt != nil)
        let again = try store.write { db -> Item in var it = sealed; try it.seal(db); return it }   // one-way: no-op
        #expect(again.sealedAt == sealed.sealedAt)

        let (hits, misses) = try store.read { db in (try store.search(db, "invoice terms"), try store.search(db, "nonexistent phrase")) }
        #expect(hits.map(\.id) == [item.id])
        #expect(misses.isEmpty)
    }

    @Test("FTS follows updates and deletes — all three triggers")
    func ftsTriggers() throws {
        let store = try freshStore()
        var item = Item(body: "alpha bravo", title: "t")
        try store.write { db in try item.insert(db) }
        #expect(try store.read { db in try store.search(db, "bravo").count } == 1)
        item.body = "charlie delta"
        try store.write { db in try item.update(db) }
        let (bravo, delta) = try store.read { db in (try store.search(db, "bravo").count, try store.search(db, "delta").count) }
        #expect(bravo == 0, "update trigger")
        #expect(delta == 1)
        try store.write { db in _ = try item.delete(db) }
        #expect(try store.read { db in try store.search(db, "delta").count } == 0, "delete trigger")
    }

    @Test("Deleting a jar sends its items back to Brine, never deletes them")
    func jarDeleteKeepsItems() throws {
        let store = try freshStore()
        var item = Item(state: .jarred, title: "kept", jarId: "reference")
        try store.write { db in
            try item.insert(db)
            _ = try Jar.deleteOne(db, key: "reference")
        }
        let kept = try store.read { db in try Item.fetchOne(db, key: item.id) }
        #expect(kept != nil)
        #expect(kept?.jarId == nil)
    }

    @Test("A Recipe runs its steps in order inside a Batch")
    func recipeRun() throws {
        let store = try freshStore()
        var recipe = Recipe(name: "Sort", trigger: .manual)
        var move = Step(action: .moveToJar, order: 1, params: Data(#"{"jar":"reference"}"#.utf8), recipeId: recipe.id)
        var seal = Step(action: .seal, order: 2, recipeId: recipe.id)
        var item = Item(title: "to sort")
        let batch = try store.write { db -> Batch in
            try recipe.insert(db); try move.insert(db); try seal.insert(db); try item.insert(db)
            return try store.root(db).runRecipe(db, recipe: recipe, items: [item])
        }
        #expect(batch.status == "done")
        #expect(batch.finishedAt != nil)
        let (after, ranRecipe) = try store.read { db in (try Item.fetchOne(db, key: item.id), try Recipe.fetchOne(db, key: recipe.id)) }
        #expect(after?.jarId == "reference")
        #expect(after?.state == .sealed, "moveToJar then seal: the last step wins")
        #expect(after?.batchId == batch.id)
        #expect(ranRecipe?.lastRunAt != nil)
    }

    @Test("Events reach an AsyncStream listener")
    func events() async throws {
        let store = try freshStore()
        let stream = Item.onSealed.stream
        var item = Item(title: "event")
        try store.write { db in try item.insert(db) }
        let listener = Task { () -> Item? in
            for await sealedItem in stream { return sealedItem }
            return nil
        }
        try await Task.sleep(for: .milliseconds(50))   // let the listener attach
        let toSeal = item
        try store.write { db in var it = toSeal; try it.seal(db) }
        let received = await listener.value
        #expect(received?.id == item.id)
    }

    @Test("Labels are a many-to-many through items_labels")
    func labels() throws {
        let store = try freshStore()
        var item = Item(title: "labelled")
        var a = Label(name: "client"), b = Label(name: "spec")
        try store.write { db in
            try item.insert(db); try a.insert(db); try b.insert(db)
            try item.setLabels([a.id, b.id], db)
        }
        let (names, aItems) = try store.read { db in (try item.labels(db).map(\.name), try a.items(db).map(\.id)) }
        #expect(Set(names) == ["client", "spec"])
        #expect(aItems == [item.id])
    }
}

/// The smart jars are queries over the one Item table and the open tabs (non-negotiable 2):
/// nothing is moved into one, so each test only writes ordinary rows and reads the query.
@Suite("Smart jars") struct SmartJarQueryTests {

    @Test("Today is everything created since midnight, in any jar, newest first")
    func today() throws {
        let store = try freshStore()
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 15))!
        let midnight = calendar.startOfDay(for: now)
        try store.write { db in
            var jar = Jar(name: "Meridian", shelfLifeDays: 3)
            try jar.insert(db)
            var yesterday = Item(createdAt: midnight.addingTimeInterval(-60), title: "Yesterday")
            var morning = Item(createdAt: midnight.addingTimeInterval(3600), title: "Morning")
            var afternoon = Item(createdAt: now, title: "Afternoon", jarId: jar.id)
            try yesterday.insert(db); try morning.insert(db); try afternoon.insert(db)
        }
        let titles = try store.read { db in try store.today(db, now: now, calendar: calendar).map(\.title) }
        #expect(titles == ["Afternoon", "Morning"])
    }

    @Test("Sealed is every sealed item, most recently sealed first; captured items stay out")
    func sealed() throws {
        let store = try freshStore()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        try store.write { db in
            var first = Item(sealedAt: t0, state: .sealed, title: "First")
            var second = Item(sealedAt: t0.addingTimeInterval(60), state: .sealed, title: "Second")
            var captured = Item(title: "Captured")
            try first.insert(db); try second.insert(db); try captured.insert(db)
        }
        let titles = try store.read { db in try store.sealed(db).map(\.title) }
        #expect(titles == ["Second", "First"])
    }

    @Test("What a jar keeps is its own items, most recently changed first, and each jar's count")
    func kept() throws {
        let store = try freshStore()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let (oak, pine) = try store.write { db -> (Jar, Jar) in
            var oak = Jar(name: "Oak", sortOrder: 90)
            var pine = Jar(name: "Pine", sortOrder: 91)
            try oak.insert(db); try pine.insert(db)
            var older = Item(state: .jarred, title: "Older", updatedAt: t0, jarId: oak.id)
            var newer = Item(sealedAt: t0, state: .sealed, title: "Newer", updatedAt: t0.addingTimeInterval(60), jarId: oak.id)
            var other = Item(state: .jarred, title: "Other", updatedAt: t0, jarId: pine.id)
            var sunk = Item(title: "Sunk")
            try older.insert(db); try newer.insert(db); try other.insert(db); try sunk.insert(db)
            return (oak, pine)
        }
        let (titles, counts) = try store.read { db in
            (try store.kept(db, inJar: oak.id).map(\.title), try store.keptCounts(db))
        }
        #expect(titles == ["Newer", "Older"])
        #expect(counts[oak.id] == 2 && counts[pine.id] == 1)
        #expect(counts.values.reduce(0, +) == 3)   // Brine belongs to no jar
    }

    @Test("Sinking soon is the fading tabs, soonest first; pinned, fresh and forever tabs stay out")
    func sinkingSoon() throws {
        let store = try freshStore()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 86_400
        let ids = try store.write { db -> [String: String] in
            var oneDay = Jar(name: "One day", shelfLifeDays: 1)
            var forever = Jar(name: "Forever", shelfLifeDays: nil)
            try oneDay.insert(db); try forever.insert(db)
            func tab(_ title: String, age: TimeInterval, pinned: Bool = false, jar: Jar) throws -> String {
                var t = Tab(isPinned: pinned, sortOrder: 0, title: title, touchedAt: now.addingTimeInterval(-age), jarId: jar.id)
                try t.insert(db)
                return t.id
            }
            return [
                "late": try tab("Late", age: day * 0.98, jar: oneDay),
                "fading": try tab("Fading", age: day * 0.92, jar: oneDay),
                "fresh": try tab("Fresh", age: day * 0.5, jar: oneDay),
                "pinned": try tab("Pinned", age: day * 0.95, pinned: true, jar: oneDay),
                "forever": try tab("Forever", age: day * 50, jar: forever),
            ]
        }
        let sinking = try store.read { db in try store.sinkingSoon(db, now: now).map(\.id) }
        #expect(sinking == [ids["late"]!, ids["fading"]!])
    }
}

/// What the Panel reads and writes: a page's item, and labels by name.
@Suite("Panel queries") struct PanelQueryTests {

    @Test("A label is one label whatever its case; removing it from one item keeps it for the rest")
    func labelsByName() throws {
        let store = try freshStore()
        let before = try store.read { db in try Label.fetchCount(db) }
        let (a, b) = try store.write { db -> (Item, Item) in
            var a = Item(title: "Invoice terms")
            var b = Item(title: "Kickoff notes")
            try a.insert(db)
            try b.insert(db)
            return (a, b)
        }
        try store.write { db -> Void in
            _ = try store.addLabel(db, named: "Client", to: a)
            _ = try store.addLabel(db, named: "client", to: a)        // same label, not a second one
            _ = try store.addLabel(db, named: "  CLIENT ", to: b)
            #expect(try store.addLabel(db, named: "   ", to: b) == nil) // blank is nothing
        }
        let (onA, onB, total) = try store.read { db in (try a.labels(db), try b.labels(db), try Label.fetchCount(db)) }
        #expect(onA.map(\.name) == ["Client"])
        #expect(onB.map(\.id) == onA.map(\.id))
        #expect(total == before + 1)

        try store.write { db in try store.removeLabel(db, onA[0], from: a) }
        let (afterA, afterB, stillThere) = try store.read { db in (try a.labels(db), try b.labels(db), try Label.fetchCount(db)) }
        #expect(afterA.isEmpty)
        #expect(afterB.count == 1)
        #expect(stillThere == before + 1)
    }

    @Test("Any case means any letter, not only ASCII: Éclair and éclair are one label")
    func labelsFoldEveryLetter() throws {
        let store = try freshStore()
        let item = try store.write { db -> Item in var item = Item(title: "Pastry brief"); try item.insert(db); return item }
        try store.write { db -> Void in
            _ = try store.addLabel(db, named: "Éclair", to: item)
            _ = try store.addLabel(db, named: "éclair", to: item)
        }
        #expect(try store.read { db in try item.labels(db).map(\.name) } == ["Éclair"])
    }

    @Test("A page's item is its sealed copy when there is one, else its newest capture")
    func itemForPage() throws {
        let store = try freshStore()
        let url = "https://example.com/terms"
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        try store.write { db -> Void in
            var old = Item(createdAt: t0, title: "Old capture", url: url)
            var sealed = Item(createdAt: t0.addingTimeInterval(60), sealedAt: t0.addingTimeInterval(60), state: .sealed, title: "Sealed", url: url)
            var newest = Item(createdAt: t0.addingTimeInterval(120), title: "Newest capture", url: url)
            try old.insert(db); try sealed.insert(db); try newest.insert(db)
        }
        #expect(try store.read { db in try store.item(db, url: url)?.title } == "Sealed")
        #expect(try store.read { db in try store.item(db, url: "https://example.com/nowhere") } == nil)
    }
}

/// Unseal (ADR 0041): a sealed page leaves its jar for Brine and stops counting as proof.
/// Its saved copy and seal date stay exactly as Seal left them (non-negotiable 3).
@Suite("Unseal") struct UnsealTests {

    private let url = "https://example.com/invoice"

    private func sealed(_ store: PantryStore) throws -> Item {
        try store.write { db in
            try store.sealPage(db, url: url, title: "Invoice terms", body: "Net thirty.", excerpt: nil,
                               archive: Data("WEBARCHIVE".utf8), jarId: "read-later", source: .browse, pins: MemoryCanPins())
        }
    }

    @Test("An unsealed page leaves its jar for Brine, remembering the jar and when")
    func leavesTheJarForBrine() throws {
        let store = try freshStore()
        let item = try sealed(store)
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let unsealed = try #require(try store.write { db in try store.unseal(db, itemId: item.id, pins: MemoryCanPins(), now: when) })

        #expect(unsealed.state == .brined)
        #expect(unsealed.jarId == nil)
        #expect(unsealed.sunkOriginJarId == "read-later")   // Restore takes it back there
        #expect(unsealed.unsealedAt == when)
        let (kept, brine, sealedNow) = try store.read { db in
            (try store.kept(db, inJar: "read-later"), try store.root(db).brine(db), try store.sealed(db))
        }
        #expect(kept.isEmpty)
        #expect(brine.map(\.id) == [item.id], "Brine is the query jar == nil && state == brined")
        #expect(sealedNow.isEmpty)
    }

    @Test("Unseal keeps the saved copy, the seal date, the text and whatever else meta holds")
    func keepsTheCopy() throws {
        let store = try freshStore()
        let item = try sealed(store)
        try store.write { db in
            guard var noted = try Item.fetchOne(db, key: item.id) else { return }
            noted.meta = try JSONSerialization.data(withJSONObject: ["summary": ["status": "done", "text": "Net thirty."]])
            try noted.update(db)
        }
        let unsealed = try #require(try store.write { db in try store.unseal(db, itemId: item.id, pins: MemoryCanPins()) })

        #expect(unsealed.snapshotPath == item.snapshotPath)
        #expect(unsealed.sealedAt == item.sealedAt)
        #expect(unsealed.body == item.body)
        #expect(try store.snapshots.read(try #require(unsealed.snapshotPath)) == Data("WEBARCHIVE".utf8))
        let meta = try #require(unsealed.meta.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect((meta["summary"] as? [String: Any])?["text"] as? String == "Net thirty.")
    }

    @Test("Only a sealed page unseals, once; anything else is left alone")
    func onlySealedPagesUnseal() throws {
        let store = try freshStore()
        let captured = try store.write { db in try store.root(db).capture(db, url: "https://example.com/other") }
        #expect(try store.write { db in try store.unseal(db, itemId: captured.id, pins: MemoryCanPins()) } == nil)
        #expect(try store.write { db in try store.unseal(db, itemId: "no-such-item", pins: MemoryCanPins()) } == nil)

        let item = try sealed(store)
        #expect(try store.write { db in try store.unseal(db, itemId: item.id, pins: MemoryCanPins()) } != nil)
        #expect(try store.write { db in try store.unseal(db, itemId: item.id, pins: MemoryCanPins()) } == nil)
    }

    @Test("Sealing the page again makes a new seal; the unsealed one is never fingerprinted or stamped again")
    func resealIsANewSeal() throws {
        let store = try freshStore()
        let first = try sealed(store)
        _ = try store.write { db in try store.unseal(db, itemId: first.id, pins: MemoryCanPins()) }
        let second = try sealed(store)

        #expect(second.id != first.id)
        #expect(try store.read { db in try store.seals(db, url: url) }.map(\.id) == [second.id])
        #expect(try store.read { db in try store.awaitingProvenance(db, stamping: true) }.map(\.id) == [second.id])
        let old = try #require(try store.read { db in try Item.fetchOne(db, key: first.id) })
        #expect(old.state == .brined)
        #expect(old.unsealedAt != nil)
    }
}

@Suite("Jar notes") struct JarNoteTests {

    private func sealed(_ store: PantryStore) throws -> Item {
        try store.write { db in
            try store.sealPage(db, url: "https://example.com/invoice", title: "Invoice terms", body: "Net thirty.",
                               excerpt: nil, archive: Data("WEBARCHIVE".utf8), jarId: "read-later", source: .browse, pins: MemoryCanPins())
        }
    }

    @Test("A note is kept in its jar, named by its first line, and never sinks into Brine")
    func keptInTheJar() throws {
        let store = try freshStore()
        let note = try store.write { db in
            try store.addNote(db, text: "# Pricing **call**\n\nAsk about the *annual* plan.\n- [ ] Send the deck", jarId: "reference")
        }

        #expect(note.kind == .note)
        #expect(note.state == .jarred)
        #expect(note.jarId == "reference")
        #expect(note.title == "Pricing call")
        #expect(note.excerpt == "Ask about the *annual* plan. Send the deck")
        #expect(note.body?.hasPrefix("# Pricing") == true, "the markdown is kept as typed")
        #expect(note.attachedTo == nil)
        let (kept, brine, hits) = try store.read { db in
            (try store.kept(db, inJar: "reference"), try store.root(db).brine(db), try store.search(db, "annual plan"))
        }
        #expect(kept.map(\.id) == [note.id])
        #expect(brine.isEmpty)
        #expect(hits.map(\.id) == [note.id], "the Pantry's search finds a note by what it says")
    }

    @Test("A note on a sealed page leaves the page and its seal exactly as they were")
    func outsideTheSeal() throws {
        let store = try freshStore()
        let page = try sealed(store)
        let note = try store.write { db in
            try store.addNote(db, text: "Checked with legal", jarId: "read-later", attachedTo: page.id)
        }
        let after = try #require(try store.read { db in try Item.fetchOne(db, key: page.id) })

        #expect(note.attachedTo == page.id)
        #expect(after == page, "nothing about the sealed page changes")
        #expect(try store.read { db in try store.notes(db, attachedTo: page.id) }.map(\.id) == [note.id])
        #expect(try store.read { db in try store.sealed(db) }.map(\.id) == [page.id], "a note is never sealed by being on a page")
    }

    @Test("A page that isn't there attaches nothing")
    func missingPage() throws {
        let store = try freshStore()
        let note = try store.write { db in try store.addNote(db, text: "Loose", jarId: "reference", attachedTo: "no-such-item") }
        #expect(note.attachedTo == nil)
        #expect(note.meta == nil)
    }

    @Test("Notes on a page come back oldest first, and only that page's")
    func notesOnAPage() throws {
        let store = try freshStore()
        let page = try sealed(store)
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        let (a, b) = try store.write { db in
            (try store.addNote(db, text: "First", jarId: "read-later", attachedTo: page.id, now: first),
             try store.addNote(db, text: "Second", jarId: "read-later", attachedTo: page.id, now: first.addingTimeInterval(60)))
        }
        _ = try store.write { db in try store.addNote(db, text: "Elsewhere", jarId: "read-later") }
        #expect(try store.read { db in try store.notes(db, attachedTo: page.id) }.map(\.id) == [a.id, b.id])
    }

    @Test("Changing a note rewrites its text, name and card line, and keeps where it is")
    func update() throws {
        let store = try freshStore()
        let page = try sealed(store)
        let note = try store.write { db in try store.addNote(db, text: "Draft", jarId: "read-later", attachedTo: page.id) }
        let later = Date(timeIntervalSince1970: 1_900_000_000)
        let changed = try #require(try store.write { db in
            try store.updateNote(db, itemId: note.id, text: "## Final\nSigned on Friday", now: later)
        })

        #expect(changed.title == "Final")
        #expect(changed.excerpt == "Signed on Friday")
        #expect(changed.body == "## Final\nSigned on Friday")
        #expect(changed.updatedAt == later)
        // The database keeps dates to the millisecond, so the note read back is that close.
        #expect(abs(changed.createdAt.timeIntervalSince(note.createdAt)) < 0.001)
        #expect(changed.attachedTo == page.id)
        #expect(changed.jarId == "read-later")
    }

    @Test("Only a note changes or deletes as a note; a page and a sealed note are left alone")
    func onlyNotes() throws {
        let store = try freshStore()
        let page = try sealed(store)
        #expect(try store.write { db in try store.updateNote(db, itemId: page.id, text: "x") } == nil)
        #expect(try store.write { db in try store.deleteNote(db, itemId: page.id) } == false)
        #expect(try store.read { db in try Item.fetchOne(db, key: page.id) } == page)

        // A Recipe's Seal step can seal any item, a note too: then it stays as it was sealed.
        let note = try store.write { db in try store.addNote(db, text: "Frozen", jarId: "reference") }
        try store.write { db in
            guard var frozen = try Item.fetchOne(db, key: note.id) else { return }
            frozen.state = .sealed
            try frozen.update(db)
        }
        #expect(try store.write { db in try store.updateNote(db, itemId: note.id, text: "Thawed") } == nil)
        #expect(try store.write { db in try store.deleteNote(db, itemId: note.id) } == false)
    }

    @Test("Deleting a note removes it for good, labels and search included")
    func delete() throws {
        let store = try freshStore()
        let note = try store.write { db in try store.addNote(db, text: "Throwaway idea", jarId: "reference") }
        _ = try store.write { db in try store.addLabel(db, named: "Ideas", to: note) }
        #expect(try store.write { db in try store.deleteNote(db, itemId: note.id) })

        let (gone, kept, hits, links) = try store.read { db in
            (try Item.fetchOne(db, key: note.id), try store.kept(db, inJar: "reference"),
             try store.search(db, "throwaway"), try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM items_labels") ?? -1)
        }
        #expect(gone == nil)
        #expect(kept.isEmpty)
        #expect(hits.isEmpty)
        #expect(links == 0)
        #expect(try store.write { db in try store.deleteNote(db, itemId: note.id) } == false)
    }

    @Test("A note's name and card line come from its words, without the markdown")
    func names() {
        #expect(Item.noteTitle("") == "Untitled note")
        #expect(Item.noteTitle("\n\n   \n") == "Untitled note")
        #expect(Item.noteTitle("```\ncode\n```") == "code")
        #expect(Item.noteTitle("---\n> Quote me") == "Quote me")
        #expect(Item.noteTitle("- [x] Ship it") == "Ship it")
        #expect(Item.noteTitle("1. First step") == "1. First step")
        #expect(Item.noteTitle(String(repeating: "a", count: 200)).count == 120)
        #expect(Item.noteExcerpt("Only one line") == nil)
        #expect(Item.noteExcerpt("Title\n\n* one\n+ two\n`three`") == "one two three")
    }
}

@Suite("Canning") struct CanningTests {

    private func seal(_ store: PantryStore, _ path: String, into jarId: String = "read-later",
                      pins: any CanPins = MemoryCanPins()) throws -> Item {
        try store.write { db in
            try store.sealPage(db, url: "https://example.com/\(path)", title: path.capitalized, body: "About \(path).",
                               excerpt: nil, archive: Data("ARCHIVE \(path)".utf8), jarId: jarId, source: .browse, pins: pins)
        }
    }

    /// Cans read-later with a throwaway key; returns the canned jar and the pins it used.
    private func canReadLater(_ store: PantryStore) async throws -> (CannedJar, MemoryCanPins) {
        let pins = MemoryCanPins()
        let record = try store.read { db in try store.canRecord(db, jarId: "read-later", pins: pins).canonicalData() }
        let signature = try await EphemeralCanSigner().sign(record)
        let jar = try store.write { db in try store.can(db, record: record, signature: signature, pins: pins) }
        return (jar, pins)
    }

    private func check(_ store: PantryStore, _ pins: MemoryCanPins, jarId: String = "read-later") throws -> CanCheck? {
        try store.read { db in try store.checkCan(db, jarId: jarId, pin: pins.pin(for: jarId)) }
    }

    /// Lets a test write over a file canning marked read-only, the way someone tampering would.
    private func unlock(_ url: URL) throws {
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)
    }

    @Test("The record lists every sealed page in order, with its copy's fingerprint, and is signed and pinned")
    func cansAJar() async throws {
        let store = try freshStore()
        let first = try seal(store, "invoice")
        let second = try seal(store, "receipt")
        let (canned, pins) = try await canReadLater(store)
        let record = try canned.decodedRecord()

        #expect(record.jarId == "read-later")
        #expect(record.jarName == "Read Later")
        #expect(record.pages.map(\.id) == [first.id, second.id])
        #expect(record.pages.first?.fingerprint == Provenance.fingerprint(of: Data("ARCHIVE invoice".utf8)))
        #expect(canned.isSigned)
        #expect(canned.signatureVersion == 2)
        #expect(canned.pin.signer == .test)
        #expect(canned.pin.signatureVersion == 2)
        #expect(pins.pin(for: "read-later") == canned.pin)
        #expect(store.isCanned("read-later"))
        #expect(!store.isCanned("reference"))
        #expect(try store.cans.read("read-later") == canned)

        let checked = try #require(try check(store, pins))
        #expect(checked.isIntact)
        #expect(checked.verifiedSigner == .test)
        #expect(checked.record == record)
        #expect(try check(store, pins, jarId: "reference") == nil, "a jar never canned isn't checked")
        #expect(try store.read { db in try store.cannedJarIds(db, pins: pins) } == ["read-later"])
        let inventory = try store.read { db in try store.checkCans(db, pins: pins) }
        #expect(inventory.keys.sorted() == ["read-later"])
        #expect(inventory["read-later"]?.isIntact == true)
    }

    @Test("Rekeying a canned jar cannot remove it from verification or unlock its replacement",
          arguments: [false, true])
    func rekeyedJar(_ removeRecord: Bool) async throws {
        let store = try freshStore()
        let page = try seal(store, "invoice")
        let (_, pins) = try await canReadLater(store)
        try store.write { db in
            var replacement = try #require(try Jar.fetchOne(db, key: "read-later"))
            replacement.id = "replacement"
            try replacement.insert(db)
            try db.execute(sql: "UPDATE items SET jarId = 'replacement' WHERE jarId = 'read-later'")
            try db.execute(sql: "DELETE FROM jars WHERE id = 'read-later'")
        }
        if removeRecord {
            let url = try #require(store.cans.location(of: "read-later"))
            try unlock(url)
            try FileManager.default.removeItem(at: url)
        }

        let checks = try store.read { db in try store.checkCans(db, pins: pins) }
        let original = try #require(checks["read-later"])
        #expect(original.problems.contains(.jarMissing))
        #expect(original.problems.contains(removeRecord ? .recordMissing : .pageMissing("Invoice")))
        #expect(checks["replacement"]?.problems.contains(.jarMissing) == true)
        #expect(try store.read { db in try store.cannedJarIds(db, pins: pins) }.contains("replacement"))
        #expect(try pins.jarIds() == ["read-later"])
        // The replacement was never canned: it's turned away because the canned jar is
        // missing, whether or not the record was deleted too (the pin alone is enough).
        #expect(throws: PantryStore.CanningError.pantryLocked) {
            try seal(store, "another", into: "replacement", pins: pins)
        }
        #expect(throws: PantryStore.CanningError.pantryLocked) {
            try seal(store, "another", into: "reference", pins: pins)
        }
        #expect(try store.write { db in try store.unseal(db, itemId: page.id, pins: pins) } == nil)
        #expect(throws: PantryStore.CanningError.pantryLocked) {
            try store.read { db in try store.canRecord(db, jarId: "replacement", pins: pins) }
        }
        if !removeRecord {
            // Restore the original identity and relationships: the unrelated jars unlock,
            // while the canned jar stays locked and checks intact again.
            try store.write { db in
                var restored = try #require(try Jar.fetchOne(db, key: "replacement"))
                restored.id = "read-later"
                try restored.insert(db)
                try db.execute(sql: "UPDATE items SET jarId = 'read-later' WHERE jarId = 'replacement'")
                try db.execute(sql: "DELETE FROM jars WHERE id = 'replacement'")
            }
            #expect(try store.read { db in try store.cannedJarIds(db, pins: pins) } == ["read-later"])
            #expect(try store.read { db in try store.checkCans(db, pins: pins) }["read-later"]?.isIntact == true)
        }
    }

    @Test("Deleted database identities are discovered from records even without pins")
    func recordInventory() async throws {
        let store = try freshStore()
        _ = try seal(store, "invoice")
        _ = try await canReadLater(store)
        try store.write { db in try db.execute(sql: "DELETE FROM jars WHERE id = 'read-later'") }
        let checks = try store.read { db in try store.checkCans(db, pins: MemoryCanPins()) }
        #expect(checks["read-later"]?.problems.contains(.jarMissing) == true)
        #expect(checks["reference"]?.isIntact == false)
    }

    @Test("A pin keeps a jar locked when its record is deleted, in the store's writes too")
    func missingRecordStaysLocked() async throws {
        let store = try freshStore()
        let page = try seal(store, "invoice")
        let (_, pins) = try await canReadLater(store)
        let url = try #require(store.cans.location(of: "read-later"))
        try unlock(url)
        try FileManager.default.removeItem(at: url)
        #expect(try store.read { db in try store.cannedJarIds(db, pins: pins) } == ["read-later"])
        let checks = try store.read { db in try store.checkCans(db, pins: pins) }
        #expect(checks["read-later"]?.problems == [.recordMissing])
        #expect(checks["reference"] == nil)

        // The store's own writes count the pin too, so a Shortcut's seal (which runs no
        // Bench check first) can't put a page in, nothing comes out, and it can't be canned
        // again over its pin.
        #expect(throws: PantryStore.CanningError.jarIsCanned("read-later")) {
            try seal(store, "another", pins: pins)
        }
        #expect(try store.write { db in try store.unseal(db, itemId: page.id, pins: pins) } == nil)
        #expect(try store.read { db in try Item.fetchOne(db, key: page.id) }?.state == .sealed)
        #expect(throws: PantryStore.CanningError.alreadyCanned) {
            try store.read { db in try store.canRecord(db, jarId: "read-later", pins: pins) }
        }
        // A jar that was never canned still takes a seal.
        _ = try seal(store, "elsewhere", into: "reference", pins: pins)
    }

    @Test("Canning marks the record and every saved copy read-only on disk")
    func locksTheFiles() async throws {
        let store = try freshStore()
        let page = try seal(store, "invoice")
        _ = try await canReadLater(store)
        let copy = store.snapshots.url(for: try #require(page.snapshotPath))
        let record = try #require(store.cans.location(of: "read-later"))
        #expect(try FileManager.default.attributesOfItem(atPath: copy.path)[.immutable] as? Bool == true)
        #expect(try FileManager.default.attributesOfItem(atPath: record.path)[.immutable] as? Bool == true)
    }

    @Test("A canned jar takes no new seal and gives up no page; a note can still go on a page")
    func locked() async throws {
        let store = try freshStore()
        let page = try seal(store, "invoice")
        let (_, pins) = try await canReadLater(store)

        #expect(throws: PantryStore.CanningError.jarIsCanned("read-later")) { try seal(store, "another", pins: pins) }
        #expect(try store.write { db in try store.unseal(db, itemId: page.id, pins: pins) } == nil)
        #expect(try store.read { db in try Item.fetchOne(db, key: page.id) }?.state == .sealed)
        let note = try store.write { db in try store.addNote(db, text: "Context", jarId: "read-later", attachedTo: page.id) }
        #expect(note.attachedTo == page.id, "notes stay outside the record")
        #expect(try check(store, MemoryCanPins()) != nil)
    }

    @Test("A saved copy changed after canning breaks the seal, and says which page")
    func pageChanged() async throws {
        let store = try freshStore()
        let page = try seal(store, "invoice")
        let (_, pins) = try await canReadLater(store)
        let copy = store.snapshots.url(for: try #require(page.snapshotPath))
        try unlock(copy)
        try Data("EDITED".utf8).write(to: copy)

        #expect(try check(store, pins)?.problems == [.pageChanged("Invoice")])
    }

    @Test("Changing signed page metadata breaks the seal without changing the archive or signature",
          arguments: ["title", "url", "clearURL", "emptyURL", "sealedAt"])
    func metadataChanged(_ field: String) async throws {
        let store = try freshStore()
        let page = try seal(store, "invoice")
        let (canned, pins) = try await canReadLater(store)
        try store.write { db in
            var changed = try #require(try Item.fetchOne(db, key: page.id))
            switch field {
            case "title": changed.title = "Forged invoice"
            case "url": changed.url = "https://juniperbakery.example/forged"
            case "clearURL": changed.url = nil
            case "emptyURL": changed.url = ""
            default: changed.sealedAt = (changed.sealedAt ?? changed.createdAt).addingTimeInterval(60)
            }
            try changed.update(db)
        }

        let checked = try #require(try check(store, pins))
        #expect(!checked.isIntact)
        #expect(checked.problems == [.pageChanged("Invoice")], "name comes from the signed record")
        #expect(checked.canned == canned)
        #expect(checked.canned?.isSigned == true)
        #expect(checked.verifiedSigner == .test)
        #expect(try store.snapshots.read(try #require(page.snapshotPath)) == Data("ARCHIVE invoice".utf8))
    }

    @Test("A signed nil URL cannot be replaced by an empty or nonempty URL", arguments: ["", "https://juniperbakery.example/"])
    func nilURLChanged(_ url: String) async throws {
        let store = try freshStore()
        var page = try seal(store, "invoice")
        page.url = nil
        try store.write { db in try page.update(db) }
        let (_, pins) = try await canReadLater(store)
        #expect(try check(store, pins)?.isIntact == true)
        page.url = url
        try store.write { db in try page.update(db) }
        #expect(try check(store, pins)?.problems == [.pageChanged("Invoice")])
    }

    @Test("Seal dates use the signed whole-second precision and createdAt fallback")
    func canonicalSealDates() async throws {
        let store = try freshStore()
        var page = try seal(store, "invoice")
        let wholeSecond = floor(page.createdAt.timeIntervalSince1970)
        page.sealedAt = Date(timeIntervalSince1970: wholeSecond + 0.125)
        try store.write { db in try page.update(db) }
        let (_, pins) = try await canReadLater(store)
        #expect(try check(store, pins)?.isIntact == true, "decoding the record drops fractional seconds")

        page.sealedAt = Date(timeIntervalSince1970: wholeSecond + 0.875)
        try store.write { db in try page.update(db) }
        #expect(try check(store, pins)?.isIntact == true, "subsecond differences were never signed")
        page.sealedAt = Date(timeIntervalSince1970: wholeSecond + 1)
        try store.write { db in try page.update(db) }
        #expect(try check(store, pins)?.problems == [.pageChanged("Invoice")])

        let fallbackStore = try freshStore()
        var fallback = try seal(fallbackStore, "invoice")
        fallback.sealedAt = nil
        try fallbackStore.write { db in try fallback.update(db) }
        let (_, fallbackPins) = try await canReadLater(fallbackStore)
        #expect(try check(fallbackStore, fallbackPins)?.isIntact == true)
        fallback.sealedAt = fallback.createdAt.addingTimeInterval(60)
        try fallbackStore.write { db in try fallback.update(db) }
        #expect(try check(fallbackStore, fallbackPins)?.problems == [.pageChanged("Invoice")])
    }

    @Test("A page gone from the jar, or slipped into it, breaks the seal")
    func pagesMissingAndAdded() async throws {
        let store = try freshStore()
        let page = try seal(store, "invoice")
        let other = try seal(store, "elsewhere", into: "reference")
        let (_, pins) = try await canReadLater(store)
        try store.write { db in
            guard var gone = try Item.fetchOne(db, key: page.id), var slipped = try Item.fetchOne(db, key: other.id) else { return }
            gone.jarId = "reference"
            slipped.jarId = "read-later"
            try gone.update(db)
            try slipped.update(db)
        }
        let problems = try #require(try check(store, pins)).problems
        #expect(problems.contains(.pageMissing("Invoice")))
        #expect(problems.contains(.pageAdded("Elsewhere")))
    }

    @Test("A record deleted, or swapped for one signed with another key, is noticed through its pin")
    func recordTampering() async throws {
        let store = try freshStore()
        _ = try seal(store, "invoice")
        let (canned, pins) = try await canReadLater(store)
        let file = try #require(store.cans.location(of: "read-later"))

        // Swapped: the same record, signed by someone else's key.
        let otherKey = try await EphemeralCanSigner().sign(canned.record)
        let forged = CannedJar(record: canned.record, signature: otherKey)
        try unlock(file)
        try JSONEncoder().encode(forged).write(to: file)
        #expect(try check(store, pins)?.problems == [.pinMismatch])

        // Edited: the record no longer matches its own signature.
        var bytes = canned.record
        bytes.append(contentsOf: Array(" ".utf8))
        let edited = CannedJar(record: bytes, signature: CanSignature(signature: canned.signature,
                                                                      publicKey: canned.publicKey, signer: canned.signer))
        try JSONEncoder().encode(edited).write(to: file)
        #expect(try check(store, pins)?.problems.contains(.signatureInvalid) == true)

        // Deleted: the jar reads as never canned, but its pin remembers.
        try FileManager.default.removeItem(at: file)
        #expect(!store.isCanned("read-later"))
        #expect(try check(store, pins)?.problems == [.recordMissing])
    }

    @Test("Relabeling Keychain signing as Secure Enclave signing invalidates both signature and pin")
    func signerTampering() throws {
        let store = try freshStore()
        _ = try seal(store, "invoice")
        let record = try store.read { db in try store.canRecord(db, jarId: "read-later", pins: MemoryCanPins()).canonicalData() }
        let key = P256.Signing.PrivateKey()
        let publicKey = key.publicKey.x963Representation
        let data = try CanSignature.signingData(record: record, publicKey: publicKey, signer: .keychain)
        let signature = CanSignature(signature: try key.signature(for: data).derRepresentation,
                                     publicKey: publicKey, signer: .keychain)
        let pins = MemoryCanPins()
        let canned = try store.write { db in try store.can(db, record: record, signature: signature, pins: pins) }
        #expect(try check(store, pins)?.verifiedSigner == .keychain)

        let forged = CannedJar(record: record, signature: CanSignature(signature: canned.signature,
                                                                      publicKey: publicKey, signer: .secureEnclave))
        #expect(!forged.isSigned)
        #expect(forged.pin != canned.pin)
        #expect(forged.verifiedSigner(matching: canned.pin) == nil)
        let file = try #require(store.cans.location(of: "read-later"))
        try unlock(file)
        try JSONEncoder().encode(forged).write(to: file)
        let checked = try #require(try check(store, pins))
        #expect(checked.problems == [.signatureInvalid, .pinMismatch])
        #expect(checked.verifiedSigner == nil)
    }

    @Test("Signing origin needs the trusted pin, not just a valid self-signed claim", arguments: [CanSignerKind.secureEnclave, .keychain, .test])
    func originNeedsPin(_ kind: CanSignerKind) throws {
        let record = Data("record".utf8)
        let key = P256.Signing.PrivateKey()
        let publicKey = key.publicKey.x963Representation
        let data = try CanSignature.signingData(record: record, publicKey: publicKey, signer: kind)
        let canned = CannedJar(record: record, signature: CanSignature(signature: try key.signature(for: data).derRepresentation,
                                                                       publicKey: publicKey, signer: kind))
        #expect(canned.isSigned)
        #expect(canned.verifiedSigner(matching: canned.pin) == kind)
        #expect(canned.verifiedSigner(matching: nil) == nil)
        let oldPin = CanPin(fingerprint: canned.fingerprint, publicKey: publicKey)
        #expect(canned.verifiedSigner(matching: oldPin) == nil)
        let wrongKey = CanPin(fingerprint: canned.fingerprint, publicKey: P256.Signing.PrivateKey().publicKey.x963Representation,
                              signer: kind, signatureVersion: 2)
        #expect(canned.verifiedSigner(matching: wrongKey) == nil)
        let wrongOrigin = CanPin(fingerprint: canned.fingerprint, publicKey: publicKey,
                                 signer: kind == .keychain ? .secureEnclave : .keychain, signatureVersion: 2)
        #expect(canned.verifiedSigner(matching: wrongOrigin) == nil)
        let wrongRecord = CanPin(fingerprint: "changed", publicKey: publicKey, signer: kind, signatureVersion: 2)
        #expect(canned.verifiedSigner(matching: wrongRecord) == nil)
        let decoded = try JSONDecoder().decode(CannedJar.self, from: JSONEncoder().encode(canned))
        #expect(decoded == canned)
        #expect(decoded.verifiedSigner(matching: canned.pin) == kind)

        // Removing or changing the format marker must not downgrade the new signature.
        var envelope = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(canned)) as? [String: Any])
        envelope.removeValue(forKey: "signatureVersion")
        let downgraded = try JSONDecoder().decode(CannedJar.self, from: JSONSerialization.data(withJSONObject: envelope))
        #expect(!downgraded.isSigned)
        #expect(downgraded.verifiedSigner(matching: canned.pin) == nil)
        envelope["signatureVersion"] = 99
        let unknown = try JSONDecoder().decode(CannedJar.self, from: JSONSerialization.data(withJSONObject: envelope))
        #expect(!unknown.isSigned)
        #expect(unknown.verifiedSigner(matching: canned.pin) == nil)
    }

    @Test("Legacy records and pins still verify contents but never authenticate a signing origin")
    func legacyOriginIsUnverified() throws {
        let store = try freshStore()
        _ = try seal(store, "invoice")
        let record = try store.read { db in try store.canRecord(db, jarId: "read-later", pins: MemoryCanPins()).canonicalData() }
        let key = P256.Signing.PrivateKey()
        let publicKey = key.publicKey.x963Representation
        let signature = try key.signature(for: record).derRepresentation
        // These JSON objects have exactly the pre-fix shape: no version or pinned signer.
        let envelope: [String: Any] = ["record": record.base64EncodedString(), "signature": signature.base64EncodedString(),
                                       "publicKey": publicKey.base64EncodedString(), "signer": "secureEnclave"]
        let oldPin: [String: Any] = ["fingerprint": Provenance.fingerprint(of: record), "publicKey": publicKey.base64EncodedString()]
        let pin = try JSONDecoder().decode(CanPin.self, from: JSONSerialization.data(withJSONObject: oldPin))
        let canned = try JSONDecoder().decode(CannedJar.self, from: JSONSerialization.data(withJSONObject: envelope))
        #expect(canned.signatureVersion == nil)
        #expect(canned.isSigned)
        #expect(canned.pin == pin)
        #expect(canned.verifiedSigner(matching: pin) == nil)
        let legacySignature = CanSignature(signature: signature, publicKey: publicKey, signer: .secureEnclave, signatureVersion: nil)
        #expect(throws: PantryStore.CanningError.changedWhileSigning) {
            try store.write { db in try store.can(db, record: record, signature: legacySignature, pins: MemoryCanPins()) }
        }
        #expect(!store.isCanned("read-later"))
        try store.cans.write(canned, for: "read-later")
        let checked = try #require(try store.read { db in try store.checkCan(db, jarId: "read-later", pin: pin) })
        #expect(checked.isIntact)
        #expect(checked.verifiedSigner == nil)

        // An existing raw-record signature cannot be presented as an authenticated envelope.
        var promoted = envelope
        promoted["signatureVersion"] = 2
        let forged = try JSONDecoder().decode(CannedJar.self, from: JSONSerialization.data(withJSONObject: promoted))
        #expect(!forged.isSigned)
        #expect(forged.verifiedSigner(matching: pin) == nil)
    }

    @Test("Canning needs something sealed, every copy matching, and the jar unchanged while it's signed")
    func refusals() async throws {
        let store = try freshStore()
        #expect(throws: PantryStore.CanningError.nothingSealed) {
            try store.read { db in try store.canRecord(db, jarId: "read-later", pins: MemoryCanPins()) }
        }
        #expect(throws: PantryStore.CanningError.noSuchJar) {
            try store.read { db in try store.canRecord(db, jarId: "no-such-jar", pins: MemoryCanPins()) }
        }

        let page = try seal(store, "invoice")
        try store.write { db in
            _ = try store.recordProvenance(db, Provenance(fingerprint: "0000"), for: page.id)
        }
        #expect(throws: PantryStore.CanningError.copyChanged("Invoice")) {
            try store.read { db in try store.canRecord(db, jarId: "read-later", pins: MemoryCanPins()) }
        }

        let fresh = try freshStore()
        _ = try seal(fresh, "invoice")
        let record = try fresh.read { db in try fresh.canRecord(db, jarId: "read-later", pins: MemoryCanPins()).canonicalData() }
        let signature = try await EphemeralCanSigner().sign(record)
        _ = try seal(fresh, "receipt")             // sealed while the record was being signed
        #expect(throws: PantryStore.CanningError.changedWhileSigning) {
            try fresh.write { db in try fresh.can(db, record: record, signature: signature, pins: MemoryCanPins()) }
        }
        #expect(!fresh.isCanned("read-later"))
    }
}
