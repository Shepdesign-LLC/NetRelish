# Contributing to NetRelish

Thanks for wanting to help. Here's where everything goes.

| You have | Put it in |
|---|---|
| An idea or a feature request | [Discussions › Ideas](https://github.com/Shepdesign-LLC/NetRelish/discussions/categories/ideas). Vote on the others while you're there. |
| A question | [Discussions](https://github.com/Shepdesign-LLC/NetRelish/discussions) |
| A bug | [An issue](https://github.com/Shepdesign-LLC/NetRelish/issues/new/choose) |
| A security problem | Privately, as [`SECURITY.md`](SECURITY.md) says. Never in a public issue. |
| Code | A pull request, after reading the rest of this page |

## The promises

Every change is checked against these. A pull request that breaks one won't merge, however
good it is. The full list is the non-negotiables in [`CLAUDE.md`](CLAUDE.md).

- **Browsing data never leaves the Mac.** The app's only network calls are page loads, the
  App Store, the RFC 3161 timestamp for proof, and license activation. A new one is a
  decision, not a pull request.
- **Every jar is its own profile.** Cookies and sessions never cross jars.
- **Intelligence reads sealed copies only.** Nothing reads a live page, its DOM or a session.
- **One `Item` table.** No table per kind.
- **Every Recipe is an App Intent.**
- **WebKit only.** No Chromium.

## Pull requests

- **Small and on one thing.** Conventional commit titles: `feat(seal): …`, `fix(tabs): …`.
- **Every pull request says:** What it changes, a Demo someone can follow in the built app,
  which promises it touches, and which parts of the design manifest it touches.
- **The design of record.** The look is [`design/DESIGN_MANIFEST.md`](design/DESIGN_MANIFEST.md)
  and [`design/tokens.css`](design/tokens.css). The data model is `design/NetRelish.json`. Read
  them before touching the UI or the model.
- **Generated files are generated.** `Tokens.swift`, `Symbols.swift`, the Pantry models and the
  Xcode project come from their sources. The README's *Build* section says how; CI fails on
  drift.
- **Words.** Anything a person reads in the app follows [`docs/voice/`](docs/voice/). US English.
- **Tests.** Store and Intelligence changes need tests. UI changes along capture → jar → seal
  need a UI test.
- **Made-up names only.** Client names in code, tests and docs are invented
  (`juniperbakery.example`). This repository is public.

## License

The code is MIT ([`LICENSE`](LICENSE)). The name NetRelish, `design/logo.svg`,
`design/logo-cog.svg` and the App Store listing are not, and aren't licensed by contributing.
By sending a pull request you agree your code is released under MIT.

## Conduct

Be kind and be useful. [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md) says what that means here.
