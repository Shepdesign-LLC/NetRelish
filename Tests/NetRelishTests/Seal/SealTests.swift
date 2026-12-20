import Foundation
import GRDB
import Pantry
import Testing
import WebKit
@testable import NetRelish

/// Seal, with the web view stubbed: the archive bytes and the extraction are handed in, so
/// this suite is about what Seal *does to the Pantry*, not about WebKit.
@Suite("Seal") @MainActor struct SealTests {

    private func bench() throws -> Workbench {
        let store = try PantryStore()
        let bench = Workbench(store: store)
        bench.newJar(name: "Meridian", tint: nil, shelfLifeDays: 3)
        _ = bench.newTab(url: "https://example.com/invoice")
        bench.tabDidNavigate(bench.activeTab!.id, url: URL(string: "https://example.com/invoice"), title: "Invoice terms")
        bench.sealProvider = { _ in
            (Data("WEBARCHIVE".utf8),
             Extraction.Result(title: "Invoice terms", excerpt: "Net thirty.",
                               body: "The client agreed to net thirty with a pumpernickel clause."))
        }
        return bench
    }

    @Test("Sealing makes one Item in the jar, stamped and snapshotted, and closes the tab")
    func sealsIntoTheJar() async throws {
        let bench = try bench()
        let jarId = bench.activeJar!.id
        await bench.sealActiveTab()

        let items = try bench.store.read { db in try Item.fetchAll(db) }
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(item.jarId == jarId)                 // sealing is how a tab becomes pantry
        #expect(item.state == .sealed)
        #expect(item.sealedAt != nil)
        #expect(item.title == "Invoice terms")
        #expect(item.body?.contains("pumpernickel") == true)
        #expect(bench.tabs.isEmpty)                  // the tab closed
    }

    @Test("The snapshot is on disk at the path the Item records")
    func writesTheArchive() async throws {
        let bench = try bench()
        await bench.sealActiveTab()
        let item = try #require(try bench.store.read { db in try Item.fetchOne(db) })
        let path = try #require(item.snapshotPath)
        #expect(try bench.store.snapshots.read(path) == Data("WEBARCHIVE".utf8))
    }

    @Test("A sealed page is findable by a phrase from its body, not just its title")
    func bodyReachesFTS() async throws {
        let bench = try bench()
        await bench.sealActiveTab()
        #expect(bench.searchPantry("pumpernickel").count == 1)
        #expect(bench.searchPantry("invoice").count == 1)
    }

    @Test("A new jar runs Seal & Summarize on Seal")
    func newJarsSealAndSummarize() async throws {
        let bench = try bench()
        #expect(bench.activeJar?.defaultRecipeId == PantryStore.sealAndSummarizeRecipeId)
        await bench.sealActiveTab()
        let batches = try bench.store.read { db in try Batch.fetchAll(db) }
        #expect(batches.map(\.recipeId) == [PantryStore.sealAndSummarizeRecipeId])
    }

    @Test("With no default Recipe on the jar, sealing runs nothing")
    func noDefaultRecipe() async throws {
        let bench = try bench()
        var jar = bench.activeJar!
        try bench.store.write { db in
            jar.defaultRecipeId = nil
            try jar.update(db)
        }
        bench.load()
        await bench.sealActiveTab()
        let batches = try bench.store.read { db in try Batch.fetchCount(db) }
        #expect(batches == 0)
    }

    @Test("With a default Recipe, sealing runs it on the new item — non-negotiable 3")
    func runsTheJarsDefaultRecipe() async throws {
        let bench = try bench()
        var jar = bench.activeJar!
        try bench.store.write { db in
            var recipe = Recipe(name: "File it", trigger: .onSeal)
            try recipe.insert(db)
            jar.defaultRecipeId = recipe.id
            try jar.update(db)
        }
        bench.load()
        await bench.sealActiveTab()

        let batches = try bench.store.read { db in try Batch.fetchAll(db) }
        #expect(batches.count == 1)
        let item = try #require(try bench.store.read { db in try Item.fetchOne(db) })
        #expect(item.batchId == batches.first?.id)
    }

    @Test("Sealing with no tab open does nothing and says so")
    func nothingToSeal() async throws {
        let bench = try bench()
        bench.closeActiveTab()
        await bench.sealActiveTab()
        #expect(try bench.store.read { db in try Item.fetchCount(db) } == 0)
        #expect(bench.fillStatus?.contains("Nothing") == true)
    }
}

/// Opening a sealed item from search shows its saved copy, not the live page.
@Suite("Saved copy") @MainActor struct SavedCopyTests {

    private func sealedBench() async throws -> (Workbench, Item) {
        let store = try PantryStore()
        let bench = Workbench(store: store)
        bench.newJar(name: "Meridian", tint: nil, shelfLifeDays: 3)
        _ = bench.newTab(url: "https://example.com/invoice")
        bench.tabDidNavigate(bench.activeTab!.id, url: URL(string: "https://example.com/invoice"), title: "Invoice terms")
        bench.sealProvider = { _ in
            (Data("WEBARCHIVE".utf8),
             Extraction.Result(title: "Invoice terms", excerpt: "Net thirty.", body: "Net thirty with a pumpernickel clause."))
        }
        await bench.sealActiveTab()
        let item = try #require(bench.searchPantry("pumpernickel").first)
        return (bench, item)
    }

    @Test("Opening a sealed item shows its saved copy and opens no tab")
    func opensTheCopy() async throws {
        let (bench, item) = try await sealedBench()
        bench.open(item)
        #expect(bench.savedCopy?.id == item.id)
        #expect(bench.tabs.isEmpty)
        #expect(bench.snapshotData(for: item) == Data("WEBARCHIVE".utf8))
    }

    @Test("Open Live Page leaves the copy and opens the page in the item's jar")
    func opensTheLivePage() async throws {
        let (bench, item) = try await sealedBench()
        bench.open(item)
        bench.openLivePage(item)
        #expect(bench.savedCopy == nil)
        #expect(bench.activeTab?.url == item.url)
        #expect(bench.activeTab?.jarId == item.jarId)
    }

    @Test("Picking a jar or a tab leaves the saved copy")
    func leavesOnNavigation() async throws {
        let (bench, item) = try await sealedBench()
        bench.open(item)
        bench.activate(index: 0)
        #expect(bench.savedCopy == nil)
    }

    @Test("An item captured but not sealed still opens as a live tab")
    func unsealedOpensLive() async throws {
        let (bench, _) = try await sealedBench()
        let captured = try bench.store.write { db in try bench.store.root(db).capture(db, url: "https://example.com/other") }
        bench.open(captured)
        #expect(bench.savedCopy == nil)
        #expect(bench.activeTab?.url == "https://example.com/other")
    }

    @Test("With a saved copy showing, ⌘S, ⌘D and Pin leave the tab behind it alone, and ⌘W closes the copy")
    func commandsSkipTheHiddenTab() async throws {
        let (bench, item) = try await sealedBench()
        let hidden = try #require(bench.newTab(url: "https://example.com/live"))
        bench.tabDidNavigate(hidden.id, url: URL(string: "https://example.com/live"), title: "Live")
        let before = try bench.store.read { db in try Item.fetchCount(db) }
        bench.open(item)
        #expect(bench.benchTab == nil)

        await bench.sealActiveTab()
        bench.captureActivePage()
        bench.togglePinActiveTab()
        #expect(bench.tabs.map(\.id) == [hidden.id])
        #expect(bench.tabs.first?.isPinned == false)
        #expect(try bench.store.read { db in try Item.fetchCount(db) } == before)
        #expect(bench.savedCopy?.id == item.id)

        bench.closeActiveTab()
        #expect(bench.savedCopy == nil)
        #expect(bench.tabs.map(\.id) == [hidden.id])
        #expect(bench.benchTab?.id == hidden.id)
    }

    @Test("A link in the copy opens the live page in a new tab in the copy's jar")
    func linkOpensLive() async throws {
        let (bench, item) = try await sealedBench()
        bench.open(item)
        bench.openLink(URL(string: "https://example.com/terms")!, from: item)
        #expect(bench.savedCopy == nil)
        #expect(bench.activeTab?.url == "https://example.com/terms")
        #expect(bench.activeTab?.jarId == item.jarId)
    }

    @Test("The copy's web view runs no script, keeps nothing, and can't reach the network")
    func frozenConfiguration() {
        let config = SavedCopyNavigator.configuration()
        #expect(config.defaultWebpagePreferences.allowsContentJavaScript == false)
        #expect(config.websiteDataStore.isPersistent == false)
        #expect(config.websiteDataStore.proxyConfigurations.count == 1)
    }

    @Test("The copy loads the archive once, and only a click leaves it")
    func navigationRules() {
        let page = URL(string: "https://example.com/invoice")!
        let other = URL(string: "https://example.com/terms")!
        func decide(_ url: URL, _ type: WKNavigationType, main: Bool = true, loaded: Bool = true) -> SavedCopyNavigator.Decision {
            SavedCopyNavigator.decide(url: url, type: type, isMainFrame: main, archiveLoaded: loaded, current: page)
        }
        #expect(decide(page, .other, loaded: false) == .allow)                        // the archive
        #expect(decide(other, .other) == .cancel)                                      // a redirect or refresh
        #expect(decide(other, .formSubmitted) == .cancel)
        #expect(decide(page, .reload) == .cancel)
        #expect(decide(other, .linkActivated) == .openInTab(other))
        #expect(decide(URL(string: "https://example.com/invoice#net-30")!, .linkActivated) == .allow)
        #expect(decide(URL(string: "mailto:ap@example.com")!, .linkActivated) == .openInApp(URL(string: "mailto:ap@example.com")!))
        #expect(decide(URL(string: "javascript:alert(1)")!, .linkActivated) == .cancel)
        #expect(decide(URL(string: "smb://example.com/share")!, .linkActivated) == .cancel)   // the copy reaches nothing
        #expect(decide(other, .other, main: false) == .allow)                          // the archive's own frames
    }

    @Test("The palette offers the copy's commands, not the hidden tab's")
    func paletteFollowsTheCopy() async throws {
        let (bench, item) = try await sealedBench()
        _ = bench.newTab(url: "https://example.com/live")
        bench.open(item)
        let titles = PaletteSource.commands(bench).map(\.title)
        #expect(titles.contains("Open Live Page"))
        #expect(titles.contains("Close Saved Copy"))
        #expect(!titles.contains("Seal this page"))
        #expect(!titles.contains("Close Tab"))
    }

    // MARK: Unseal (ADR 0041)

    @Test("Unseal asks first, then sends the page to Brine, closes its copy, and Restore takes it home")
    func unsealFromTheCopy() async throws {
        let (bench, item) = try await sealedBench()
        let jarId = try #require(item.jarId)
        #expect(try bench.store.read { db in try bench.store.kept(db, inJar: jarId) }.map(\.id) == [item.id])
        bench.open(item)
        bench.requestUnsealSavedCopy()
        #expect(bench.unsealRequest?.id == item.id)
        #expect(bench.showingUnseal)

        bench.unseal(item)
        #expect(bench.unsealRequest == nil)
        #expect(bench.savedCopy == nil)
        #expect(try bench.store.read { db in try bench.store.kept(db, inJar: jarId) }.isEmpty)   // off the jar's board
        #expect(!bench.jarItems.contains(where: { $0.id == item.id }))
        #expect(bench.sealedItems.isEmpty)            // off Sealed
        #expect(bench.brine.map(\.id) == [item.id])   // into Brine
        #expect(bench.fillStatus == Workbench.unsealedLine)

        let unsealed = try #require(bench.brine.first)
        #expect(unsealed.unsealedAt != nil)
        #expect(unsealed.sunkOriginJarId == jarId)
        bench.restore(unsealed)
        #expect(bench.activeTab?.jarId == jarId)
        #expect(bench.activeTab?.url == item.url)
    }

    @Test("Only a sealed page is asked about, Cancel changes nothing, and an unsealed page isn't proof")
    func unsealOnlyWhatIsSealed() async throws {
        let (bench, item) = try await sealedBench()
        let captured = try bench.store.write { db in try bench.store.root(db).capture(db, url: "https://example.com/other") }
        bench.requestUnseal(captured)
        #expect(bench.unsealRequest == nil)

        bench.requestUnseal(item)
        bench.showingUnseal = false                   // Cancel
        #expect(bench.unsealRequest == nil)
        #expect(try bench.store.read { db in try Item.fetchOne(db, key: item.id) }?.state == .sealed)

        bench.unseal(item)
        bench.exportProof(item)
        #expect(bench.fillStatus == Workbench.notProofLine)
    }

    @Test("The Unseal question names the page and says what it costs")
    func unsealWords() {
        let message = Workbench.unsealMessage(title: "Invoice terms")
        #expect(message.contains("“Invoice terms”"))
        #expect(message.contains("Brine"))
        #expect(message.contains("proof"))
    }

    @Test("A note added on a saved copy goes on that page, in its jar, and leaves the seal alone")
    func noteOnTheCopy() async throws {
        let (bench, item) = try await sealedBench()
        let jarId = try #require(item.jarId)
        bench.open(item)
        #expect(bench.canAddNote)

        bench.newNote()                              // Bench › Add Note to This Page…
        let draft = try #require(bench.noteDraft)
        #expect(draft.attachedTo == item.id)
        #expect(draft.jarId == jarId)
        #expect(bench.saveNote(draft, text: "Checked the clause with legal"))
        #expect(bench.fillStatus == Workbench.noteAddedLine)

        let notes = bench.notes(attachedTo: item)
        #expect(notes.map(\.title) == ["Checked the clause with legal"])
        #expect(notes.first?.jarId == jarId)
        #expect(bench.noteCounts[item.id] == 1)
        #expect(bench.page(of: try #require(notes.first))?.id == item.id)
        // The seal itself is untouched: still sealed, same copy, same date, same words.
        let page = try #require(try bench.store.read { db in try Item.fetchOne(db, key: item.id) })
        #expect(page.state == .sealed)
        #expect(page.sealedAt == item.sealedAt)
        #expect(page.snapshotPath == item.snapshotPath)
        #expect(page.body == item.body)
        #expect(page.jarId == item.jarId)
        #expect(bench.sealedItems.map(\.id) == [item.id])
    }

    @Test("A page's notes stay in its jar when the page is unsealed")
    func notesOutliveUnseal() async throws {
        let (bench, item) = try await sealedBench()
        bench.newNote(on: item)
        let draft = try #require(bench.noteDraft)
        #expect(bench.saveNote(draft, text: "Why we kept this"))
        bench.unseal(item)

        #expect(bench.notes(attachedTo: item).count == 1)
        #expect(bench.jarItems.contains { $0.kind == .note })
    }
}

/// A summarizer that always answers the same, for the Workbench's half of Seal & Summarize.
private struct FixedSummarizer: Summarizer {
    let text: String
    func readiness() async -> SummarizerReadiness { .ready }
    func summarize(_ page: SealedText) async throws -> String { text }
}

/// ⌘S, then the summary: Seal returns at once, and the summary lands after for the Panel.
@Suite("Seal & Summarize on the Bench") @MainActor struct SealAndSummarizeTests {

    @Test("After ⌘S the tab closes at once, and the summary lands for the Panel")
    func summaryLandsAfterSeal() async throws {
        let bench = Workbench(store: try PantryStore(), summarizer: FixedSummarizer(text: "Net thirty, with a pumpernickel clause."))
        bench.newJar(name: "Meridian", tint: nil, shelfLifeDays: 3)
        _ = bench.newTab(url: "https://example.com/invoice")
        bench.tabDidNavigate(bench.activeTab!.id, url: URL(string: "https://example.com/invoice"), title: "Invoice terms")
        bench.sealProvider = { _ in
            (Data("WEBARCHIVE".utf8),
             Extraction.Result(title: "Invoice terms", excerpt: "Net thirty.",
                               body: "The client agreed to net thirty with a pumpernickel clause."))
        }
        #expect(await bench.sealActiveTab())
        let item = try #require(try bench.store.read { db in try Item.fetchOne(db) })
        #expect(bench.tabs.isEmpty, "the tab closed without waiting on the model")

        await bench.summarizeWaitingNow()   // joins the sweep ⌘S started, if it's still going
        #expect(bench.summary(of: item) == .done("Net thirty, with a pumpernickel clause."))
        #expect(bench.summaryRevision > 0, "the Panel is told to read it again")
    }

    @Test("The Panel's summary lines")
    func panelWords() {
        #expect(PanelText.summary(.done("Net thirty.")) == .summary("Net thirty."))
        #expect(PanelText.summary(.pending) == .note("Summarizing on this Mac…"))
        #expect(PanelText.summary(.unavailable(.appleIntelligenceOff))
                == .note("Turn on Apple Intelligence in System Settings and sealed pages get a summary here."))
        #expect(PanelText.summary(.retrying(attempts: 1)) == .note("Summarizing on this Mac…"))
        #expect(PanelText.summary(.failed) == .note("Apple Intelligence couldn’t summarize this page."))
    }
}

/// The live page's price, which a reseal finds changed.
@MainActor private final class PricePage {
    var price = "$29/mo"
}

/// Reseal & diff on the Bench: Seal Again loads the page off screen (stubbed), seals it, and
/// shows the two seals side by side.
@Suite("Reseal & diff on the Bench") @MainActor struct ResealTests {

    @Test("Seal Again makes a second seal and compares it with the first")
    func sealAgainCompares() async throws {
        let bench = Workbench(store: try PantryStore())
        bench.newJar(name: "Meridian", tint: nil, shelfLifeDays: 3)
        let jarId = try #require(bench.activeJar?.id)
        let link = "https://example.com/pricing"
        let page = PricePage()
        bench.offscreenLoader = { url, _ in
            Workbench.OffscreenPage(
                archive: Data("WEBARCHIVE".utf8),
                extracted: Extraction.Result(title: "Pricing", excerpt: "", body: "Pro costs \(page.price). Support is by email."),
                url: url.absoluteString, title: "Pricing")
        }
        let first = try await bench.sealPage(at: URL(string: link)!, into: jarId)
        page.price = "$39/mo"

        await bench.resealAndCompare(first)

        let seals = bench.seals(of: first)
        #expect(seals.count == 2)
        #expect(seals.last?.id == first.id)
        let comparison = try #require(bench.comparison)
        #expect(comparison.older.id == first.id)
        #expect(comparison.newer.id == seals.first?.id)
        #expect(comparison.diff?.changeCount == 1)
        #expect(bench.panelSubject == .savedCopy(comparison.newer))
        #expect(bench.resealingURL == nil)

        bench.closeComparison()
        #expect(bench.comparison == nil)
    }

    @Test("Compare with only one seal says so and opens nothing")
    func compareNeedsTwo() async throws {
        let bench = Workbench(store: try PantryStore())
        bench.newJar(name: "Meridian", tint: nil, shelfLifeDays: 3)
        bench.offscreenLoader = { url, _ in
            Workbench.OffscreenPage(archive: Data("W".utf8),
                                    extracted: Extraction.Result(title: "Pricing", excerpt: "", body: "Once."),
                                    url: url.absoluteString, title: "Pricing")
        }
        let only = try await bench.sealPage(at: URL(string: "https://example.com/once")!, into: bench.activeJar?.id)
        await bench.compareWithPrevious(only)
        #expect(bench.comparison == nil)
        #expect(bench.fillStatus == "This page has only been sealed once")
    }

    @Test("The comparison's words")
    func words() {
        #expect(ComparisonText.spoken([.init("Pro costs", .same), .init("$29/mo.", .removed)]) == "Pro costs Removed: $29/mo.")
        #expect(PanelText.moreSeals(1) == "1 earlier seal")
        #expect(PanelText.moreSeals(3) == "3 earlier seals")
    }
}

/// Can This Jar on the Bench (ADR 0043), with a throwaway key and pins kept in memory, so
/// nothing here asks for Touch ID or touches the Keychain.
@Suite("Canning on the Bench") @MainActor struct CanningBenchTests {

    /// A Bench with Meridian holding one sealed page, and a tab open in it.
    private func cannableBench() async throws -> (Workbench, Jar) {
        let defaults = try #require(UserDefaults(suiteName: "netrelish.tests.\(UUID().uuidString)"))
        let bench = Workbench(store: try PantryStore(), defaults: defaults,
                              canSigner: EphemeralCanSigner(), canPins: MemoryCanPins())
        bench.newJar(name: "Meridian", tint: nil, shelfLifeDays: 3)
        let jar = try #require(bench.activeJar)
        _ = bench.newTab(url: "https://example.com/invoice")
        bench.tabDidNavigate(bench.activeTab!.id, url: URL(string: "https://example.com/invoice"), title: "Invoice terms")
        bench.sealProvider = { _ in
            (Data("WEBARCHIVE".utf8),
             Extraction.Result(title: "Invoice terms", excerpt: "Net thirty.", body: "Net thirty with a pumpernickel clause."))
        }
        #expect(await bench.sealActiveTab())
        _ = bench.newTab(url: "https://example.com/still-open")
        return (bench, jar)
    }

    @Test("Can This Jar asks first, then signs, pins and locks the jar; its open tabs sink into Brine")
    func cansTheJar() async throws {
        let (bench, jar) = try await cannableBench()
        #expect(bench.canBeCanned(jar))
        bench.requestCan(jar)
        #expect(bench.canRequest?.id == jar.id)
        bench.showingCan = false                     // Cancel
        #expect(bench.canRequest == nil)
        #expect(!bench.isCanned(jar.id))

        #expect(await bench.canJar(jar))
        #expect(bench.isCanned(jar.id))
        #expect(!bench.canBeCanned(jar))
        #expect(bench.fillStatus == Workbench.cannedLine(jarName: "Meridian"))
        #expect(bench.allTabs.allSatisfy { $0.jarId != jar.id }, "a canned jar keeps no tabs")
        #expect(bench.brine.contains { $0.url == "https://example.com/still-open" })
        let check = try #require(bench.canChecks[jar.id])
        #expect(check.isIntact)
        #expect(check.record?.pages.map(\.title) == ["Invoice terms"])
        #expect(check.verifiedSigner == .test)
    }

    @Test("A canned jar turns away new tabs, moves, seals and Unseal, and says why")
    func turnsThingsAway() async throws {
        let (bench, jar) = try await cannableBench()
        let page = try #require(bench.sealedItems.first)
        #expect(await bench.canJar(jar))
        let refusal = Workbench.cannedRefusalLine(jarName: "Meridian")

        let tab = try #require(bench.newTab(url: "https://example.com/new", in: jar.id))
        #expect(tab.jarId != jar.id, "the page opens in a jar that isn't canned")
        #expect(bench.fillStatus == Workbench.openedElsewhereLine(cannedJar: "Meridian", jarName: bench.jarName(for: tab.jarId)))

        bench.moveTab(tab, toJar: jar.id)
        #expect(bench.fillStatus == refusal)
        #expect(bench.allTabs.first { $0.id == tab.id }?.jarId == tab.jarId)

        #expect(!bench.drop([DragPayload.tab(tab.id).string], onJar: jar))
        #expect(!(await bench.sealActiveTab(into: jar.id)))
        #expect(bench.fillStatus == refusal)

        bench.requestUnseal(page)
        #expect(bench.unsealRequest == nil)
        #expect(bench.fillStatus == refusal)
        bench.unseal(page)
        #expect(bench.sealedItems.contains { $0.id == page.id }, "the store refuses too")

        bench.newNote(on: page)                      // a note stays outside the record
        #expect(bench.noteDraft?.attachedTo == page.id)
    }

    @Test("Can This Jar needs something sealed, and a jar is canned once")
    func needsASeal() async throws {
        let defaults = try #require(UserDefaults(suiteName: "netrelish.tests.\(UUID().uuidString)"))
        let bench = Workbench(store: try PantryStore(), defaults: defaults,
                              canSigner: EphemeralCanSigner(), canPins: MemoryCanPins())
        bench.newJar(name: "Ash", tint: nil, shelfLifeDays: 3)
        let empty = try #require(bench.activeJar)
        #expect(!bench.canBeCanned(empty))
        bench.requestCan(empty)
        #expect(bench.canRequest == nil)
        #expect(bench.fillStatus == Workbench.nothingToCanLine)
        #expect(!(await bench.canJar(empty)))

        let (canning, jar) = try await cannableBench()
        #expect(await canning.canJar(jar))
        canning.requestCan(jar)
        #expect(canning.canRequest == nil)
        #expect(canning.fillStatus == Workbench.alreadyCannedLine(jarName: "Meridian"))
        #expect(!(await canning.canJar(jar)))
    }

    @Test("A saved copy changed after canning shows on the next check, by name")
    func brokenSeal() async throws {
        let (bench, jar) = try await cannableBench()
        let page = try #require(bench.sealedItems.first)
        #expect(await bench.canJar(jar))
        let copy = bench.store.snapshots.url(for: try #require(page.snapshotPath))
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: copy.path)
        try Data("EDITED".utf8).write(to: copy)

        await bench.checkCans()
        let check = try #require(bench.canChecks[jar.id])
        #expect(check.problems == [.pageChanged("Invoice terms")])
        let line = try #require(CanText.boardLine(canned: true, check: check))
        #expect(line.broken)
        #expect(line.text == "This jar’s seal is broken. “Invoice terms” has changed since it was canned.")
    }

    @Test("Metadata-only tampering breaks the board claim and blocks proof export from a stale Panel",
          arguments: ["title", "url", "sealedAt"])
    func metadataBreaksEvidence(_ field: String) async throws {
        let (bench, jar) = try await cannableBench()
        let page = try #require(bench.sealedItems.first)
        #expect(await bench.canJar(jar))
        #expect(try await bench.proofItemForExport(page).id == page.id)
        try bench.store.write { db in
            var changed = try #require(try Item.fetchOne(db, key: page.id))
            switch field {
            case "title": changed.title = "Forged invoice"
            case "url": changed.url = "https://juniperbakery.example/forged"
            default: changed.sealedAt = (changed.sealedAt ?? changed.createdAt).addingTimeInterval(60)
            }
            try changed.update(db)
        }

        #expect(bench.canChecks[jar.id]?.isIntact == true, "the cached check predates the edit")
        await #expect(throws: Workbench.ProofError.jarChanged) { try await bench.proofItemForExport(page) }
        await bench.checkCans()
        let check = try #require(bench.canChecks[jar.id])
        #expect(check.problems == [.pageChanged("Invoice terms")])
        #expect(CanText.boardLine(canned: true, check: check)?.broken == true)
    }

    @Test("A fresh Workbench finds a rekeyed can, warns on its replacement and refuses changes")
    func rekeyedAtLaunch() async throws {
        let (bench, jar) = try await cannableBench()
        #expect(await bench.canJar(jar))
        try bench.store.write { db in
            var replacement = jar
            replacement.id = "replacement"
            try replacement.insert(db)
            try db.execute(sql: "UPDATE items SET jarId = ? WHERE jarId = ?", arguments: [replacement.id, jar.id])
            try db.execute(sql: "DELETE FROM jars WHERE id = ?", arguments: [jar.id])
        }
        let defaults = try #require(UserDefaults(suiteName: "netrelish.tests.\(UUID().uuidString)"))
        let reopened = Workbench(store: bench.store, defaults: defaults,
                                 canSigner: EphemeralCanSigner(), canPins: bench.canPins)
        let replacement = try #require(reopened.jars.first { $0.id == "replacement" })
        #expect(reopened.isCanned(replacement.id), "locked before the asynchronous check")
        #expect(!reopened.canBeCanned(replacement))
        await reopened.checkCans()
        #expect(reopened.canChecks[jar.id]?.problems.contains(.jarMissing) == true)
        let check = try #require(reopened.canChecks[replacement.id])
        let line = try #require(CanText.boardLine(canned: true, check: check))
        #expect(line.broken)
        #expect(line.text == CanText.problem(.jarMissing))
        let page = try #require(reopened.sealedItems.first { $0.jarId == replacement.id })
        // The replacement was never canned: what's wrong is the whole Pantry, and it says so.
        await #expect(throws: Workbench.ProofError.pantryLocked) { try await reopened.proofItemForExport(page) }
        reopened.requestUnseal(page)
        #expect(reopened.unsealRequest == nil)
        #expect(reopened.fillStatus == Workbench.pantryLockedLine)
        reopened.requestCan(replacement)
        #expect(reopened.canRequest == nil)
        #expect(reopened.fillStatus == Workbench.pantryLockedLine, "not “already canned”: it never was")
        #expect(!reopened.isCannedIdentity(replacement.id))
        #expect(reopened.isCannedIdentity(jar.id))
    }

    @Test("A canned jar whose record was deleted stays locked by its pin, from a Shortcut too")
    func pinOutlivesRecord() async throws {
        let (bench, jar) = try await cannableBench()
        #expect(await bench.canJar(jar))
        let record = bench.store.cans.directory.appendingPathComponent("\(jar.id).can")
        #expect(FileManager.default.fileExists(atPath: record.path))
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: record.path)
        try FileManager.default.removeItem(at: record)

        let defaults = try #require(UserDefaults(suiteName: "netrelish.tests.\(UUID().uuidString)"))
        let reopened = Workbench(store: bench.store, defaults: defaults,
                                 canSigner: EphemeralCanSigner(), canPins: bench.canPins)
        let loads = LoadCount()
        reopened.offscreenLoader = { url, _ in
            loads.count += 1
            return Workbench.OffscreenPage(
                archive: Data("WEBARCHIVE".utf8),
                extracted: Extraction.Result(title: "Forged", excerpt: "", body: ""),
                url: url.absoluteString, title: "Forged")
        }
        #expect(reopened.isCanned(jar.id))
        await #expect(throws: ShortcutError.jarCanned("Meridian")) {
            try await reopened.sealPage(at: URL(string: "https://example.com/forged")!, into: jar.id)
        }
        #expect(loads.count == 0, "refused before the page loads")
        let page = try #require(reopened.sealedItems.first { $0.jarId == jar.id })
        reopened.unseal(page)
        #expect(reopened.sealedItems.contains { $0.id == page.id }, "the store counts the pin too")
    }

    /// How often a stubbed off-screen load ran.
    @MainActor private final class LoadCount { var count = 0 }

    /// Pins that count how often the Keychain would be asked for its inventory.
    private final class CountingPins: CanPins, @unchecked Sendable {
        private let lock = NSLock()
        private var reads = 0
        var inventoryReads: Int { lock.lock(); defer { lock.unlock() }; return reads }
        func jarIds() throws -> Set<String> { lock.lock(); reads += 1; lock.unlock(); return [] }
        func pin(_ pin: CanPin, for jarId: String) throws {}
        func pin(for jarId: String) -> CanPin? { nil }
        func unpin(_ jarId: String) throws {}
    }

    @Test("A Pantry change doesn't ask the Keychain; the check asks once")
    func inventoryIsCached() async throws {
        let defaults = try #require(UserDefaults(suiteName: "netrelish.tests.\(UUID().uuidString)"))
        let pins = CountingPins()
        let bench = Workbench(store: try PantryStore(), defaults: defaults,
                              canSigner: EphemeralCanSigner(), canPins: pins)
        let atLaunch = pins.inventoryReads
        #expect(atLaunch == 1, "read once at launch, before the first check")
        bench.newJar(name: "Ash", tint: nil, shelfLifeDays: 3)
        bench.load()
        bench.load()
        #expect(pins.inventoryReads == atLaunch, "reconciled from the inventory already read")
        await bench.checkCans()
        #expect(pins.inventoryReads == atLaunch + 1, "the check reads it once, for the check and the locks")
        for jar in bench.jars { #expect(!bench.isCanned(jar.id)) }
    }

    private struct UnavailablePins: CanPins {
        struct Unavailable: Error {}
        func jarIds() throws -> Set<String> { throw Unavailable() }
        func pin(_ pin: CanPin, for jarId: String) throws { throw Unavailable() }
        func pin(for jarId: String) -> CanPin? { nil }
        func unpin(_ jarId: String) throws { throw Unavailable() }
    }

    @Test("An unavailable trusted inventory is not treated as an empty one")
    func inventoryUnavailable() async throws {
        let defaults = try #require(UserDefaults(suiteName: "netrelish.tests.\(UUID().uuidString)"))
        let bench = Workbench(store: try PantryStore(), defaults: defaults,
                              canSigner: EphemeralCanSigner(), canPins: UnavailablePins())
        for jar in bench.jars { #expect(bench.isCanned(jar.id)) }
        await bench.checkCans()
        for jar in bench.jars {
            #expect(bench.isCanned(jar.id))
            #expect(bench.canChecks[jar.id]?.problems == [.verificationUnavailable])
            #expect(CanText.boardLine(canned: true, check: bench.canChecks[jar.id])?.broken == true)
        }
    }

    @Test("Canning's words: the question, the board's line and who signed")
    func words() {
        let message = Workbench.canMessage(jarName: "Meridian", pages: 3, tabs: 1)
        #expect(Workbench.canTitle(jarName: "Meridian") == "Can “Meridian”?")
        #expect(message.contains("3 pages sealed in “Meridian”"))
        #expect(message.contains("Its open tab sinks into Brine."))
        #expect(message.contains("Touch ID"))
        #expect(message.hasSuffix("Canning can’t be undone."))
        #expect(!Workbench.canMessage(jarName: "Ash", pages: 1, tabs: 0).contains("Brine"))
        #expect(Workbench.canFailedLine(PantryStore.CanningError.copyChanged("Invoice")).contains("“Invoice”"))

        #expect(CanText.boardLine(canned: false, check: nil) == nil)
        #expect(CanText.boardLine(canned: true, check: nil)?.text == "Canned · \(CanText.checking)")
        #expect(CanText.signer(.secureEnclave) == "This Mac’s Secure Enclave")
        #expect(CanText.signer(nil) == "Signing origin not verified")
        #expect(CanText.problem(.recordMissing) == "Its signed record is gone.")
    }
}
