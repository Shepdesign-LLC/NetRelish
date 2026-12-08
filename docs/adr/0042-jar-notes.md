# ADR 0042 — Jar notes: markdown notes kept in a jar, on a sealed page, outside the seal

**Status:** proposed · **Date:** 2026-12-08 · **PR:** feat(notes): jar notes, in markdown, on a sealed page and outside its seal

Ryan, Dec 7: "there is no place to create notes and save them", and "We need a cool note/markdown area and we can attach them to sealed jars". Dec 8: "lets do it".

## What was true

`ItemKind` has had `note` since the first diagram, and the board's cards and VoiceOver already had words for one ("Note, added yesterday"). Nothing in the app could make one: every item came from a page, a share, a drop or a Shortcut.

## Decision

A **jar note** is an `Item` of kind `note`, written in NetRelish, in markdown.

- **It lives in a jar.** `state` is `jarred` and `jarId` is the jar, the way a Recipe's Move to Jar keeps an item. So it shows on the jar's board, counts in what the jar keeps, and never meets Brine's query (non-negotiable 2). Today and ⌘K find it like anything else; the text is `body`, so full-text search covers it.
- **Its first line names it.** `title` is the first line without its markdown marks, `excerpt` the lines after, for the card. "Untitled note" before there are words.
- **On a sealed page, it only says so, in its own `meta`** (`attachedTo`, the page's id). The page is never written to: not its `meta`, not its `updatedAt`, nothing. So a note written later can never pass for part of the seal, and the saved copy, fingerprint and timestamp mean exactly what they meant (non-negotiable 3). Ryan's "attach them to sealed jars", kept outside the record.
- **It goes in the page's jar.** A note on a page in Meridian is kept in Meridian, beside it. Unsealing the page leaves the note where it is, still naming the page.
- **Delete is for good, and asks first.** A note isn't a page, so it doesn't sink: there's no live page to restore it to. Only notes delete, and never a sealed one (a Recipe's Seal step can seal any item; a sealed note stays as it was sealed, and no longer opens in the editor).
- **The editor** is a sheet: Write (the markdown, in the mono face) and Preview (headings, lists, to-dos, quotes, code and rules; bold, italics, code and links inline). A new note opens in Write, an old one in Preview. ⌘Return saves, Esc cancels, and a failed save keeps the sheet open so nothing typed is lost. Links in Preview open the way any link outside a page does.

## Where it is

| Route | Where |
|---|---|
| A jar's board: New Note, beside Edit Jar… and New Tab | `Sources/Bench/JarBoard.swift` |
| Right-click a sealed card: Add Note… (beside Open Live Page and Unseal…) | `Sources/Bench/JarBoard.swift` |
| Right-click a row in Sealed: the same | `Sources/Bench/BrineView.swift` |
| Right-click a note's card: Edit Note…, Open Page, Delete Note… | `Sources/Bench/JarBoard.swift` |
| The Panel, on a sealed page's saved copy: Notes, each opening, and Add Note… | `Sources/Bench/BenchView.swift` |
| Bench › Add Note to This Page… on a sealed copy, else New Note… (⌥⌘N): the keyboard's route (ADR 0036) | `Sources/App/NetRelishApp.swift` |
| VoiceOver: Add Note on sealed cards and rows; Open Page and Delete Note on a note | the same views |
| The editor, and the Delete question | `NoteSheet` in `JarBoard.swift`; `ContentView` |
| The writes | `PantryStore.addNote`, `updateNote`, `deleteNote`, `notes(attachedTo:)` |

A card says what it carries: a note on a page in the same jar reads "On Invoice terms", and a page with notes reads "· 2 notes".

## What this needs later

- **The diagram.** Notes need no new field (`kind`, `body`, `jarId` and `meta` exist). Proposed for the next System Designer round: a `typed` value for `CaptureSource`. Until then a note says `browse`, the source of anything made in the app's own window; the Panel never shows a note's source.
- **Canning (ADR 0030).** A canned jar takes nothing new into its record. Notes are outside every record already, so adding one to a canned jar's page stays allowed, and the canned record won't list it.
- **The cabinet.** Ryan's Dec 7 idea of a cabinet for notes, documents and snippets from sealed jars builds on this: same kind, same store calls, a place of its own on the Shelf.

## Rule check

- **NN1:** one Item table; a note is a `kind`, as the diagram always said.
- **NN2:** Brine stays a query; a note is `jarred` in a jar, so it never meets it.
- **NN3:** a sealed page is never written to by a note. Seal keeps its one meaning.
- **NN4:** intelligence reads sealed snapshots only; notes aren't summarized or fingerprinted.
- **NN5:** no network call. Preview opens a link only when you click it.
- **NN6:** a note is kept in one jar, like everything else.
