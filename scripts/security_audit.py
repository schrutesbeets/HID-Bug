#!/usr/bin/env python3
"""Zero-dependency secret scanner for HID Bug."""

from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SKIP_DIRS = {".build", ".git", ".swiftpm", "HIDBug.app", "DerivedData"}
SKIP_FILES = {"security-audit.sh", "security_audit.py"}

PATTERNS = [
    ("Google / Gemini API Key", re.compile("AIza" + r"Sy[A-Za-z0-9_-]{33}")),
    ("Google OAuth Client Secret", re.compile("GOC" + r"SPX-[A-Za-z0-9_-]{20,}")),
    ("Google OAuth Access Token", re.compile("ya" + r"29\.[A-Za-z0-9._-]{20,}")),
    (
        "Private Google Calendar ICS URL",
        re.compile(r"calendar\.google\.com/calendar/ical/[^/\"'\s]+/private-[A-Za-z0-9_-]+/basic\.ics"),
    ),
    ("OpenAI API Key", re.compile("sk" + r"-[A-Za-z0-9_-]{48}")),
    ("GitHub Personal Access Token", re.compile("gh" + r"p_[A-Za-z0-9]{36}")),
    ("PEM Private Key", re.compile(r"-----BEGIN (RSA |EC |OPENSSH )?PRIV" + r"ATE KEY-----")),
    ("Public Client Secret Exposure", re.compile(r"NEXT_PUBLIC_[A-Z0-9_]*(SECRET|KEY|TOKEN)")),
]


def iter_files(root: pathlib.Path):
    for path in root.rglob("*"):
        if any(part in SKIP_DIRS for part in path.parts):
            continue
        if not path.is_file():
            continue
        if path.name in SKIP_FILES:
            continue
        yield path


def main() -> int:
    findings: list[tuple[str, pathlib.Path, int, str]] = []
    for path in iter_files(ROOT):
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            continue
        for lineno, line in enumerate(text.splitlines(), start=1):
            for label, regex in PATTERNS:
                if regex.search(line):
                    findings.append((label, path.relative_to(ROOT), lineno, line.strip()[:120]))

    if findings:
        for label, rel_path, lineno, snippet in findings:
            print(f"FAIL [{label}] {rel_path}:{lineno}: {snippet}", file=sys.stderr)
        print("Security audit FAILED: potential secrets detected.", file=sys.stderr)
        return 1

    print("Security audit PASSED: zero leaks detected.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
