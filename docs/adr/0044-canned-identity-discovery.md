# ADR 0044 — Discover canned identities independently of SQLite

**Status:** proposed · **Builds:** ADR 0043

Enumerate existing `pin:` Keychain accounts and `.can` records, not just database rows; this also covers pre-existing pins without a database-led migration. Check their union with database identities and keep missing identities in the results.

A missing canned identity locks all jars and shows a persistent warning on every board until the identity is restored: SQLite alone cannot distinguish a rekeyed jar from a new one, even by page IDs. Inventory errors also fail closed. Store seal/unseal operations independently reconcile records for callers without a Workbench; proof export rechecks the full inventory rather than trusting a replacement ID.

No model, schema, pin format, signing format, network access, or brand styling changes. The conservative Pantry-wide lock is intentional; silently accepting a replacement would repeat the bypass.

**Follow-up (Dec 20, 2026, from the review of #140):** store seal, unseal and canning reconcile both inventories, records and Keychain pins, so deleting a record never unlocks a jar its pin still names; callers pass the pins in. A jar held only because a canned jar is missing is refused as the whole Pantry being locked (`CanningError.pantryLocked`, `ProofError.pantryLocked`, the board's own sentence), never as "canned". The Bench keeps the inventory it last read and reconciles Pantry changes against it without asking the Keychain; launch, the asynchronous check and canning read it, and the store's writes always read it fresh. Proof export's recheck runs off the main thread.
