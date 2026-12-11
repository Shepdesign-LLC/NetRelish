import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

import update_changelog  # noqa: E402


class UpdateChangelogTests(unittest.TestCase):
    def test_conventional_titles_map_to_existing_categories(self):
        self.assertEqual(
            update_changelog._entry_details("feat(jars): add smart jars"),
            ("Added", "add smart jars"),
        )
        self.assertEqual(
            update_changelog._entry_details("fix!: stop losing tabs"),
            ("Fixed", "stop losing tabs"),
        )
        self.assertEqual(
            update_changelog._entry_details("docs: clarify the setup"),
            ("Changed", "clarify the setup"),
        )

    def test_adds_a_category_to_the_unreleased_section(self):
        original = "# Changelog\n\n## Unreleased\n\n## 0.7.0\n\n### Added\n"
        updated, changed = update_changelog.update_changelog(
            original, "feat: add bookmarks", 142
        )
        self.assertTrue(changed)
        self.assertIn("## Unreleased\n\n### Added\n- add bookmarks (#142).\n\n## 0.7.0", updated)

    def test_adds_entry_to_existing_category_without_touching_release_history(self):
        original = (
            "## Unreleased\n\n### Fixed\n- Existing fix (#100).\n\n"
            "## 0.7.0\n\n### Added\n- Released feature (#99).\n"
        )
        updated, changed = update_changelog.update_changelog(
            original, "fix(tabs): keep the new tab", 143
        )
        self.assertTrue(changed)
        self.assertIn(
            "### Fixed\n- keep the new tab (#143).\n- Existing fix (#100).",
            updated,
        )
        self.assertIn("## 0.7.0\n\n### Added\n- Released feature (#99).", updated)

    def test_inserts_missing_categories_in_canonical_order(self):
        original = "## Unreleased\n\n### Fixed\n- Existing fix (#100).\n"
        updated, changed = update_changelog.update_changelog(
            original, "feat: add a feature", 144
        )
        self.assertTrue(changed)
        self.assertLess(updated.index("### Added"), updated.index("### Fixed"))

    def test_duplicate_entry_is_idempotent(self):
        original = "## Unreleased\n\n### Added\n- Add a feature (#145).\n"
        updated, changed = update_changelog.update_changelog(
            original, "feat: add a feature", 145
        )
        self.assertFalse(changed)
        self.assertEqual(original, updated)

    def test_skips_generated_changelog_pull_requests(self):
        pull_request = {
            "merged": True,
            "base": {"ref": "main"},
            "head": {"ref": "bot/changelog/pr-17"},
        }
        self.assertEqual(
            update_changelog.should_skip_pull_request(pull_request),
            "generated changelog pull request",
        )

    def test_untrusted_title_is_single_line_and_markdown_safe(self):
        updated, changed = update_changelog.update_changelog(
            "## Unreleased\n", "feat: <img src=x> [click](url)\nnext", 146
        )
        self.assertTrue(changed)
        self.assertNotIn("<img", updated)
        self.assertIn(r"\[click\](url) next (#146).", updated)

    def test_refuses_a_symlinked_changelog(self):
        with tempfile.TemporaryDirectory() as directory:
            target = pathlib.Path(directory) / "target.md"
            target.write_text("## Unreleased\n", encoding="utf-8")
            link = pathlib.Path(directory) / "CHANGELOG.md"
            link.symlink_to(target)
            with self.assertRaises(update_changelog.ChangelogError):
                update_changelog._read_regular_file(link)

    def test_requires_one_unreleased_section_and_valid_pr_number(self):
        with self.assertRaises(update_changelog.ChangelogError):
            update_changelog.update_changelog("## 0.7.0\n", "feat: add it", 147)
        with self.assertRaises(update_changelog.ChangelogError):
            update_changelog.update_changelog("## Unreleased\n", "feat: add it", 0)


if __name__ == "__main__":
    unittest.main()
