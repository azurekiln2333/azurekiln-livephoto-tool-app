#!/usr/bin/env python3
"""Reject tracked build output, signing material, caches and AI commit trailers.

The cloud workflow runs this before every build, so a stray artifact cannot
reach the repository, and no commit reached main with an AI attribution line.

Usage:
    python3 tool/ci/check_source_hygiene.py --tracked
    python3 tool/ci/check_source_hygiene.py --messages <git-log-output-file>

--tracked classifies every path git tracks. --messages reads a git log written
with "git log -z --format=..." and rejects assistant attribution trailers.
Python 3.8 or newer, standard library only.
"""

from __future__ import annotations

import argparse
import fnmatch
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

# Directories that only ever hold regenerated output.
FORBIDDEN_DIRECTORIES = (
    ".dart_tool",
    "build",
    ".gradle",
    ".cxx",
    "oh_modules",
    ".hvigor",
    "Pods",
    "DerivedData",
    "node_modules",
    "__pycache__",
    ".pytest_cache",
    "coverage",
    "test-results",
    "test-output",
    ".flutter",
    ".flutter_tool_state",
    ".workbuddy-ai",
    ".idea",
    ".vscode",
)

# Exact paths that hold local machine state or secrets.
FORBIDDEN_PATHS = (
    "settings.json",
    "local.properties",
    "android/local.properties",
    "ios/Flutter/Generated.xcconfig",
    "ios/Flutter/flutter_export_environment.sh",
    "ios/Flutter/.last_build_id",
    "macos/Flutter/Generated.xcconfig",
    "macos/Flutter/ephemeral",
    "macos/Flutter/Flutter-Generated.xcconfig",
    "macos/Flutter/flutter_export_environment.sh",
    ".flutter-plugins-dependencies",
    ".flutter-plugins",
    ".trellis/.current-task",
    ".trellis/.template-hashes.json",
)

# File name globs that carry signing material, packaged output or downloaded
# binaries. None of them belongs in the application repository.
FORBIDDEN_FILE_PATTERNS = (
    "*.keystore",
    "*.jks",
    "*.p12",
    "*.pfx",
    "*.pem",
    "*.key",
    "*.cer",
    "*.p7b",
    "*.mobileprovision",
    "*.provisionprofile",
    "*.apk",
    "*.aab",
    "*.ipa",
    "*.hap",
    "*.appx",
    "*.msix",
    "*.exe",
    "*.dll",
    "*.so",
    "*.dylib",
    "*.o",
    "*.a",
    "*.pyc",
    "*.log",
    "*.symbols",
    "*.dSYM",
    "id_rsa*",
    "id_ed25519*",
)

# Runtime state under these directories is local, except for the tracked
# project integration below.
FORBIDDEN_PREFIXES = (
    ".claude/projects/",
    ".claude/sessions/",
    ".claude/settings.local.json",
    ".codex/sessions/",
    ".codex/history.jsonl",
    ".pi/sessions/",
    ".pi/cache/",
    ".pi/state/",
    ".trellis/.runtime/",
)

# The clone must actually carry the project integration and the Trellis
# knowledge base, otherwise a fresh checkout silently loses the workflow.
REQUIRED_TRACKED = (
    ".trellis/.version",
    ".trellis/.developer",
    ".claude/settings.json",
    ".codex/config.toml",
    ".pi/settings.json",
    "CLAUDE.md",
    "AGENTS.md",
    ".gitignore",
    ".gitattributes",
    "pubspec.yaml",
    "pubspec.lock",
    "analysis_options.yaml",
    "lib/main.dart",
    ".trellis/workflow.md",
    ".trellis/config.yaml",
    ".trellis/spec/guides/index.md",
    ".github/workflows/cloud-ci.yml",
    "tool/ci/check_source_hygiene.py",
)

# Signatures of a production signing identity. The public repository keeps the
# application unsigned; the private release repository signs tagged builds.
SECRET_PATTERNS = (
    (
        re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
        "PEM private key block",
    ),
    (
        re.compile(
            r"(?i)(?:signingPassword|storePassword|keyPassword|keystorePassword)\s*[=:]\s*['\"][^'\"$<{\s][^'\"]*['\"]"
        ),
        "hard-coded signing password",
    ),
    (
        re.compile(r"ghp_[A-Za-z0-9]{30,}|gh[opsu]_[A-Za-z0-9]{36,}"),
        "GitHub token",
    ),
    (
        re.compile(r"AKIA[0-9A-Z]{16}"),
        "AWS access key",
    ),
)

# Attribution lines that must never reach a commit message.
ATTRIBUTION_PATTERNS = (
    re.compile(r"(?im)^\s*co-authored-by:"),
    re.compile(r"(?im)^\s*co-authored-by:\s*(?:claude|gpt|ai)\b"),
    re.compile(r"(?im)generated\s+with\s+\[?claude"),
    re.compile(r"(?im)\bclaude\s+code\b"),
    re.compile(r"(?im)^\s*(?:🤖\s*)?generated\s+(?:by|with)\s+(?:claude|anthropic|chatgpt|openai|copilot|gemini)"),
    re.compile(r"(?im)noreply@anthropic\.com"),
)

TEXT_SUFFIXES = {
    ".dart",
    ".yaml",
    ".yml",
    ".json",
    ".json5",
    ".md",
    ".sh",
    ".ps1",
    ".py",
    ".ets",
    ".ts",
    ".kt",
    ".kts",
    ".gradle",
    ".swift",
    ".php",
    ".plist",
    ".pbxproj",
    ".xcconfig",
    ".xml",
    ".cpp",
    ".h",
    ".c",
    ".cmake",
    ".txt",
    ".gitignore",
    ".gitattributes",
    ".metadata",
    ".lock",
    ".iss",
}

# Files that legitimately mention the forbidden machine paths and secret shapes.
SECRET_SCAN_SKIP = (
    "tool/ci/check_source_hygiene.py",
    "docs/development.md",
    "AGENTS.md",
)


def tracked_paths() -> list[str]:
    result = subprocess.run(
        ["git", "ls-files", "-z"],
        cwd=ROOT,
        capture_output=True,
        check=False,
    )
    if result.returncode != 0:
        raise SystemExit("::error::git ls-files failed; the check needs a git checkout")
    return [p for p in result.stdout.decode("utf-8", "replace").split("\0") if p]


def classify(path: str) -> str | None:
    """Return a reason when the tracked path must not be committed."""
    parts = path.split("/")
    name = parts[-1]

    for directory in FORBIDDEN_DIRECTORIES:
        if directory in parts[:-1] or name == directory:
            return f"regenerated output directory '{directory}'"

    for prefix in FORBIDDEN_PREFIXES:
        if path == prefix or path.startswith(prefix):
            return f"local runtime state '{prefix}'"

    for exact in FORBIDDEN_PATHS:
        if path == exact:
            return f"local machine state '{exact}'"

    for pattern in FORBIDDEN_FILE_PATTERNS:
        if fnmatch.fnmatch(name, pattern):
            return f"forbidden file type '{pattern}'"

    return None


def scan_secrets(paths: list[str]) -> list[str]:
    problems: list[str] = []
    for path in paths:
        if path in SECRET_SCAN_SKIP:
            continue
        if not any(path.endswith(suffix) or path == suffix.lstrip(".") for suffix in TEXT_SUFFIXES):
            continue
        file = ROOT / path
        if not file.is_file() or file.stat().st_size > 1_000_000:
            continue
        try:
            text = file.read_text(encoding="utf-8", errors="replace")
        except OSError as error:
            problems.append(f"{path}: cannot be read ({error})")
            continue
        for pattern, label in SECRET_PATTERNS:
            match = pattern.search(text)
            if match:
                line = text.count("\n", 0, match.start()) + 1
                problems.append(f"{path}:{line}: {label}")
    return problems


def report_tracked() -> int:
    paths = tracked_paths()
    if not paths:
        print("::error::git tracks no files; the checkout is empty")
        return 1

    failed = False
    for path in paths:
        reason = classify(path)
        if reason:
            print(f"::error file={path}::Tracked path is {reason} and must be removed from git")
            failed = True

    for required in REQUIRED_TRACKED:
        if required not in paths:
            print(f"::error::{required} is not tracked; the repository lost required project state")
            failed = True

    # The application source and its tests must both be present.
    sources = [p for p in paths if p.startswith("lib/") and p.endswith(".dart")]
    tests = [p for p in paths if p.startswith("test/") and p.endswith(".dart")]
    if not sources:
        print("::error::No Dart source under lib/ is tracked")
        failed = True
    if not tests:
        print("::error::No Dart test under test/ is tracked")
        failed = True

    for problem in scan_secrets(paths):
        print(f"::error::{problem}: secrets and production signing material stay out of git")
        failed = True

    if failed:
        return 1

    print(
        f"PASS {len(paths)} tracked paths: no build output, signing material, cache or "
        f"secret detected ({len(sources)} lib sources, {len(tests)} test files)"
    )
    return 0


def report_messages(logfile: Path) -> int:
    if not logfile.is_file():
        print(f"::error::{logfile} is missing; the commit messages were not read")
        return 1

    text = logfile.read_text(encoding="utf-8", errors="replace")
    # Records are separated by NUL; each record is "<sha>\n<message>".
    records = [record for record in text.split("\0") if record.strip()]
    if not records:
        print("::error::No commit message was read; the check would pass on empty input")
        return 1

    failed = False
    for record in records:
        lines = record.strip("\n").splitlines()
        sha = lines[0].strip() if lines else "unknown"
        message = "\n".join(lines[1:])
        for pattern in ATTRIBUTION_PATTERNS:
            match = pattern.search(message)
            if match:
                trailer = " ".join(match.group(0).split())[:120]
                print(
                    f"::error title=AI attribution::{sha[:12]}: '{trailer}'. "
                    "Commits must not carry assistant attribution."
                )
                failed = True
                break

    if failed:
        return 1

    print(f"PASS {len(records)} commit message(s) carry no AI attribution trailer")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--tracked", action="store_true", help="classify every tracked path")
    group.add_argument("--messages", type=Path, help="read a NUL separated git log")
    arguments = parser.parse_args()

    if arguments.tracked:
        return report_tracked()
    return report_messages(arguments.messages)


if __name__ == "__main__":
    sys.exit(main())
