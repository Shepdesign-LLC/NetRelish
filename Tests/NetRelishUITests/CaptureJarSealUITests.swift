// CaptureJarSealUITests.swift — capture → jar → Seal in the built app (CLAUDE.md: "UI tests
// for capture → jar → seal"; P5 done-when: "VoiceOver can complete capture → jar → seal").
//
// Driven only through the accessibility tree: every element is found by the identifier or the
// name VoiceOver reads, every step is a key or a menu VoiceOver reaches too, and every result
// is checked in the words VoiceOver hears. Nothing is dragged. If this passes, the path has a
// spoken name at every step and a route that needs no pointer gesture.
//
// The app is launched with -NRUITestFixture (Sources/App/UITestFixture.swift, Debug builds
// only): a throwaway Pantry and defaults, the jars Juniper Bakery (in front) and Meridian after
// the two every fresh Pantry starts with, and one page served from inside the app. Nothing is
// read from your Pantry and nothing goes to the network. The constants below are the fixture's;
// UITestFixtureAccessibilityTests checks they still match it.

import XCTest

final class CaptureJarSealUITests: XCTestCase {
    // The fixture's page and jars (UITestFixture.pageURL, pageTitle, pageMarker, jarNames).
    static let pageURL = "nr-fixture://juniperbakery.example/invoice-terms"
    static let pageTitle = "Invoice terms"
    static let pageMarker = "Payment is due 30 days after delivery."
    static let pageHost = "juniperbakery.example"
    static let firstJar = "Juniper Bakery"
    static let targetJar = "Meridian"
    /// ⌘ and this digit show Meridian: it is the fourth jar on the fixture's Shelf, after Read
    /// Later, Reference and Juniper Bakery.
    static let targetJarKey = "4"

    /// Generous: a CI Mac can be slow to start WebKit's processes the first time.
    static let timeout: TimeInterval = 30
    /// Seal freezes the page and writes it before it says anything.
    static let sealTimeout: TimeInterval = 60

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: The path

    /// The walkthrough's main route: ⌘L, type the address, Return; ⌘D into Brine; ⌃⌘1 to
    /// Brine; the row's Restore to Meridian (the row's menu, whose items VoiceOver also lists as
    /// the row's actions); ⌘S; the page is sealed in Meridian's board and in Sealed.
    @MainActor
    func testCaptureIntoBrineRestoreToAJarAndSeal() throws {
        let app = launch()

        // 1. Open the page, from the keyboard.
        openFixturePage(in: app)

        // 2. ⌘D (Bench › Capture This Page): the status line says it, and the Brine pill holds it.
        app.typeKey("d", modifierFlags: .command)
        XCTAssertTrue(statusLine(in: app, "Captured into Brine").waitForExistence(timeout: Self.timeout),
                      "⌘D didn't say Captured into Brine")
        let pill = app.descendants(matching: .any).matching(identifier: "brine-pill")
            .matching(NSPredicate(format: "label == %@ AND value BEGINSWITH %@", "Brine", "1 item")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: Self.timeout), "The Brine pill doesn't say 1 item")

        // 3. ⌃⌘1 (Jars › Brine): the capture is one row, named for the page, its site after it.
        app.typeKey("1", modifierFlags: [.control, .command])
        let row = element(in: app, id: "smart-jar-row", label: Self.pageTitle)
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "The capture isn't a row in Brine")
        XCTAssertTrue(spokenValue(of: row).contains(Self.pageHost),
                      "The Brine row doesn't say its site: \(spokenValue(of: row))")

        // 4. Into Meridian without dragging: Restore to Meridian, from the row's menu.
        row.rightClick()
        let restore = app.menuItems["Restore to \(Self.targetJar)"]
        XCTAssertTrue(restore.waitForExistence(timeout: Self.timeout), "The Brine row has no Restore to Meridian")
        restore.click()

        // 5. It opens in Meridian: Meridian's strip holds the page, and the page arrives.
        XCTAssertTrue(chip(in: app, jar: Self.targetJar).waitForExistence(timeout: Self.timeout),
                      "The page didn't open in Meridian's tabs")
        waitForPage(in: app)

        // 6. ⌘S (Bench › Seal), and the rest.
        sealAndCheck(in: app, jar: Self.targetJar)
    }

    /// The keyboard route into a jar for a page that's open: Tab › Move Tab to Jar › Meridian
    /// in the menu bar (Ctrl-F2 or VO-M reaches it), then ⌘4 (Jars › Meridian), then ⌘S.
    @MainActor
    func testMoveTabToJarFromTheMenuBarAndSeal() throws {
        let app = launch()
        openFixturePage(in: app)

        // Meridian starts empty, so its count going to one tab can only be this move.
        let meridian = jarTile(in: app, named: Self.targetJar)
        XCTAssertTrue(spokenValue(of: meridian).contains("0 tabs"),
                      "\(Self.targetJar) didn't start empty, so its count can't show the move: \(spokenValue(of: meridian))")

        let tabMenu = app.menuBars.menuBarItems["Tab"]
        XCTAssertTrue(tabMenu.waitForExistence(timeout: Self.timeout), "There's no Tab menu")
        tabMenu.click()
        let move = tabMenu.menuItems["Move Tab to Jar"]
        XCTAssertTrue(move.waitForExistence(timeout: Self.timeout), "The Tab menu has no Move Tab to Jar")
        XCTAssertTrue(move.isEnabled, "Move Tab to Jar is disabled: the app has no page in front")
        move.click()
        let target = move.menuItems[Self.targetJar]
        XCTAssertTrue(target.waitForExistence(timeout: Self.timeout), "Move Tab to Jar doesn't list Meridian")
        target.click()

        // Checkpoint: Meridian's own count says the tab arrived. The move is written inside the
        // menu's action, so this passes as soon as the click has run it; it does not show the
        // menus have closed, since the count and the menus change in the same call. On CI the
        // click has twice run nothing at all (#118 and #130: the app did as little after it as
        // after a click that opens a submenu), and the test then failed one step later as a
        // missing chip. If that happens again it fails here, saying what the app looked like.
        guard moved(in: app, by: "Tab › Move Tab to Jar › \(Self.targetJar)", menu: move, item: target) else { return }

        // ⌘4 (Jars › Meridian) brings Meridian to the Bench: its strip, then the tab in it.
        app.typeKey(Self.targetJarKey, modifierFlags: .command)
        let meridianStrip = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "\(Self.targetJar) tabs")).firstMatch
        if !meridianStrip.waitForExistence(timeout: Self.timeout) {
            let firstStrip = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "\(Self.firstJar) tabs")).firstMatch
            XCTFail("""
                ⌘\(Self.targetJarKey) didn't bring \(Self.targetJar) to the Bench. The move itself had \
                happened: \(Self.targetJar) says \(spokenValue(of: meridian)).
                \(Self.firstJar)'s strip still in front: \(firstStrip.exists)
                tree as XCUITest sees it:
                \(app.debugDescription)
                """)
            return
        }
        XCTAssertTrue(chip(in: app, jar: Self.targetJar).waitForExistence(timeout: Self.timeout),
                      "\(Self.targetJar)'s strip is in front but doesn't have the tab after Move Tab to Jar")
        // It changed jars, so it loads again in Meridian's own profile (non-negotiable 6).
        waitForPage(in: app)

        sealAndCheck(in: app, jar: Self.targetJar)
    }

    // MARK: Experiments — TEMPORARY. Each always fails, to report what it saw; none merges.

    /// How long a menu is held open in the experiments: past two sweeps, whatever their phase.
    /// `Workbench.runSweep` sweeps about every 5 seconds; each sweep writes the tab in front
    /// (`touchActiveTab`) and reloads `tabs`, which the Tab menu reads through `pageInFront`, so
    /// the menu bar is rebuilt that often, open menu or not. Whether that closes an open menu
    /// is the question.
    static let holdPastASweep: TimeInterval = 11

    /// EXPERIMENT: Tab › Move Tab to Jar held open, with the sweep running.
    @MainActor
    func testExperimentMoveSubmenuHeldOpenPastASweep() throws {
        menuHoldExperiment(holdingSubmenu: true)
    }

    /// EXPERIMENT, the causal control: the same hold with the sweep switched off
    /// (`UITestFixture.noSweep`). If the submenu closes above and stays open here, the sweep
    /// closes it.
    @MainActor
    func testExperimentMoveSubmenuHeldOpenWithoutTheSweep() throws {
        menuHoldExperiment(holdingSubmenu: true, launchArguments: ["-NRUITestNoSweep", "YES"])
    }

    /// EXPERIMENT, the top-level control: the Tab menu itself held open, with the sweep running.
    /// Its timeline is the result; the click after it is the real test's route.
    @MainActor
    func testExperimentTabMenuHeldOpenPastASweep() throws {
        menuHoldExperiment(holdingSubmenu: false)
    }

    // MARK: Steps

    /// A fresh launch of the fixture, with its window up and its jars on the Shelf.
    @MainActor
    private func launch(_ extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        // Every argument is a "-key value" pair, so none is left standing alone: AppKit takes a
        // lone argument for a file to open, and a launch that opens a file opens no window. The
        // fixture's flag had no value at first; it then took the next key as its value and left
        // that key's "YES" alone. The app reads only that the flag is there, not its value.
        app.launchArguments = [
            "-NRUITestFixture", "YES",
            "-ApplePersistenceIgnoreState", "YES",   // no windows restored from a last run
            "-panel.visible", "NO",                  // the Panel closed, whatever this Mac remembers
        ] + extraArguments
        app.launch()
        // The app is brought to the front explicitly: a window that exists but belongs to an
        // inactive app is not always in the accessibility tree on a headless CI Mac.
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: Self.timeout) {
            // Both methods failed here on the first run, and "The main window didn't open" alone
            // cannot say why: the app may have crashed in the fixture, or opened a window the
            // query does not match, or never come to the front. `debugDescription` is the whole
            // tree as XCUITest sees it, and `state` separates "not running" from "no window".
            // The .xcresult holds this too, but reading it needs Xcode, which the session that
            // writes this test does not have.
            XCTFail("""
                The main window didn't open.
                app.state = \(app.state.rawValue) (1 notRunning, 2 runningBackground, \
                3 runningBackgroundSuspended, 4 runningForeground)
                windows.count = \(app.windows.count), dialogs = \(app.dialogs.count), \
                sheets = \(app.sheets.count), alerts = \(app.alerts.count)
                tree as XCUITest sees it:
                \(app.debugDescription)
                """)
            return app
        }
        let shelf = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Shelf")).firstMatch
        XCTAssertTrue(shelf.waitForExistence(timeout: Self.timeout), "There's no Shelf")
        for jar in [Self.firstJar, Self.targetJar] {
            let tile = shelf.descendants(matching: .any).matching(NSPredicate(format: "label == %@", jar)).firstMatch
            XCTAssertTrue(tile.waitForExistence(timeout: Self.timeout), "\(jar) isn't on the Shelf")
        }
        return app
    }

    /// Step 0 and 1: ⌘L (Bench › Open Location…) gives the address field the keyboard; the
    /// address is typed and Return opens it in the jar in front, Juniper Bakery.
    @MainActor
    private func openFixturePage(in app: XCUIApplication) {
        let field = app.descendants(matching: .any).matching(identifier: "address-field").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout), "There's no address field")
        // Its name may come through as the label or the title, depending on how AppKit hands a
        // text field's name over; VoiceOver reads either.
        XCTAssertTrue(field.label == "Address" || field.title == "Address",
                      "The address field isn't called Address (label \(field.label), title \(field.title))")
        app.typeKey("l", modifierFlags: .command)
        app.typeText(Self.pageURL)
        app.typeKey(.return, modifierFlags: [])
        // The tab knows the page's name once the page has settled: its chip says the title.
        if !chip(in: app, jar: Self.firstJar).waitForExistence(timeout: Self.timeout) {
            // "Didn't open" alone can't say which it was: the typing never reached the field,
            // the tab opened but the page never gave its title, or it opened in another jar's
            // strip (it did once: the fixture had Read Later in front). What the field holds and
            // the whole tree say which.
            XCTFail("""
                The page didn't open in Juniper Bakery's tabs.
                address field value = \(String(describing: field.value))
                tree as XCUITest sees it:
                \(app.debugDescription)
                """)
            return
        }
        waitForPage(in: app)
    }

    /// ⌘S, then everything Seal leaves behind, in the words VoiceOver hears: the status line,
    /// the page kept and sealed on the jar's board (the tab closed, so the board shows), and the
    /// page in Sealed (⌃⌘3) in that jar.
    @MainActor
    private func sealAndCheck(in app: XCUIApplication, jar: String) {
        app.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(statusLine(in: app, "Sealed into \(jar)").waitForExistence(timeout: Self.sealTimeout),
                      "⌘S didn't say Sealed into \(jar)")

        let kept = element(in: app, id: "kept-card", label: Self.pageTitle)
        XCTAssertTrue(kept.waitForExistence(timeout: Self.timeout), "\(jar)'s board doesn't keep the page")
        XCTAssertTrue(spokenValue(of: kept).hasPrefix("Page, sealed"),
                      "The kept page doesn't say it's sealed: \(spokenValue(of: kept))")

        app.typeKey("3", modifierFlags: [.control, .command])
        let sealed = element(in: app, id: "smart-jar-row", label: Self.pageTitle)
        XCTAssertTrue(sealed.waitForExistence(timeout: Self.timeout), "The page isn't in Sealed")
        XCTAssertTrue(spokenValue(of: sealed).contains("in \(jar)"),
                      "Sealed doesn't say the page is in \(jar): \(spokenValue(of: sealed))")
    }

    /// Waits for Meridian's count to say the tab arrived after `step`, a menu click that should
    /// have moved it. If it never does, fails saying where the tab is and whether the menu is
    /// still on screen, with the whole tree, and returns false.
    @MainActor
    private func moved(in app: XCUIApplication, by step: String, menu: XCUIElement, item: XCUIElement) -> Bool {
        let meridian = jarTile(in: app, named: Self.targetJar)
        if waitForValue(of: meridian, toContain: "1 tab") { return true }
        // `exists` first: reading any other attribute of an element that has gone fails the
        // test there, before this message is recorded. Not `isHittable`: XCTest can fail the test
        // inside it even for an element that exists. A closed menu's items stay in the tree with
        // no size, so the frame says whether the menu is still on screen.
        let menuState = menu.exists ? "enabled \(menu.isEnabled), frame \(menu.frame)" : "gone from the tree"
        let itemState = item.exists ? "frame \(item.frame)" : "gone from the tree"
        XCTFail("""
            \(step) didn't move the tab: \(Self.targetJar) says \(spokenValue(of: meridian)).
            \(Self.firstJar) says \(spokenValue(of: jarTile(in: app, named: Self.firstJar))); \
            the tab still in its strip: \(chip(in: app, jar: Self.firstJar).exists)
            Move Tab to Jar: \(menuState); \(Self.targetJar) in it: \(itemState)
            tree as XCUITest sees it:
            \(app.debugDescription)
            """)
        return false
    }

    /// The experiments' one route: the real test's menu steps, with Tab, or Tab › Move Tab to
    /// Jar, held open for `holdPastASweep` while its item's frame is watched; then the click on
    /// Meridian. The hold is not a wait for anything: it is the thing under test, a person
    /// reading the menu before choosing. Ends in a failure that reports what it saw, whatever
    /// it saw.
    @MainActor
    private func menuHoldExperiment(holdingSubmenu: Bool, launchArguments extra: [String] = []) {
        // A click XCUITest can't make must not end the experiment before its report.
        continueAfterFailure = true
        let app = launch(extra)
        openFixturePage(in: app)
        let meridian = jarTile(in: app, named: Self.targetJar)

        let tabMenu = app.menuBars.menuBarItems["Tab"]
        XCTAssertTrue(tabMenu.waitForExistence(timeout: Self.timeout), "There's no Tab menu")
        tabMenu.click()
        let move = tabMenu.menuItems["Move Tab to Jar"]
        XCTAssertTrue(move.waitForExistence(timeout: Self.timeout), "The Tab menu has no Move Tab to Jar")
        let target = move.menuItems[Self.targetJar]
        let timeline: [String]
        if holdingSubmenu {
            move.click()
            XCTAssertTrue(target.waitForExistence(timeout: Self.timeout), "Move Tab to Jar doesn't list Meridian")
            timeline = watch(target, for: Self.holdPastASweep)
        } else {
            timeline = watch(move, for: Self.holdPastASweep)
            move.click()
            XCTAssertTrue(target.waitForExistence(timeout: Self.timeout), "Move Tab to Jar doesn't list Meridian")
        }
        target.click()

        let didMove = waitForValue(of: meridian, toContain: "1 tab")
        XCTFail("""
            EXPERIMENT, reporting (it always fails). The result is the timeline: whether the held \
            menu closed, and when. The click after it comes second, because XCUITest opens a closed \
            submenu again before it clicks (its log then hovers Move Tab to Jar first).
            Held open: \(holdingSubmenu ? "Tab › Move Tab to Jar" : "Tab"), for \(Self.holdPastASweep) s. \
            Launch arguments added: \(extra.isEmpty ? "none" : extra.joined(separator: " ")).
            Timeline of \(holdingSubmenu ? "the Meridian item" : "the Move Tab to Jar item"):
            \(timeline.joined(separator: "\n"))
            The click after the hold moved the tab: \(didMove). \(Self.targetJar) says \(spokenValue(of: meridian)).
            """)
    }

    /// Reads `element`'s frame about every half second for `duration` and notes each change,
    /// timed from the start. A closed menu's items stay in the tree with no size.
    @MainActor
    private func watch(_ element: XCUIElement, for duration: TimeInterval) -> [String] {
        let start = Date()
        var lines: [String] = []
        var last = ""
        while Date().timeIntervalSince(start) < duration {
            let state: String
            if !element.exists {
                state = "gone from the tree"
            } else {
                let frame = element.frame
                state = frame.size.width > 0 && frame.size.height > 0 ? "open at \(frame)" : "closed (no size)"
            }
            if state != last {
                lines.append(String(format: "+%.1f s: ", Date().timeIntervalSince(start)) + state)
                last = state
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return lines
    }

    // MARK: Finding things

    /// An element by its identifier and the name VoiceOver reads.
    @MainActor
    private func element(in app: XCUIApplication, id: String, label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id)
            .matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// The page's tab chip, inside the strip VoiceOver enters as "<jar> tabs".
    @MainActor
    private func chip(in app: XCUIApplication, jar: String) -> XCUIElement {
        let strip = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "\(jar) tabs")).firstMatch
        return strip.descendants(matching: .any).matching(identifier: "tab-chip")
            .matching(NSPredicate(format: "label == %@", Self.pageTitle)).firstMatch
    }

    /// The address field's status line: shown for 2.5 seconds and said by VoiceOver. A static
    /// text carries its words as its value; the predicate takes either.
    @MainActor
    private func statusLine(in app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "fill-status")
            .matching(NSPredicate(format: "label == %@ OR value == %@", text, text)).firstMatch
    }

    /// Waits for a line only the fixture page has, so the page is in the web view, not just
    /// asked for.
    @MainActor
    private func waitForPage(in app: XCUIApplication) {
        let marker = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR value == %@", Self.pageMarker, Self.pageMarker)).firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: Self.timeout), "The fixture page didn't load")
    }

    /// What VoiceOver says after an element's name.
    @MainActor
    private func spokenValue(of element: XCUIElement) -> String {
        element.value as? String ?? ""
    }

    /// A jar's tile on the Shelf, by the name VoiceOver reads. The same as RearrangingUITests':
    /// each UI test file carries its own steps so one can't break the other.
    @MainActor
    private func jarTile(in app: XCUIApplication, named jar: String) -> XCUIElement {
        let shelf = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Shelf")).firstMatch
        return shelf.descendants(matching: .any).matching(NSPredicate(format: "label == %@", jar)).firstMatch
    }

    /// Waits for a value to settle, since a move is written and then read back by the Shelf.
    @MainActor
    private func waitForValue(of element: XCUIElement, toContain text: String) -> Bool {
        let matches = NSPredicate(format: "value CONTAINS %@", text)
        let settled = XCTNSPredicateExpectation(predicate: matches, object: element)
        return XCTWaiter().wait(for: [settled], timeout: Self.timeout) == .completed
    }
}
