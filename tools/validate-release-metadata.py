#!/usr/bin/env python3
"""Validate synchronized mcLogiora release metadata without external dependencies."""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path


def read_file(root: Path, relative: str, errors: list[str]) -> str:
    path = root / relative
    try:
        return path.read_text(encoding="utf-8")
    except (OSError, UnicodeError):
        errors.append(f"Required release metadata file is missing or unreadable: {relative}")
        return ""


def capture(contents: str, pattern: str) -> str:
    match = re.search(pattern, contents, re.MULTILINE)
    return match.group(1).strip() if match else ""


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    args = parser.parse_args()
    root = args.root.resolve()

    errors: list[str] = []
    checks = 0

    def check(condition: bool, message: str) -> None:
        nonlocal checks
        checks += 1
        if not condition:
            errors.append(message)

    plugin = read_file(root, "mclogiora.php", errors)
    readme = read_file(root, "readme.txt", errors)
    readme_md = read_file(root, "README.md", errors)
    changelog = read_file(root, "CHANGELOG.md", errors)
    pot = read_file(root, "languages/mclogiora.pot", errors)
    composer_text = read_file(root, "composer.json", errors)

    header_version = capture(plugin, r"^[ \t]*\*[ \t]*Version:[ \t]*([0-9]+\.[0-9]+\.[0-9]+)")
    constant_version = capture(plugin, r"define\(\s*'MCLOGIORA_VERSION',\s*'([^']+)'")
    header_wp = capture(plugin, r"^[ \t]*\*[ \t]*Requires at least:[ \t]*([^\r\n]+)")
    header_php = capture(plugin, r"^[ \t]*\*[ \t]*Requires PHP:[ \t]*([^\r\n]+)")
    constant_wp = capture(plugin, r"define\(\s*'MCLOGIORA_MINIMUM_WP',\s*'([^']+)'")
    constant_php = capture(plugin, r"define\(\s*'MCLOGIORA_MINIMUM_PHP',\s*'([^']+)'")

    readme_version = capture(readme, r"^Stable tag:[ \t]*([^\r\n]+)")
    readme_wp = capture(readme, r"^Requires at least:[ \t]*([^\r\n]+)")
    readme_php = capture(readme, r"^Requires PHP:[ \t]*([^\r\n]+)")
    readme_tested = capture(readme, r"^Tested up to:[ \t]*([^\r\n]+)")

    release_version = capture(
        readme_md, r"^- Current WordPress.org release:[ \t]*\*\*([0-9]+\.[0-9]+\.[0-9]+)\*\*"
    )
    candidate_version = capture(
        readme_md, r"^- Local maintenance candidate:[ \t]*\*\*([0-9]+\.[0-9]+\.[0-9]+)\*\*"
    )
    declared_readme_version = release_version or candidate_version
    requirements = re.search(
        r"^- (?:Release|Candidate) requirements:[ \t]*WordPress ([0-9.]+) or later and PHP ([0-9.]+) or later\.$",
        readme_md,
        re.MULTILINE,
    )
    tested_target = capture(
        readme_md, r"^- (?:Release|Candidate) tested-up-to target:[ \t]*WordPress ([0-9.]+)\.$"
    )

    catalog_version = capture(pot, r"Project-Id-Version:[ \t]*mcLogiora ([0-9]+\.[0-9]+\.[0-9]+)")
    try:
        composer_data = json.loads(composer_text)
    except json.JSONDecodeError:
        composer_data = {}
    composer_php = composer_data.get("require", {}).get("php", "")

    check(bool(header_version), "Plugin header must declare a semantic release version.")
    check(
        bool(header_version) and constant_version == header_version,
        "Plugin header and MCLOGIORA_VERSION must match.",
    )
    check(
        bool(header_version) and declared_readme_version == header_version,
        "README.md release or candidate version must match the plugin version.",
    )
    check(
        bool(header_wp) and constant_wp == header_wp and readme_wp == header_wp,
        "Minimum WordPress declarations must match.",
    )
    check(
        bool(header_php) and constant_php == header_php and readme_php == header_php,
        "Minimum PHP declarations must match.",
    )
    check(
        bool(header_version) and readme_version == header_version,
        "WordPress.org Stable tag must match the plugin version.",
    )
    check(bool(readme_tested), "readme.txt must declare Tested up to.")
    check(
        bool(requirements)
        and requirements.group(1) == header_wp
        and requirements.group(2) == header_php,
        "README.md compatibility requirements must match the plugin headers.",
    )
    check(
        bool(tested_target) and tested_target == readme_tested,
        "README.md Tested up to target must match readme.txt.",
    )
    check(
        bool(catalog_version) and catalog_version == header_version,
        "Translation catalog project version must match.",
    )
    check(composer_php == ">=7.4", "Composer PHP minimum must remain >=7.4.")

    changelog_heading = capture(changelog, r"^##[ \t]+([^\r\n]+)")
    changelog_version = capture(changelog_heading, r"^([0-9]+\.[0-9]+\.[0-9]+)")
    check(
        bool(header_version) and changelog_version == header_version,
        "CHANGELOG.md first release heading must match the current plugin version.",
    )
    check(
        not changelog_heading or "unreleased" not in changelog_heading.lower(),
        "Current CHANGELOG.md release must not remain marked Unreleased.",
    )

    readme_changelog = readme.split("== Changelog ==", 1)[1] if "== Changelog ==" in readme else ""
    readme_changelog_version = capture(
        readme_changelog, r"^=[ \t]*([0-9]+\.[0-9]+\.[0-9]+)[ \t]*=$"
    )
    check(
        bool(header_version) and readme_changelog_version == header_version,
        "WordPress.org readme changelog must start with the current plugin version.",
    )
    current_entry = ""
    if readme_changelog_version:
        entry = re.search(
            rf"^=[ \t]*{re.escape(readme_changelog_version)}[ \t]*=[ \t]*\r?\n(.*?)(?=^=[ \t]*[0-9]+\.[0-9]+\.[0-9]+[ \t]*=$|\Z)",
            readme_changelog,
            re.MULTILINE | re.DOTALL,
        )
        current_entry = entry.group(1) if entry else ""
    check(
        bool(re.search(r"^\*[ \t]+\S", current_entry, re.MULTILINE)),
        "Current WordPress.org changelog entry must contain at least one bullet.",
    )

    upgrade_notice = readme.split("== Upgrade Notice ==", 1)[1] if "== Upgrade Notice ==" in readme else ""
    upgrade_version = capture(upgrade_notice, r"^=[ \t]*([0-9]+\.[0-9]+\.[0-9]+)[ \t]*=$")
    check(
        bool(header_version) and upgrade_version == header_version,
        "Upgrade notice must start with the current plugin version.",
    )
    check(
        bool(re.search(r"does not change the database schema", upgrade_notice, re.IGNORECASE)),
        "The verified no-schema-change upgrade guidance must be retained.",
    )

    if errors:
        for error in errors:
            print(f"FAIL: {error}", file=sys.stderr)
        print(f"Release metadata validation failed ({checks} checks).", file=sys.stderr)
        return 1

    print(
        f"PASS: release metadata validation ({checks} checks); "
        f"version={header_version}, WordPress>={header_wp}, "
        f"PHP>={header_php}, tested={readme_tested}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
