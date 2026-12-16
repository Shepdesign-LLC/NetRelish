// JarBoard.swift — a jar's board on the Bench (manifest v2.1 §8, ADR 0035): on the canvas,
// the jar drawn large (it shows the jar's level; there is no fill bar) with its name and what's
// in it, its open tabs as tiles, and what the jar keeps as cards. Clicking a jar on the Shelf,
// the jar's chip in the address row, or the mark opens it. Everything here is a query over
// what the jar already holds; the board moves nothing but what you move from it (a tile dragged
// onto a jar, or VoiceOver's Move to, which does the same). Hand-written.

import Pantry
import SwiftUI

struct JarBoard: View {
    let jar: Jar
    @Bindable var workbench: Workbench

    private let columns = [GridItem(.adaptive(minimum: 252), spacing: NRSpace.sp3, alignment: .top)]
    private var paint: JarPaint { jar.paint }
    private var tabs: [Tab] { workbench.tabs }
    private var kept: [Item] { workbench.jarItems }
    /// New Tab has the keyboard: it wears the app's ring, not the system's.
    @FocusState private var newTabFocused: Bool

    /// "3 tabs · 12 kept", for the board's header and the Panel.
    static func summary(tabs: Int, kept: Int) -> String {
        metaParts(tabs: tabs, kept: kept, shelfLifeDays: nil).joined(separator: " · ")
    }

    /// The pieces of the header's line: the tabs, what's kept, and, with a shelf life, how
    /// the tabs sink. Drawn with dots between them, spoken with commas, so the two can't drift.
    static func metaParts(tabs: Int, kept: Int, shelfLifeDays: Double?) -> [String] {
        var parts = ["\(tabs) \(tabs == 1 ? "tab" : "tabs")", "\(kept) kept"]
        if let days = shelfLifeDays, days > 0 { parts.append(sinkLine(days: days)) }
        return parts
    }

    /// The header's line as VoiceOver reads it: "3 tabs, 12 kept, tabs sink after 7 idle days".
    static func spokenMeta(tabs: Int, kept: Int, shelfLifeDays: Double?) -> String {
        metaParts(tabs: tabs, kept: kept, shelfLifeDays: shelfLifeDays).joined(separator: ", ")
    }

    /// "tabs sink after 7 idle days", after the summary on the board's header. The shelf life
    /// in the Panel's words (PanelText.days), with "idle" before its unit.
    static func sinkLine(days: Double) -> String {
        let span = PanelText.days(days)
        let parts = span.split(separator: " ", maxSplits: 1)
        guard parts.count == 2 else { return "tabs sink after \(span) idle" }
        return "tabs sink after \(parts[0]) idle \(parts[1])"
    }

    private var meta: String {
        Self.metaParts(tabs: tabs.count, kept: kept.count, shelfLifeDays: jar.shelfLifeDays).joined(separator: " · ")
    }

    /// Canned (ADR 0043): locked for good, so it takes no tabs and gives up no page.
    private var canned: Bool { workbench.isCanned(jar.id) }

    var body: some View {
        if tabs.isEmpty && kept.isEmpty {
            // Nothing to show but the ways in: the header keeps its buttons (Edit Jar…, New
            // Note and New Tab), and the cog says the jar is empty.
            VStack(spacing: 0) {
                header
                    .padding(.top, 34)
                    .padding(.horizontal, 44)
                EmptyBench(message: "Nothing in here yet.")
            }
            .background(NRColor.canvas)
        } else {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if !tabs.isEmpty {
                        section("Open tabs", count: tabs.count) {
                            ForEach(tabs) { tab in
                                TabTile(tab: tab, glyph: workbench.glyph(of: tab), paint: paint) { workbench.activateTab(tab) }
                                    .contextMenu {
                                        Button(tab.isPinned ? "Unpin" : "Pin") { workbench.togglePin(tab) }
                                        Button("Copy Link") { workbench.copyLink(of: tab) }.disabled(tab.url?.isEmpty != false)
                                        Divider()
                                        Button("Close") { workbench.closeTab(tab) }
                                    }
                                    .draggable(DragPayload.tab(tab.id).string)
                                    // The menu and the drag, for VoiceOver: the same names as the
                                    // menu, and Move to a jar for the drag onto one, said aloud.
                                    .accessibilityAction(named: Text(tab.isPinned ? "Unpin" : "Pin")) {
                                        let line = Self.pinLine(wasPinned: tab.isPinned)
                                        workbench.togglePin(tab)
                                        NRAnnounce.post(line)
                                    }
                                    .accessibilityAction(named: Text("Close")) {
                                        let line = Self.closedLine(name: TabTile.spokenTitle(of: tab))
                                        workbench.closeTab(tab)
                                        NRAnnounce.post(line)
                                    }
                                    .accessibilityActions {
                                        if tab.url?.isEmpty == false {
                                            Button("Copy Link") {
                                                workbench.copyLink(of: tab)
                                                NRAnnounce.post(Self.copiedLine)
                                            }
                                        }
                                        ForEach(workbench.jars.filter { $0.id != tab.jarId }) { other in
                                            Button("Move to \(other.name)") { move(tab, to: other) }
                                        }
                                    }
                            }
                        }
                    }
                    if !kept.isEmpty {
                        section("Kept", count: kept.count) {
                            let noteCounts = workbench.noteCounts
                            ForEach(kept) { item in
                                let page = attachedPage(of: item)
                                KeptCard(item: item, paint: paint,
                                         pageTitle: page.map(KeptCard.displayTitle),
                                         noteCount: noteCounts[item.id] ?? 0) { workbench.open(item) }
                                    // A sealed card's right-click menu: the live page, a note
                                    // on it (ADR 0042), and Unseal, which asks first (ADR 0041).
                                    // From the keyboard, open the card and use the Bench menu.
                                    // A note's menu: open it, or delete it, which asks first;
                                    // the editor has Delete Note… for the keyboard.
                                    // A canned jar's pages can't be unsealed (ADR 0043).
                                    .contextMenu {
                                        if item.state == .sealed {
                                            if item.url != nil {
                                                Button("Open Live Page") { workbench.openLivePage(item) }
                                            }
                                            Button("Add Note…") { workbench.newNote(on: item) }
                                            if !canned {
                                                Divider()
                                                Button("Unseal…") { workbench.requestUnseal(item) }
                                            }
                                        } else if item.kind == .note {
                                            Button("Edit Note…") { workbench.editNote(item) }
                                            if let page {
                                                Button("Open Page") { workbench.open(page) }
                                            }
                                            Divider()
                                            Button("Delete Note…") { workbench.requestDeleteNote(item) }
                                        }
                                    }
                                    // A sealed card opens its saved copy; the live page is one
                                    // action away, under the name ⌘K gives it, and so are a
                                    // note and Unseal. A note card opens the note; Delete is
                                    // one action away.
                                    .accessibilityActions {
                                        if item.state == .sealed && item.url != nil {
                                            Button("Open Live Page") { workbench.openLivePage(item) }
                                        }
                                        if item.state == .sealed {
                                            Button("Add Note") { workbench.newNote(on: item) }
                                            if !canned {
                                                Button("Unseal") { workbench.requestUnseal(item) }
                                            }
                                        } else if item.kind == .note {
                                            if let page {
                                                Button("Open Page") { workbench.open(page) }
                                            }
                                            Button("Delete Note") { workbench.requestDeleteNote(item) }
                                        }
                                    }
                            }
                        }
                    }
                }
                .padding(EdgeInsets(top: 34, leading: 44, bottom: 40, trailing: 44))
                .frame(maxWidth: 1120, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(NRColor.canvas)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 18) {
            NRFilledJar(paint: paint, fill: workbench.fill(of: jar), size: 46, isActive: true)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(jar.name)
                    .font(NRType.font(NRType.fs2xl, weight: .semibold)).tracking(-0.4)
                    .foregroundStyle(NRColor.fg).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(meta)
                    .font(NRType.font(NRType.fsSm, weight: .medium)).monospacedDigit()
                    .foregroundStyle(NRColor.fg3).lineLimit(1)
                    // Commas to the ear, so the dots between the parts aren't read out.
                    .accessibilityLabel(Self.spokenMeta(tabs: tabs.count, kept: kept.count, shelfLifeDays: jar.shelfLifeDays))
                if let line = CanText.boardLine(canned: canned, check: workbench.canChecks[jar.id]) {
                    Text(line.text)
                        .font(NRType.font(NRType.fsSm, weight: .medium))
                        .foregroundStyle(line.broken ? NRColor.danger : NRColor.fg2)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 2)
            Spacer(minLength: NRSpace.sp4)
            HStack(spacing: NRSpace.sp2) {
                Button("Edit Jar…") { workbench.requestEditActiveJar() }.buttonStyle(.nrSecondary).nrFocusRing()
                // A note kept in this jar, written here (ADR 0042).
                Button("New Note") { workbench.newNote(inJar: jar.id) }.buttonStyle(.nrSecondary).nrFocusRing()
                Button { workbench.newTab(in: jar.id) } label: {
                    Label("New Tab", systemImage: "plus")
                }
                .buttonStyle(JarButtonStyle(paint: paint))
                .disabled(canned)
                // The ring is ours, in --nr-focus and the button's shape, not the system's.
                .focusEffectDisabled()
                .focused($newTabFocused)
                .overlay { if newTabFocused { NRFocusRing(cornerRadius: 8) } }
            }
            .padding(.top, 6)
        }
        // A canned jar is checked again each time its board shows (ADR 0043).
        .task(id: "\(jar.id)|\(canned)") {
            if canned || workbench.canChecks[jar.id] != nil { await workbench.checkCans() }
        }
    }

    private func section<Content: View>(_ title: String, count: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: NRSpace.sp3) {
            HStack(alignment: .firstTextBaseline, spacing: NRSpace.sp2) {
                Text(title.uppercased())
                Text("\(count)").monospacedDigit()
            }
            .font(NRType.font(NRType.fsXs, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(NRColor.fg3)
            // "Open tabs, 3, heading": the name in its own case (short capitals can be read
            // letter by letter), then the count.
            .accessibilityElement(children: .combine)
            .accessibilityLabel(title)
            .accessibilityValue(String(count))
            .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, alignment: .leading, spacing: NRSpace.sp3) { content() }
        }
        .padding(.top, 32)
    }

    /// The page a note on the board is on, when that page is kept in this jar too.
    private func attachedPage(of item: Item) -> Item? {
        guard item.kind == .note, let pageId = item.attachedTo else { return nil }
        return kept.first { $0.id == pageId }
    }

    // MARK: VoiceOver

    /// Moves a tile's tab into another jar: the same work as dragging it onto that jar on the
    /// Shelf, the fill included (every way into a jar plays it, once, after the write).
    private func move(_ tab: Tab, to other: Jar) {
        workbench.moveTab(tab, toJar: other.id)
        workbench.fillJar(other.id)
        NRAnnounce.post(Self.movedLine(jarName: other.name), priority: .high)
    }

    /// After Move to a jar from VoiceOver: the Shelf's words for a tab dropped on a jar.
    static func movedLine(jarName: String) -> String { JarTile.movedLine(jarName: jarName) }

    /// After Pin or Unpin from VoiceOver: what the tab is now.
    static func pinLine(wasPinned: Bool) -> String { wasPinned ? "Unpinned" : "Pinned" }

    /// After Close from VoiceOver, in the tab strip's words: "Closed Juniper Bakery".
    static func closedLine(name: String) -> String { "Closed \(name)" }

    /// After Copy Link from VoiceOver.
    static let copiedLine = "Link copied"
}

/// The board's one filled button, in the jar's own color (manifest v2.1 jar-color list): 28pt,
/// r8, the jar's 500 step, its 300 step under the pointer. Relish only for a Relish jar.
struct JarButtonStyle: ButtonStyle {
    let paint: JarPaint

    func makeBody(configuration: Configuration) -> some View {
        JarButtonBody(configuration: configuration, paint: paint)
    }

    private struct JarButtonBody: View {
        let configuration: Configuration
        let paint: JarPaint
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(NRType.font(NRType.fsMd, weight: .semibold))
                // The ink follows the step shown: a face that takes white can hover to a light
                // edge300 that needs black.
                .foregroundStyle(hovering && isEnabled ? paint.edgeInk : paint.ink)
                .padding(.horizontal, NRSpace.sp3)
                .frame(height: 28)
                .background(hovering && isEnabled ? paint.edge300 : paint.face, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8))
                .opacity(configuration.isPressed ? 0.85 : (isEnabled ? 1 : 0.4))
                .onHover { hovering = $0 }
                .animation(NRMotion.animation(duration: NRMotion.fast), value: hovering)
        }
    }
}

/// A card on the board: a float box with a hairline that takes the jar's color under the
/// pointer. With Increase Contrast the resting edge darkens to fg3, so the card keeps one.
private struct BoardCard<Content: View>: View {
    let paint: JarPaint
    var minHeight: CGFloat = 64
    /// What VoiceOver calls the card, and what it says after the name. Set by the card's
    /// owner rather than read off the drawn text, which is laid out for the eye.
    let label: String
    let value: String
    var hint: String? = nil
    let open: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false
    @FocusState private var focused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    init(paint: JarPaint, minHeight: CGFloat = 64, label: String, value: String, hint: String? = nil,
         open: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.paint = paint
        self.minHeight = minHeight
        self.label = label
        self.value = value
        self.hint = hint
        self.open = open
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .background(NRColor.float, in: RoundedRectangle(cornerRadius: NRRadius.r2))
            .overlay(RoundedRectangle(cornerRadius: NRRadius.r2)
                .strokeBorder(hovering ? paint.face : (contrast == .increased ? NRColor.fg3 : NRColor.hairline),
                              lineWidth: NRSpace.hairline))
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .onHover { hovering = $0 }
            // A tap gesture, not a Button, so a tile can still be dragged onto a jar. The
            // keyboard gets the same: focus with Tab, open with Space or Return. The ring is
            // ours, in --nr-focus and the card's shape, not the system's.
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .overlay { if focused { NRFocusRing(cornerRadius: NRRadius.r2) } }
            .onKeyPress(.space) { open(); return .handled }
            .onKeyPress(.return) { open(); return .handled }
            // One element, its words set by the owner, and the tap as its press: VoiceOver
            // can't be relied on to press a tap gesture.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityHint(hint ?? "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
            .accessibilityAction(named: Text("Open")) { open() }
            .animation(NRMotion.animation(duration: NRMotion.fast), value: hovering)
    }
}

/// One open tab on the board: its icon, title and site, and a pin mark if it's pinned.
struct TabTile: View {
    let tab: Tab
    var glyph: String? = nil
    let paint: JarPaint
    let open: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    private var title: String { (tab.title?.isEmpty == false ? tab.title : tab.url) ?? "New Tab" }
    private var host: String? { tab.url.flatMap { URL(string: $0)?.host } }

    /// What VoiceOver hears after the tab's name: "Tab, juniperbakery.example, pinned". "Tab"
    /// first, so a tile heard out of its section is never taken for a kept card.
    static func spokenValue(host: String?, isPinned: Bool) -> String {
        var parts = ["Tab"]
        if let host, !host.isEmpty { parts.append(host) }
        if isPinned { parts.append("pinned") }
        return parts.joined(separator: ", ")
    }

    static let hint = "Opens the page."

    /// What VoiceOver calls a tile: its title, else its site, never the whole address unless
    /// that's all there is, else "New Tab". What is drawn stays `title`.
    static func spokenTitle(of tab: Tab) -> String {
        if let title = tab.title, !title.isEmpty { return title }
        if let host = tab.url.flatMap({ URL(string: $0)?.host }), !host.isEmpty { return host }
        if let url = tab.url, !url.isEmpty { return url }
        return "New Tab"
    }

    var body: some View {
        BoardCard(paint: paint, label: Self.spokenTitle(of: tab),
                  value: Self.spokenValue(host: host, isPinned: tab.isPinned), hint: Self.hint, open: open) {
            HStack(spacing: 11) {
                TabIcon(tab: tab, glyph: glyph, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(NRType.font(NRType.fsMd, weight: .semibold)).foregroundStyle(NRColor.fg).lineLimit(1)
                    if let host {
                        Text(host).font(NRType.font(NRType.fsSm))
                            .foregroundStyle(contrast == .increased ? NRColor.fg2 : NRColor.fg3).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if tab.isPinned {
                    Image(systemName: "pin").font(.system(size: 11)).foregroundStyle(NRColor.fg3)
                        .help("Pinned: it never sinks").accessibilityLabel("Pinned")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 64)
        }
    }
}

/// One thing the jar keeps: what it is and when, the Sealed pill if it's sealed, its title, a
/// few lines of it, and where it came from. Opening a sealed one shows its saved copy.
struct KeptCard: View {
    let item: Item
    let paint: JarPaint
    /// For a note on a page in the same jar: that page's title (ADR 0042).
    var pageTitle: String? = nil
    /// For a page: how many notes are on it (ADR 0042).
    var noteCount: Int = 0
    let open: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    /// The secondary text: fg3, or fg2 with Increase Contrast.
    private var quiet: Color { contrast == .increased ? NRColor.fg2 : NRColor.fg3 }

    /// "2 days ago": how long since it was sealed, or since it came in.
    static func age(_ item: Item) -> String {
        let when = (item.state == .sealed ? item.sealedAt : nil) ?? item.createdAt
        return when.formatted(.relative(presentation: .named))
    }

    /// "example.com · sealed 2 days ago".
    static func detail(_ item: Item) -> String {
        [item.domain, "\(item.state == .sealed ? "sealed" : "added") \(age(item))"].compactMap { $0 }.joined(separator: " · ")
    }

    /// What the card is called: its title, else its address, else "Untitled".
    static func displayTitle(_ item: Item) -> String {
        item.title.isEmpty ? (item.url ?? "Untitled") : item.title
    }

    /// What VoiceOver hears after the title: what it is, whether it's sealed and when, and the
    /// site. "Page, sealed 2 days ago, example.com"; "Note, added yesterday". The excerpt stays
    /// on screen only, so every card is short to the ear.
    static func spokenValue(kind: ItemKind, isSealed: Bool, when: String, domain: String?) -> String {
        var parts = [kind.rawValue.capitalized, "\(isSealed ? "sealed" : "added") \(when)"]
        if let domain, !domain.isEmpty { parts.append(domain) }
        return parts.joined(separator: ", ")
    }

    /// A sealed card opens the page as it was sealed, not the live one, so it says so. A
    /// note opens in its editor.
    static func hint(_ item: Item) -> String? {
        if item.kind == .note && item.state != .sealed { return "Opens the note." }
        return item.state == .sealed && item.snapshotPath != nil ? "Opens the saved copy." : nil
    }

    /// "2 notes" on a page's card, or nil when it has none (ADR 0042).
    static func notesLine(count: Int) -> String? {
        count > 0 ? "\(count) \(count == 1 ? "note" : "notes")" : nil
    }

    /// "On Juniper Bakery" on a note's card: the page the note is on.
    static func pageLine(_ title: String) -> String { "On \(title)" }

    /// The whole value VoiceOver hears: what the card is, then the page a note is on, or
    /// how many notes a page has. "Note, added yesterday, On Juniper Bakery".
    private var spokenCardValue: String {
        var parts = [Self.spokenValue(kind: item.kind, isSealed: item.state == .sealed,
                                      when: Self.age(item), domain: item.domain)]
        if let pageTitle { parts.append(Self.pageLine(pageTitle)) }
        if let notes = Self.notesLine(count: noteCount) { parts.append(notes) }
        return parts.joined(separator: ", ")
    }

    /// "PAGE · NOV 12": the kind, and the day it was sealed or came in.
    static func provenance(_ item: Item) -> String {
        let when = (item.state == .sealed ? item.sealedAt : nil) ?? item.createdAt
        return "\(item.kind.rawValue) · \(when.formatted(.dateTime.month(.abbreviated).day()))".uppercased()
    }

    var body: some View {
        BoardCard(paint: paint, minHeight: 168, label: Self.displayTitle(item),
                  value: spokenCardValue, hint: Self.hint(item), open: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Text(Self.provenance(item))
                        .font(NRType.font(NRType.fsXs, weight: .semibold)).tracking(0.6)
                        .foregroundStyle(quiet).lineLimit(1)
                    Spacer(minLength: 0)
                    if item.state == .sealed {
                        NRSealedPill(size: .small)
                    }
                }
                .frame(height: 22)
                Text(Self.displayTitle(item))
                    .font(NRType.font(NRType.fsMd + 1, weight: .semibold))
                    .foregroundStyle(NRColor.fg)
                    .lineLimit(2)
                    .padding(.top, 10)
                if let excerpt = item.excerpt, !excerpt.isEmpty {
                    Text(excerpt)
                        .font(NRType.font(NRType.fsSm))
                        .foregroundStyle(NRColor.fg2)
                        .lineLimit(3)
                        .padding(.top, 6)
                }
            }
            // Room at the bottom for the footer, which sits on the card's bottom edge.
            .padding(EdgeInsets(top: 14, leading: 16, bottom: 14 + 16 + NRSpace.sp3, trailing: 16))
            .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
            .overlay(alignment: .bottomLeading) {
                footer
                    .frame(height: 16)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
            }
            .help(Self.detail(item))
        }
        .accessibilityIdentifier("kept-card")   // the UI test finds the card by this and its name
    }

    private var footer: some View {
        HStack(spacing: 7) {
            if let domain = item.domain, !domain.isEmpty {
                TabIcon(tab: Pantry.Tab(url: item.url), size: 14)
                Text(domain).lineLimit(1)
            } else {
                Image(systemName: "doc.text").font(.system(size: 11)).foregroundStyle(NRColor.fg2)
                    .accessibilityHidden(true)
                Text(pageTitle.map(Self.pageLine) ?? item.kind.rawValue.capitalized).lineLimit(1)
            }
            if let notes = Self.notesLine(count: noteCount) {
                Text("· \(notes)").lineLimit(1).fixedSize()
            }
        }
        .font(NRType.font(NRType.fsSm))
        .foregroundStyle(quiet)
    }
}

/// The six jar colors as a row of swatches; the jar's own is ringed.
struct JarSwatches: View {
    /// The jar's stored tint.
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: NRSpace.sp2) {
            ForEach(JarTint.presets) { preset in
                let isOn = (selected ?? JarTint.presets[0].css) == preset.css
                Button { pick(preset.css) } label: {
                    RoundedRectangle(cornerRadius: 9).fill(preset.color)
                        .frame(width: 30, height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(NRColor.fg, lineWidth: isOn ? 2 : 0))
                }
                .buttonStyle(.plain)
                .help(preset.name)
                .accessibilityLabel(preset.name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

// MARK: - Jar notes (ADR 0042)

/// A jar note's editor: markdown in Write, the note as it reads in Preview. A new note opens
/// in Write with the keyboard in it; a note that's already there opens in Preview, to read.
/// ⌘Return saves, Esc cancels. A note on a sealed page says which page, and that it stays
/// outside the seal. A link in Preview opens the way any link outside a page does.
struct NoteSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case write = "Write", preview = "Preview"
        var id: String { rawValue }
    }

    let draft: Workbench.NoteDraft
    /// The title of the sealed page the note is on, if it's on one.
    let pageTitle: String?
    /// Writes the text. False keeps the sheet open, so nothing typed is lost.
    let save: (String) -> Bool
    /// Deletes the note; nil for a new one, which has nothing to delete yet.
    let delete: (() -> Bool)?

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var mode: Mode
    @State private var failed = false
    @State private var askingDelete = false
    @FocusState private var editorFocused: Bool

    init(draft: Workbench.NoteDraft, pageTitle: String?, save: @escaping (String) -> Bool,
         delete: (() -> Bool)?) {
        self.draft = draft
        self.pageTitle = pageTitle
        self.save = save
        self.delete = delete
        _text = State(initialValue: draft.text)
        _mode = State(initialValue: draft.noteId == nil || draft.text.isEmpty ? .write : .preview)
    }

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var changed: Bool { text != draft.text }

    var body: some View {
        VStack(alignment: .leading, spacing: NRSpace.sp4) {
            HStack(alignment: .firstTextBaseline, spacing: NRSpace.sp3) {
                VStack(alignment: .leading, spacing: NRSpace.sp1) {
                    Text(draft.noteId == nil ? "New Note" : "Edit Note")
                        .font(NRType.font(NRType.fsLg, weight: .semibold)).foregroundStyle(NRColor.fg)
                        .accessibilityAddTraits(.isHeader)
                    if let pageTitle {
                        Text(NoteText.onPage(pageTitle))
                            .font(NRType.font(NRType.fsSm)).foregroundStyle(NRColor.fg2).lineLimit(1)
                    }
                }
                Spacer(minLength: NRSpace.sp3)
                Picker("Show", selection: $mode) {
                    ForEach(Mode.allCases) { option in Text(option.rawValue).tag(option) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
            }
            Group {
                switch mode {
                case .write:
                    TextEditor(text: $text)
                        .font(NRType.font(NRType.fsMd, design: NRType.fontMono))
                        .foregroundStyle(NRColor.fg)
                        .scrollContentBackground(.hidden)
                        .padding(NRSpace.sp2)
                        .focused($editorFocused)
                        .accessibilityLabel("Note")
                case .preview:
                    ScrollView(.vertical) {
                        NoteMarkdownView(text: text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(NRSpace.sp4)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NRColor.canvas, in: RoundedRectangle(cornerRadius: NRRadius.r1))
            .overlay(RoundedRectangle(cornerRadius: NRRadius.r1).strokeBorder(NRColor.hairlineSoft))
            Text(failed ? Workbench.noteSaveFailedLine : NoteText.hint)
                .font(NRType.font(NRType.fsXs))
                .foregroundStyle(failed ? NRColor.danger : NRColor.fg3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: NRSpace.sp2) {
                if delete != nil {
                    Button("Delete Note…") { askingDelete = true }.buttonStyle(.nrSecondary).nrFocusRing()
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.nrSecondary).nrFocusRing().keyboardShortcut(.cancelAction)
                // ⌘Return, not Return: Return is a new line in the note.
                Button("Save") { submit() }.buttonStyle(.nrPrimary).nrFocusRing()
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(isEmpty || (draft.noteId != nil && !changed))
            }
        }
        .padding(NRSpace.sp6)
        .frame(width: 640, height: 560)
        .background(NRColor.surface)
        .onAppear { if mode == .write { editorFocused = true } }
        .onChange(of: mode) { _, now in if now == .write { editorFocused = true } }
        .confirmationDialog(Workbench.deleteNoteTitle, isPresented: $askingDelete, titleVisibility: .visible) {
            Button(Workbench.deleteNoteButton, role: .destructive) {
                if delete?() == true { dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Workbench.deleteNoteMessage(title: Item.noteTitle(draft.text)))
        }
    }

    private func submit() {
        guard !isEmpty else { return }
        if save(text) {
            dismiss()
        } else {
            failed = true
        }
    }
}

/// A note's markdown as blocks, for Preview: headings, paragraphs, lists, to-dos, quotes,
/// code and rules. Inline marks (bold, italics, code, links) are left to `AttributedString`.
/// Hand-rolled because SwiftUI's `Text` draws only inline markdown.
enum NoteMarkdown {
    enum Block: Equatable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bullet(String)
        case numbered(marker: String, text: String)
        case task(done: Bool, text: String)
        case quote(String)
        case code(String)
        case rule
    }

    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var code: [String]?

        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: " ")))
                paragraph = []
            }
        }

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if var lines = code {
                if line.hasPrefix("```") {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    lines.append(raw)
                    code = lines
                }
                continue
            }
            if line.hasPrefix("```") { flush(); code = []; continue }
            if line.isEmpty { flush(); continue }
            if let found = lineBlock(line) {
                flush()
                blocks.append(found)
            } else {
                paragraph.append(line)
            }
        }
        flush()
        if let code { blocks.append(.code(code.joined(separator: "\n"))) }   // a fence never closed
        return blocks
    }

    /// The block one line starts, or nil for a line of a paragraph.
    private static func lineBlock(_ line: String) -> Block? {
        if line.count >= 3, let first = line.first, "-*_".contains(first), line.allSatisfy({ $0 == first }) {
            return .rule
        }
        let hashes = line.prefix { $0 == "#" }.count
        if (1...6).contains(hashes), line.dropFirst(hashes).first == " " {
            return .heading(level: hashes, text: String(line.dropFirst(hashes + 1)).trimmingCharacters(in: .whitespaces))
        }
        for (prefix, done) in [("- [ ] ", false), ("* [ ] ", false), ("- [x] ", true), ("- [X] ", true),
                               ("* [x] ", true), ("* [X] ", true)] where line.hasPrefix(prefix) {
            return .task(done: done, text: String(line.dropFirst(prefix.count)))
        }
        for prefix in ["- ", "* ", "+ "] where line.hasPrefix(prefix) {
            return .bullet(String(line.dropFirst(prefix.count)))
        }
        if line.hasPrefix(">") {
            return .quote(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))
        }
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count <= 3 {
            let rest = line.dropFirst(digits.count)
            if let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " {
                return .numbered(marker: "\(digits)\(mark)", text: String(rest.dropFirst(2)))
            }
        }
        return nil
    }

    /// A line's inline markdown, links and all; the plain words if it doesn't parse.
    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

/// A note as it reads: the blocks of `NoteMarkdown`, in the app's type.
struct NoteMarkdownView: View {
    let text: String

    var body: some View {
        let blocks = NoteMarkdown.blocks(text)
        VStack(alignment: .leading, spacing: NRSpace.sp2) {
            if blocks.isEmpty {
                Text(NoteText.emptyPreview).font(NRType.font(NRType.fsMd)).foregroundStyle(NRColor.fg3)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                row(block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func row(_ block: NoteMarkdown.Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(NoteMarkdown.inline(text))
                .font(NRType.font(level == 1 ? NRType.fsXl : level == 2 ? NRType.fsLg : NRType.fsMd, weight: .semibold))
                .foregroundStyle(NRColor.fg)
                .padding(.top, level == 1 ? NRSpace.sp1 : 0)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(NoteMarkdown.inline(text)).font(NRType.font(NRType.fsMd)).foregroundStyle(NRColor.fg)
        case .bullet(let text):
            marked("•", text)
        case .numbered(let marker, let text):
            marked(marker, text)
        case .task(let done, let text):
            HStack(alignment: .firstTextBaseline, spacing: NRSpace.sp2) {
                Image(systemName: done ? "checkmark.square" : "square")
                    .font(NRType.font(NRType.fsMd)).foregroundStyle(NRColor.fg2)
                    .accessibilityHidden(true)
                Text(NoteMarkdown.inline(text)).font(NRType.font(NRType.fsMd))
                    .strikethrough(done)
                    .foregroundStyle(done ? NRColor.fg2 : NRColor.fg)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(done ? "Done" : "Not done")
        case .quote(let text):
            Text(NoteMarkdown.inline(text)).font(NRType.font(NRType.fsMd)).foregroundStyle(NRColor.fg2)
                .padding(.leading, NRSpace.sp3)
                .overlay(alignment: .leading) {
                    Rectangle().fill(NRColor.hairline).frame(width: 2)
                }
        case .code(let text):
            Text(text).font(NRType.font(NRType.fsSm, design: NRType.fontMono)).foregroundStyle(NRColor.fg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(NRSpace.sp2)
                .background(NRColor.rail, in: RoundedRectangle(cornerRadius: NRRadius.r1))
        case .rule:
            Rectangle().fill(NRColor.hairlineSoft).frame(height: NRSpace.hairline)
                .padding(.vertical, NRSpace.sp1)
                .accessibilityHidden(true)
        }
    }

    private func marked(_ marker: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NRSpace.sp2) {
            Text(marker).font(NRType.font(NRType.fsMd)).monospacedDigit().foregroundStyle(NRColor.fg2)
                .accessibilityHidden(true)
            Text(NoteMarkdown.inline(text)).font(NRType.font(NRType.fsMd)).foregroundStyle(NRColor.fg)
        }
    }
}

/// The note editor's words, kept out of the views so tests can read them.
enum NoteText {
    /// Under the editor: how to write one, and where it stands.
    static let hint = "Markdown works: # heading, **bold**, - list, - [ ] to-do, `code`. Notes stay outside any seal: they never change what a page proves."
    /// Preview of a note with no words yet.
    static let emptyPreview = "Nothing written yet."

    /// Under the title, for a note on a sealed page.
    static func onPage(_ title: String) -> String { "On “\(title)”" }
}

// MARK: - Canning (ADR 0043)

/// Canning's words, kept out of the views so tests can read them.
enum CanText {
    /// "Canned Dec 8, 2026".
    static func cannedOn(_ date: Date) -> String {
        "Canned \(date.formatted(.dateTime.month(.abbreviated).day().year()))"
    }

    static let intact = "Unchanged since it was canned"
    static let broken = "This jar’s seal is broken"
    static let checking = "Checking it against its record…"

    /// What canning is, and isn't, in a line: the honest claim (ADR 0025).
    static let explainer = "Tamper-evident, not tamper-proof: anything changed in a canned jar shows here. Canning hides nothing; it doesn’t encrypt."

    /// One thing that no longer matches.
    static func problem(_ problem: CanProblem) -> String {
        switch problem {
        case .jarMissing: "A canned jar is missing from the Pantry. Jars stay locked until it’s restored."
        case .verificationUnavailable: "Canned jars couldn’t be checked. Jars stay locked until they can be checked."
        case .recordMissing: "Its signed record is gone."
        case .recordUnreadable: "Its signed record can’t be read."
        case .signatureInvalid: "Its record no longer matches its signature."
        case .pinMismatch: "Its record isn’t the one pinned in the Keychain when it was canned."
        case .pageChanged(let title): "“\(title)” has changed since it was canned."
        case .pageMissing(let title): "“\(title)” is gone."
        case .pageAdded(let title): "“\(title)” was added after canning."
        }
    }

    /// Who signed the record.
    static func signer(_ kind: CanSignerKind?) -> String {
        switch kind {
        case nil: "Signing origin not verified"
        case .secureEnclave: "This Mac’s Secure Enclave"
        case .keychain: "A key in this Mac’s Keychain"
        case .test: "A test key"
        }
    }

    /// The line under a canned jar's name on its board: when it was canned and that nothing
    /// changed, or that its seal is broken and the first thing found. Nil for a jar never canned.
    static func boardLine(canned: Bool, check: CanCheck?) -> (text: String, broken: Bool)? {
        if let check, !check.isIntact {
            // These are Pantry-wide warnings, not a claim about this board's identity.
            if let inventory = check.problems.first(where: { $0 == .jarMissing || $0 == .verificationUnavailable }) {
                return (problem(inventory), true)
            }
            let first = check.problems.first.map { " " + problem($0) } ?? ""
            let more = check.problems.count > 1 ? " And \(check.problems.count - 1) more in the Panel." : ""
            return ("\(broken).\(first)\(more)", true)
        }
        guard canned else { return nil }
        guard let record = check?.record else { return ("Canned · \(checking)", false) }
        return ("\(cannedOn(record.cannedAt)) · \(intact)", false)
    }
}
