#!/usr/bin/env python3
"""Add a merged pull request to CHANGELOG.md's Unreleased section."""

import html
import json
import os
import re
import stat
import sys
from pathlib import Path

TITLE_PREFIX = re.compile(
    r"^(?P<type>[a-z][a-z0-9-]*)(?:\([^)]+\))?!?:\s*(?P<subject>.+)$",
    re.IGNORECASE,
)
GENERATED_BRANCH = re.compile(r"^bot/changelog/pr-[1-9][0-9]*$")
CATEGORY_ORDER = ("Added", "Changed", "Fixed")
SECTION_HEADER = re.compile(r"^## (?!#)")
CATEGORY_HEADER = re.compile(r"^### (Added|Changed|Fixed)$")


class ChangelogError(Exception):
    """The changelog or pull request data cannot be updated safely."""


def should_skip_pull_request(pull_request):
    if pull_request.get("merged") is not True:
        return "pull request was not merged"
    if pull_request.get("base", {}).get("ref") != "main":
        return "pull request did not target main"
    branch = pull_request.get("head", {}).get("ref", "")
    if GENERATED_BRANCH.fullmatch(branch):
        return "generated changelog pull request"
    return None


def _read_regular_file(path):
    try:
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    except OSError as error:
        raise ChangelogError(f"can't read {path}: {error.strerror}") from None
    with os.fdopen(fd, "r", encoding="utf-8") as handle:
        if not stat.S_ISREG(os.fstat(handle.fileno()).st_mode):
            raise ChangelogError(f"{path} is not a regular file")
        return handle.read()


def _write_regular_file(path, text):
    try:
        fd = os.open(
            path,
            os.O_WRONLY | os.O_TRUNC | getattr(os, "O_NOFOLLOW", 0),
        )
    except OSError as error:
        raise ChangelogError(f"can't write {path}: {error.strerror}") from None
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        if not stat.S_ISREG(os.fstat(handle.fileno()).st_mode):
            raise ChangelogError(f"{path} is not a regular file")
        handle.write(text)


def _entry_details(title):
    title = " ".join(title.split())
    if not title:
        raise ChangelogError("the pull request title is empty")

    match = TITLE_PREFIX.fullmatch(title)
    if match:
        prefix = match.group("type").lower()
        category = {"feat": "Added", "fix": "Fixed"}.get(prefix, "Changed")
        title = match.group("subject")
    else:
        category = "Changed"

    title = html.escape(title, quote=False)
    title = title.replace("\\", "\\\\")
    for character in "`*_[]":
        title = title.replace(character, f"\\{character}")
    return category, title


def update_changelog(text, title, number):
    """Return updated changelog text and whether an entry was added."""
    if type(number) is not int or number < 1:
        raise ChangelogError("the pull request number must be a positive integer")

    category, subject = _entry_details(title)
    lines = text.splitlines(keepends=True)
    unreleased = [
        index for index, line in enumerate(lines)
        if line.rstrip("\r\n") == "## Unreleased"
    ]
    if len(unreleased) != 1:
        raise ChangelogError("expected exactly one '## Unreleased' section")

    start = unreleased[0]
    end = next(
        (index for index in range(start + 1, len(lines))
         if SECTION_HEADER.match(lines[index])),
        len(lines),
    )
    section = lines[start + 1:end]
    duplicate = re.compile(rf"\(#{number}\)\.\s*$")
    if any(duplicate.search(line.rstrip("\r\n")) for line in section):
        return text, False

    newline = "\r\n" if any(line.endswith("\r\n") for line in lines) else "\n"
    entry = f"- {subject} (#{number}).{newline}"
    category_index = next(
        (
            index for index, line in enumerate(section)
            if line.rstrip("\r\n") == f"### {category}"
        ),
        None,
    )
    if category_index is not None:
        lines.insert(start + 2 + category_index, entry)
    else:
        insertion = [
            index for index, line in enumerate(section)
            if CATEGORY_HEADER.fullmatch(line.rstrip("\r\n"))
            and CATEGORY_ORDER.index(line.strip()[4:]) > CATEGORY_ORDER.index(category)
        ]
        if insertion:
            at = start + 1 + insertion[0]
            lines[at:at] = [f"### {category}{newline}", entry, newline]
        else:
            lines[start + 1:start + 1] = [
                newline,
                f"### {category}{newline}",
                entry,
            ]
    return "".join(lines), True


def main(argv):
    if len(argv) != 3:
        print(f"usage: {argv[0]} <event.json> <changelog.md>", file=sys.stderr)
        return 2

    try:
        event = json.loads(Path(argv[1]).read_text(encoding="utf-8"))
        pull_request = event["pull_request"]
        skip_reason = should_skip_pull_request(pull_request)
        if skip_reason:
            print(f"{skip_reason}; changelog unchanged")
            return 0

        path = Path(argv[2])
        original = _read_regular_file(path)
        updated, changed = update_changelog(
            original, pull_request.get("title", ""), pull_request.get("number")
        )
        if changed:
            _write_regular_file(path, updated)
            print(f"added pull request #{pull_request['number']} to CHANGELOG.md")
        else:
            print(f"pull request #{pull_request['number']} is already listed")
    except (KeyError, OSError, TypeError, ValueError, ChangelogError) as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
