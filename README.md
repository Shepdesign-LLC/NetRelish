<p align="center">
  <img src="design/logo-cog.svg" width="112" alt="NetRelish">
</p>

<h1 align="center">NetRelish</h1>

<p align="center">
  <b>Savor the web. Get more done.</b><br>
  A native Mac browser with a pantry.
</p>

<p align="center">
  <a href="https://github.com/Shepdesign-LLC/NetRelish/releases/latest"><img src="https://img.shields.io/github/v/release/Shepdesign-LLC/NetRelish?include_prereleases&label=Download&style=for-the-badge&color=93E413&labelColor=1C1C1A" alt="Download the latest preview"></a>
  <img src="https://img.shields.io/badge/macOS-27-1C1C1A?style=for-the-badge" alt="macOS 27">
  <a href="https://github.com/Shepdesign-LLC/NetRelish/discussions/categories/ideas"><img src="https://img.shields.io/badge/Ideas-vote%20on%20what's%20next-1C1C1A?style=for-the-badge" alt="Ideas: vote on what's next"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/core-MIT-1C1C1A?style=for-the-badge" alt="MIT core"></a>
</p>

---

Every project gets its own **jar**: its tabs, its notes, the pages you kept, and its own
cookies and logins, so a client's admin never shares a session with yours. Tabs you stop
using sink into **Brine** instead of piling up. Press **⌘S** and a page is **sealed**: a
saved copy, searchable, with proof of what it said and when.

Built for people who build websites for clients. Mac App Store on **Dec 14, 2026**;
previews are on [Releases](https://github.com/Shepdesign-LLC/NetRelish/releases) now.

## What it does

| | |
|---|---|
| **Jars** | A project and a browser profile in one. Cookies, logins and storage never cross jars. ⌘1–9 switch between them. |
| **Brine** | Idle tabs sink after a jar's shelf life. Restore brings one back where you left it. Pinned tabs never sink. |
| **Seal** | ⌘S keeps a read-only saved copy and closes the tab. Reseal later and compare the two side by side. |
| **Proof** | A fingerprint and a signed timestamp for a sealed page, and **Export Proof…** when a client asks "what did it say?" |
| **Notes** | Markdown notes in a jar, or on a sealed page without touching its seal. |
| **Can This Jar** | Sign a record of every page sealed in a jar and lock it for good. Anything changed later shows. |
| **Recipes** | Every Recipe is a Shortcut: run it from Shortcuts, Siri, Spotlight or ⌘R. |
| **Zest** | Studio, Mail, MD and Image, built in under **Window › Zest**, and they work offline. |

## Promises

- **Your browsing never leaves your Mac.** No accounts, no analytics, no cloud sync.
- **Intelligence reads sealed copies only**, on device. Nothing reads a live page or your session.
- **WebKit only, Swift all the way down.** No Chromium.
- **Open core.** The code is MIT. The name and the mark are not.

## Ideas, bugs and contributions

- **An idea or a feature request:** post it in [Discussions › Ideas](https://github.com/Shepdesign-LLC/NetRelish/discussions/categories/ideas) and vote on the others.
- **A bug:** [open an issue](https://github.com/Shepdesign-LLC/NetRelish/issues/new/choose).
- **A security problem:** report it privately, as [`SECURITY.md`](SECURITY.md) says.
- **Code:** read [`CONTRIBUTING.md`](CONTRIBUTING.md) first.

---

# For developers

## Stack

| Layer | Choice |
|---|---|
| Language / UI | Swift 6, SwiftUI, AppKit where SwiftUI can't |
| OS floor | macOS 27 |
| Web engine | WKWebView only. No Chromium. |
| Storage | GRDB.swift over SQLite. FTS5 for text, sqlite-vec for embeddings. |
| Intelligence | Foundation Models first. MLX Swift behind an opt-in flag. |
| Extraction | Defuddle (MIT) injected at capture. Never SingleFile (AGPL). |
| Distribution | Mac App Store (primary) + Developer ID direct build. One codebase, `#if DIRECT_BUILD`. |
| Billing | StoreKit 2 in the App Store build; Creem in the direct build, through a relay on netrelish.com (ADR 0027). |
| Site | Separate repo `netrelish-site`. Astro until the WordPress cutover in January 2027 (ADR 0016). |

The contract is [`CLAUDE.md`](CLAUDE.md). The design of record is
[`design/DESIGN_MANIFEST.md`](design/DESIGN_MANIFEST.md) and
[`design/tokens.css`](design/tokens.css).

## Build

Requires Xcode 27 on macOS 27. Open `NetRelish.xcodeproj` and run the
*NetRelish (App Store)* scheme, or from the command line:

```bash
open "$(scripts/build-app.sh)"
```

Two flavors — *App Store* (StoreKit) and *Direct* (Developer ID, defines
`DIRECT_BUILD`) — each in Debug and Release. Debug builds carry the Design Kit
under *Window → Design Kit*. Endpoints come from `Config.xcconfig` (gitignored;
copy `Config.xcconfig.example`).

Four things are generated and must never be hand-edited; CI fails on drift:

| File | Source | Regenerate |
|---|---|---|
| `Sources/UI/Tokens.swift` | `design/tokens.css` | `swift scripts/gen-tokens.swift design/tokens.css > Sources/UI/Tokens.swift` |
| `Sources/UI/Symbols.swift` | `design/symbols.svg` + logos | `swift scripts/gen-symbols.swift design/symbols.svg design/logo.svg design/logo-cog.svg > Sources/UI/Symbols.swift` |
| `Sources/Pantry/Models/` | `design/NetRelish.json` (System Designer) | `swift scripts/gen-pantry.swift design/NetRelish.json Sources/Pantry/Models` |
| `NetRelish.xcodeproj` | `project.yml` | `scripts/gen-project.sh` (needs `brew install xcodegen`) |

The app icon is `Resources/AppIcon.icns`, rendered from `design/logo.svg` by
`scripts/gen-appicon.swift`.

## Plan

[`docs/NetRelish_Plan_and_Roadmap.md`](docs/NetRelish_Plan_and_Roadmap.md) —
twelve weeks to App Store v1.0, launch target December 14, 2026. The session
sequence is [`docs/KICKOFF.md`](docs/KICKOFF.md). Decisions not covered by
`CLAUDE.md` live in [`docs/adr/`](docs/adr/).

The previous Tauri/React/Rust codebase is preserved on the
[`legacy`](https://github.com/Shepdesign-LLC/NetRelish/tree/legacy) branch.
Older documents under `docs/` that describe it are history, not the plan.
