---
title: Releasing a preview — the Direct build as a disk image
type: operation
created: 2026-11-13
updated: 2026-12-27
sources:
  - code: .github/workflows/release.yml
  - code: scripts/release_notes.py
  - code: Config/Base.xcconfig
  - code: Sources/App/License.swift
  - code: Sources/App/NetRelishApp.swift
  - code: CHANGELOG.md
  - code: .github/workflows/changelog.yml
  - code: scripts/update_changelog.py
verified_at: a1b5030
---

# Releasing a preview

A preview is the Direct build, signed with the Developer ID, notarized, packed into a disk
image and published as a GitHub pre-release. One workflow does all of it:
`.github/workflows/release.yml`. Previews 0.4.0, 0.4.1 and 0.4.2 were all cut by starting
it by hand on `main`. How the session compiles anything at all is [Building without a Mac](building-without-a-mac.md).

## The order

1. **Notes first.** `docs/releases/<tag>.md` must be on `main` before the run starts. It
   becomes the public body of the release, word for word, so it follows `docs/voice/`.
2. **Start the workflow on `main`** with the version (`v0.5.0`). It builds, signs,
   notarizes, makes the disk image, notarizes that, and checks both with Gatekeeper.
3. **Only then** does a second job tag `main` and publish. A run that fails leaves no tag
   and no release behind, so the same version can be tried again from a fixed `main`.

The build job can read the repository and nothing else. The publish job holds the only
write token, checks nothing out and runs nothing from the repository
(`.github/workflows/release.yml:23`).

## Pro in a preview

Whether a Direct build locks Pro is decided by one build setting,
`NR_LICENSE_ACTIVATION_URL` (`Config/Base.xcconfig`), read from the app's Info.plist at
launch (`Sources/App/License.swift:153`, `Sources/App/NetRelishApp.swift:43`):

| The address in the built app | Pro |
|---|---|
| empty | unlocked for everyone, as previews before license keys |
| an https address | locked until a license key is activated (ADR 0027) |
| anything else | locked, with no way to unlock |

The workflow's **Leave Pro unlocked** switch builds that one release with an empty address
(ADR 0031). It then reads the built app and fails the run if the app does not match the
switch. When they match it says so as a notice on the build job, "Pro is unlocked in this
build: it has no license address" (`.github/workflows/release.yml:217`). The notice is in
the job's annotations, which can be read without signing in, so a release can be checked
for it afterward.

> ⚠️ **`main` has the license address set.** A release started without the switch locks
> Pro for everyone who installs it. Until the Creem store issues keys (ADR 0027's last
> paragraph), nobody could unlock it, the owner included. Ask before releasing which one
> is wanted.

> ⚠️ **An address that is set but wrong locks Pro; it does not unlock it.** That includes
> the unexpanded text `$(NR_LICENSE_ACTIVATION_URL)`. To unlock a build, the setting has to
> reach the app as an empty string, which is what the switch does. Deleting the line from
> the xcconfig without checking the built Info.plist is how a preview ships locked.

> ⚠️ **The notes are read from the commit, twice, never from the checkout**
> (`scripts/release_notes.py`). A notes file that exists only on a branch, or is a symlink,
> stops the run before anything is signed. Changing the notes after the run has started
> changes nothing: the run publishes the commit it was started on.

> ⚠️ **A green run is not a shippable release.** `docs/RELEASING.md` records two green runs
> that produced something wrong. Open the published release and check its name, its notes
> and that the disk image and its checksum are both attached.

> ⚠️ **`CHANGELOG.md` is cut at the tag, not at the notes.** What a release contains is
> every commit up to its tag: list them from the previous tag to `main` before writing the
> next section. The first changelog left #78 to #90 under Unreleased although `v0.5.0`
> already contained them, because the 0.5.0 notes named only its headline features.

Since #138, `CHANGELOG.md`'s Unreleased section fills itself. When a pull request into
`main` is merged, `.github/workflows/changelog.yml` runs `scripts/update_changelog.py` on
`main`, which files the title under Added (`feat`), Fixed (`fix`) or Changed (anything
else) (`scripts/update_changelog.py:62`), and opens or updates a pull request from
`bot/changelog/pr-N` for review. Cutting a release still means renaming Unreleased to the
version and date by hand.

> ⚠️ **The changelog bot skips its own pull requests by branch name.** Both the workflow's
> `if:` and `should_skip_pull_request` (`scripts/update_changelog.py:26`) skip a head
> branch matching `bot/changelog/pr-N`; rename that branch and every merge of a changelog
> pull request opens another one.

> ⚠️ **The changelog workflow runs on `pull_request_target` with a write token.** It never
> checks out the merged branch: the read-only job runs `main`'s script and hands on a
> patch, and the writing job applies it only if `main` has not moved and the patch touches
> `CHANGELOG.md` alone (`.github/workflows/changelog.yml:75`). Keep that split. If `main`
> moved in between, the run fails and has to be rerun.

> ⚠️ **Notes and a changelog date written early are wrong by the time of the tag.** The
> 0.6.0 notes and its changelog section were merged on 2026-11-18, three days and four
> commits before the release: they left out the accessibility pass and dated the release
> the 18th. A second pull request brought both up to `main` on the 21st. Write them last,
> or check both against `git log <previous tag>..main` and today's date on the day the
> run starts.

> ⚠️ **A job that fails in seconds with no runner and no log never ran.** It says nothing
> about the commit. Every workflow failed that way on 2026-11-18, on every runner image at
> once, while `main` had passed on the same commit that morning. GitHub's reason is in the
> failed job's annotations, and only there: "The job was not started because your account
> is locked due to a billing issue." The job log is empty and the GitHub phone app doesn't
> show annotations; the run's page on the web does, under Annotations. Don't start a
> release, or read a pull request's checks, until one job has actually been given a runner.

## What this page does not cover

The Apple account, the certificate and the notarization secrets are in `docs/RELEASING.md`
and `docs/notarization.md`. Those two describe the account, not this workflow, and
`docs/RELEASING.md` still says the release process is unwritten; the workflow file is the
record of what runs.
