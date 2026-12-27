---
title: Positioning — what NetRelish is, who it's for, and the copy approved for marketing
type: concept
created: 2026-12-23
updated: 2026-12-27
sources:
  - code: docs/ROADMAP.md
  - code: design/DESIGN_MANIFEST.md
  - code: README.md
  - code: CLAUDE.md
verified_at: a1b5030
---

# Positioning

What NetRelish says about itself, for anyone writing a README, a release note, a store
listing draft or a page on the site. The source is `docs/ROADMAP.md` (Positioning, Who it's
for). When it disagrees with anything, the root `CLAUDE.md`, then the accepted ADRs, then
`docs/NetRelish_Plan_and_Roadmap.md` win, and this page follows them. This page uses only
lines `docs/ROADMAP.md` approves. It doesn't add claims of its own.

## The approved lines

| Line | Use |
|---|---|
| **Savor the web. Get more done.** | The tagline. The README's front page leads with it (`README.md:8`) |
| **Don't just save the web. Use it.** | Approved for marketing copy |
| **A native Mac browser with a Pantry.** | What it is, in one phrase |

These are the only headline lines approved. A new one is a change to `docs/ROADMAP.md`,
which is Ryan's, before it is used anywhere.

## What it is

NetRelish is a native Mac browser with a Pantry. It sits **between research and
execution**, the gap between *found it* and *used it*, and answers one question: "I found
all this stuff. Now what?" Bookmark managers own saving, Notion owns documents, read-later
apps own reading, and AI browsers own answering. Nobody owns that gap, and that gap is the
product (`docs/ROADMAP.md`).

The Pantry is what you've kept, not the internet. The words for its parts (Jar, Brine,
Seal, Recipe, Shelf, Bench) are fixed in the root `CLAUDE.md` vocabulary. Copy uses those
words and no others.

## Who it's for, in this order

1. **Web designers and developers.** They research constantly, repeat the same workflows
   across clients and fight tab chaos daily. Sell to them first.
2. **Marketers.** Competitor, SEO and campaign research; jars are client files.
3. **Business professionals.** Market research, vendor comparisons, planning.
4. **Researchers, lawyers, consultants.** People whose job is to keep receipts on the web.

The order is the plan: the first group has the problem every day, and their public work
brings in the rest (`docs/ROADMAP.md`).

## The order of the argument

1. The workbench: the tagline and the gap between research and execution.
2. What it does with what you keep: jars, Brine, Seal.
3. **The proof point: NetRelish's intelligence reads only what you sealed.** It never sees
   a live tab, never clicks and never acts inside a signed-in session.

> ⚠️ **The privacy and security wedge is the third point, never the headline.** It is a
> consequence of how NetRelish is built (non-negotiable 4 in the root `CLAUDE.md`), not a
> slogan, and `docs/ROADMAP.md` places it third on purpose. A page that leads with
> "private" or "local-only" has the order wrong.

> ⚠️ **Say only what is shipped, and say what ROADMAP says.** The house rule is "Never claim
> more than is true" (`docs/voice/SHEPDESIGN-VOICE.md`). Features listed for 1.1 or later in
> `docs/ROADMAP.md` (recording Recipes, Ask the Pantry, the iPhone companion) are not
> marketing copy yet. Canning is tamper-evident, never "tamper-proof" (ADR 0043,
> [Canning](https://github.com/Shepdesign-LLC/NetRelish/blob/main/docs/subsystems/canning.md)).

## The brand, in marketing

> ⚠️ **The mark is never altered.** The site, onboarding and the README use `logo-cog.svg`;
> the app icon and title bar use `logo.svg`. Neither is redrawn, recolored, cropped or
> stroked. The minimum cog size is 40pt, with clear space of half its width
> (`design/DESIGN_MANIFEST.md` §2).

> ⚠️ **Relish (`#93E413`) goes only where the manifest lists it.** On the site that is the
> hero's one call to action and the cog itself (placement 8 in `design/DESIGN_MANIFEST.md`
> §4). The README's front page (#136) used relish once, on the Download badge, the page's
> one primary action. A second relish button, a relish background or relish text is a
> bug.

> ⚠️ **No gradient text, no dark-green glass, no emoji, no pantry puns in headlines**
> (`design/DESIGN_MANIFEST.md` §12). Every user-facing string, marketing included, also
> follows `docs/voice/SHEPDESIGN-VOICE.md` and `docs/voice/NETRELISH.md` (their banned
> words), in US English.

The logos and the name are rights reserved and outside the MIT license (non-negotiable 8).
