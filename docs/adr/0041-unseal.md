# ADR 0041 — Unseal: a sealed page can leave its jar, and stops counting as proof

**Status:** proposed · **Date:** 2026-12-07 · **PR:** feat(seal): Unseal sends a sealed page to Brine

Ryan, Dec 7: "When you unseal them they don't go to brine. They stay stuck." Then: "if the jars been unsealed then sealed again, they are no longer tamper-proof … It's evidence. It's proof. Timestamped."

## What was true

Nothing in the native app could unseal. `Item.seal` is the one-way move (`Sources/Pantry/Behaviors/Item+Behavior.swift`), no code sets a sealed item back, and the diagram has no such transition. Open Live Page opens a new tab beside the sealed card and leaves the card where it is, so a sealed page sat on its jar's board for good. The retired Tauri app could reopen a sealed tab (`211469d`); the Swift rebuild never carried it over.

## Decision

**Unseal** takes a sealed page out of its jar and into Brine.

- The item goes from `sealed` to `brined`, with no jar. Brine is still the query `jar == nil && state == brined` (non-negotiable 2).
- **Nothing about the seal is rewritten** (non-negotiable 3): the `.webarchive`, `body`, `sealedAt`, fingerprint and timestamp stay exactly as they were. The saved copy stays on disk.
- `meta` gains `unsealedAt`, and `originJar` (the key a sunk tab already uses), so Brine says "Unsealed …" and Restore reopens the page in the jar it left.
- **An unsealed page no longer counts as proof.** It leaves Sealed and Reseal's history, the Panel's Proof section and Export Proof turn it away, and the fingerprint and timestamp workers skip it. The Panel shows both dates: when it was sealed, and when it was unsealed.
- **Sealing it again makes a new seal**, with its own copy and the date it is sealed (`PantryStore.sealPage`, Reseal). The old seal is never stamped again, so a resealed page can never pass for the original.
- **It asks first.** "Unseal this page?" names the page and says it stops counting as proof. Unseal can't be undone.

## Where it is

| Route | Where |
|---|---|
| Right-click a sealed card on a jar's board: Open Live Page, Unseal… | `Sources/Bench/JarBoard.swift` |
| Right-click a row in Sealed: the same | `Sources/Bench/BrineView.swift` |
| Bench › Unseal…, on the saved copy in front: the keyboard's route (ADR 0036) | `Sources/App/NetRelishApp.swift` |
| VoiceOver: Unseal on a sealed card and a Sealed row | the same views |
| The question | `ContentView`'s confirmation dialog, `Workbench.unsealRequest` |
| The write | `PantryStore.unseal(_:itemId:now:)` |

## What this needs later

- **The diagram.** Unseal is hand-written store behavior, like Capture's write, and needs no new field (`state`, `jarId` and `meta` exist). Proposed for the next System Designer round, beside ADR 0030's canning fields: an `unseal` method and `onUnsealed` event on `Item`.
- **Canning locks Unseal out** (ADR 0030). Ryan, Dec 7: a tamper-proof option "where they can't be sealed again". A canned jar gives nothing up, so its pages can't be unsealed. Whether a canned jar can ever be opened again (ADR 0030 proposed yes, with Touch ID, logged) is Ryan's call when canning is built.

## Rule check

- **NN1:** no new table or kind.
- **NN2:** Brine stays a query; an unsealed page meets it.
- **NN3:** the snapshot, `body` and `sealedAt` are untouched. Seal keeps its one meaning; Unseal never re-stamps a seal.
- **NN4:** intelligence still reads sealed snapshots only; an unsealed page is no longer summarized.
- **NN5:** no network call.
