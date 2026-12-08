# ADR 0043 — Canning: Can This Jar signs a record of its sealed pages and locks it for good

**Status:** proposed · **Date:** 2026-12-08 · **PR:** feat(canning): Can This Jar · **Builds:** ADR 0030's proposal

Ryan, Dec 7: "if the jars been unsealed then sealed again, they are no longer tamper-proof. Therefore, there should be a Tamper-proof option on right click where they can't be sealed again and explain why. It's evidence. It's proof. Timestamped." Dec 8: "lets do it". That is ADR 0030's Canning, with its first question answered: a canned jar locks, for good.

## Decision

**Can This Jar…** (right-click a jar on the Shelf, Jars › Can This Jar…, the Panel's Do something, or VoiceOver's Can This Jar) asks first, then:

1. **Builds the record**: the jar's id and name, the time, and every page sealed in it with a saved copy, in the order they were sealed: id, title, address, seal date, and the SHA-256 of the saved copy read from disk now. A copy that's gone, or that no longer matches the fingerprint taken when it was sealed, stops canning: a broken page can't be vouched for.
2. **Signs it** with this Mac's key, off the main thread. The Mac asks for Touch ID or its password first. A Cancel there leaves the jar exactly as it was.
3. **Sinks the jar's open tabs into Brine**, as the sweep does. A canned jar keeps no tabs.
4. **Keeps the record** as `Cans/<jar id>.can` beside `Snapshots/`, **pins** its fingerprint and the key in the Keychain, and **marks the record and every saved copy in the jar read-only** on disk (Finder calls it Locked).

**A canned jar is locked for good.** No reopening: Ryan's "can't be sealed again", where ADR 0030 had proposed opening with Touch ID. It takes no new tab, move, drop or seal; a page meant for it opens in the first jar that isn't canned, and says so, without the canned jar's history (non-negotiable 6). Its pages can't be unsealed or resealed: the store refuses, and the menus don't offer it. **Notes can still go on its pages** (ADR 0042): they were never part of any seal, and the record doesn't list them.

**The check.** Every canned jar is checked off the main thread at launch, and again whenever its board or Panel shows: the record against its signature and its pin, and every page in the jar against the record. Anything that doesn't match shows under the jar's name on its board, in `--nr-danger`: "This jar's seal is broken." and the first thing found; the Panel lists them all. What it catches:

| Someone with this Mac unlocked… | Caught as |
|---|---|
| edits a saved copy on disk | "“Invoice terms” has changed since it was canned." |
| moves a page out, or a sealed page in | "… is gone." / "… was added after canning." |
| edits the record | "Its record no longer matches its signature." |
| swaps in a record signed with another key | "Its record isn't the one pinned in the Keychain…" |
| deletes the record | "Its signed record is gone." (the pin remembers) |

The honest claim stays **tamper-evident, not tamper-proof**, and canning encrypts nothing (ADR 0025). The Panel says so.

## The choices this PR makes, for Ryan to keep or change

- **The record is a file, not two fields on `Jar`.** ADR 0030 planned `cannedAt` and `canning` on `Jar`, from a System Designer round. This keeps the evidence outside the database it vouches for, and needs no model change, so the diagram is untouched. If Ryan wants the fields, they can mirror the file in the next System Designer round; the check doesn't change.
- **The key.** In the Secure Enclave where the app can make one there. Making one needs the keychain-access-groups entitlement, which ADR 0006 leaves to the App Store submission, so until then the key is a P-256 key in the login Keychain, and the Mac asks for Touch ID or its password before signing. The record and the Panel say which signed.
- **Free**, like fingerprints (ADR 0030's proposal). Nothing goes over the network.
- **No glyph yet.** A canned jar needs its own drawing in `symbols.svg` (ADR 0030 #6), which is Ryan's, with Claude Design. Until then the board and the Panel say it in words.

## What this needs later

- **"Timestamped."** Each page keeps its own trusted timestamp (Pro, ADR 0022). One RFC 3161 timestamp on the jar's fingerprint, the anchor outside the Mac ADR 0030 describes, is the next step, on the same Pro path.
- **App Intents.** "Can a Jar" and "Check a Jar" in Shortcuts (non-negotiable 7).
- **The glyph**, above, and the Shelf showing a canned or broken jar at a glance.

## Rule check

- **NN1:** no new table or field. The record is a file.
- **NN2:** Brine stays a query; the jar's open tabs sink into it the usual way.
- **NN3:** canning reads saved copies and never changes their bytes, `body` or `sealedAt`; read-only is a file flag. Seal keeps its one meaning, and a canned jar's pages can't be sealed again.
- **NN4:** unchanged. Intelligence reads sealed snapshots only.
- **NN5:** no network call.
- **NN6:** a page turned away from a canned jar leaves its history behind.
