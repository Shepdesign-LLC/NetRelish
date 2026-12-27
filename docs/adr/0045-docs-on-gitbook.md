# ADR 0045 — How docs pages link once GitBook publishes them

**Status:** proposed · **Date:** 2026-12-27 · **PR:** docs(gitbook): landing pages, and links GitBook can follow

`gitbook-docs.yaml` maps eleven directories onto a GitBook site, each one its own space. GitBook's relative links can't leave their space, and nothing in its docs says it reads `[[page-name]]`.

**So:** a published page links in Markdown, relative inside its own directory and by its full GitHub address to anything outside it. `docs/index.md`, `docs/log.md` and `docs/CLAUDE.md` aren't published and keep `[[page-name]]`. Every mapped directory gets a `README.md` as its landing page.

**What it costs:** a link from one space to another opens GitHub, not the docs site. GitBook's own cross-space links need each space's id, which doesn't exist until the first sync. They can replace the GitHub addresses after that.
