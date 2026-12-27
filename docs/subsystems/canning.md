---
title: Canning — a jar's signed record, its lock, and the check
type: subsystem
created: 2026-12-23
updated: 2026-12-27
sources:
  - code: Sources/Pantry/Provenance/Canning.swift
  - code: Sources/Pantry/Store/PantryStore.swift
  - code: Sources/Pantry/Intents/ShortcutError.swift
  - code: Sources/Vault/CanningKey.swift
  - code: Sources/App/Workbench.swift
  - code: Sources/App/NetRelishApp.swift
  - code: Sources/Bench/JarBoard.swift
  - code: Sources/Shelf/ShelfView.swift
  - code: Tests/PantryTests/PantryTests.swift
  - code: Tests/NetRelishTests/Seal/SealTests.swift
verified_at: a1b5030
---

# Canning

Can This Jar signs a record of every page sealed in a jar and locks the jar for good. Unseal
takes one sealed page back out to Brine, and it stops counting as proof. What was decided,
and why the claim is tamper-evident and not tamper-proof, is in three ADRs:
`docs/adr/0041-unseal.md`, `docs/adr/0043-canning.md` and
`docs/adr/0044-canned-identity-discovery.md`. This page is how it is put together. The
menus and the Shelf's VoiceOver action follow [Rearranging](rearranging.md) and [Accessibility](accessibility.md).

## Where things are

| Piece | Where | What it does |
|---|---|---|
| The record and its folder | `CanShelf` (`Sources/Pantry/Provenance/Canning.swift:262`) | `Cans/<jar id>.can` beside the saved copies. Written once, never replaced, then marked read-only (`lock`, `:316`) |
| The trusted identities | `canInventory(pins:)` (`Sources/Pantry/Provenance/Canning.swift:403`) | Every kept record plus every Keychain pin, read apart from the database (ADR 0044) |
| Which jars lock | `lockedJarIds(known:current:)` (`Sources/Pantry/Provenance/Canning.swift:410`) | The canned jars. Every jar when one canned jar is missing from the database |
| The store's refusal | `requireUncanned` (`Sources/Pantry/Provenance/Canning.swift:452`) | Seal, unseal and canning refuse a locked jar inside the store, with or without a Workbench |
| Building and signing | `canRecord` and `can` (`Sources/Pantry/Provenance/Canning.swift:473`, `:503`) | Each page's saved copy is fingerprinted again from disk; a missing or changed copy stops canning |
| The check | `checkCan` (`Sources/Pantry/Provenance/Canning.swift:525`) | The record against its signature and pin, and every page in the jar against the record |
| The key | `MacCanSigner` (`Sources/Vault/CanningKey.swift:20`) | The Secure Enclave where the app can make a key there, else a P-256 key in the login Keychain behind Touch ID or the password |
| The pins | `KeychainCanPins` (`Sources/Vault/CanningKey.swift:77`) | One Keychain item per canned jar, account `pin:<jar id>` |
| Unseal | `PantryStore.unseal` (`Sources/Pantry/Store/PantryStore.swift:209`) | Sealed to brined, no jar, `meta.unsealedAt`; the seal itself is never rewritten (non-negotiable 3) |
| The Bench's side | `// MARK: Canning` (`Sources/App/Workbench.swift:1963`) | `refreshCanned` (`:2029`), `canJar` (`:2080`), `checkCans()` (`:2154`) |
| Export Proof's recheck | `proofItemForExport` (`Sources/App/Workbench.swift:495`) | Rereads the item and checks every canned jar before a proof file is written |
| The words | `CanText` (`Sources/Bench/JarBoard.swift:864`), `ShortcutError` (`Sources/Pantry/Intents/ShortcutError.swift:14`) | What the board, the Panel and Shortcuts say |
| The routes in | Jars › Can This Jar… (`Sources/App/NetRelishApp.swift:155`), Bench › Unseal… (`:179`), the jar's menu and VoiceOver action (`Sources/Shelf/ShelfView.swift:250`, `:205`) | Each asks first: neither can be undone |

## Traps

> ⚠️ **Deleting a record never unlocks a jar while its pin still names it.** The inventory
> is the union of the `.can` files and the Keychain pins (`canInventory`), and the store's
> seal, unseal and canning reconcile both. A check that reads only the database, or only
> the folder, reopens the bypass ADR 0044 closed.

> ⚠️ **When the inventory can't be read, every jar locks.** `canVerificationFailed`
> (`Sources/App/Workbench.swift:2175`) keeps the warning up and adds every jar to the locked
> set until a later check succeeds. An unreadable Keychain is not proof that nothing was
> canned, so never fail open here.

> ⚠️ **A missing canned jar locks the whole Pantry, and that is not "canned".** When a
> trusted identity has no row in the database, SQLite can't tell a rekeyed jar from a new
> one, so every jar locks. The refusal names the Pantry (`ShortcutError.pantryLocked`,
> `ProofError.pantryLocked`, `refusalLine(for:)` at `Sources/App/Workbench.swift:2015`),
> never the jar as canned. Use the refusal helpers; don't pick the sentence yourself.

> ⚠️ **The check reads every saved copy, so it stays off the main thread.** `checkCans()`
> and Export Proof's recheck run in a detached task and read the inventory once in it.
> `refreshCanned` runs on every Pantry change and must not read the Keychain or the Cans
> folder after the first time: it reconciles against the inventory last read.

> ⚠️ **The inventory only grows.** Canning can't be undone, so `checkCans()` unions what it
> read with what the Bench already held. Replacing it would forget a jar canned while the
> check ran.

> ⚠️ **Notes are not part of the record.** Jar notes (ADR 0042) can still be added to a
> canned jar's pages; they were never sealed, and `checkCan` doesn't look at them. A change
> that writes anything else into a canned jar has to go through `requireUncanned`.

## Tests

`CanningTests` and `UnsealTests` (`Tests/PantryTests/PantryTests.swift`) cover the store:
the record, the pins, tampering of each kind in ADR 0043's table, and the Pantry-wide lock.
`CanningBenchTests` (`Tests/NetRelishTests/Seal/SealTests.swift`) covers the Bench: a canned
jar keeps no tabs, and what it says.
