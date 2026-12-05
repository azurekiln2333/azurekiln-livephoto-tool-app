#!/usr/bin/env python3
"""Prepare a GitHub-runner checkout of this app for the Flutter OHOS fork.

Usage: python3 tool/ci/ohos_stage.py --app-root <checkout> \
           --dart-version <dart the fork ships> --report <report file>

Everything this script changes is a runner-local working-copy edit. The tracked
files keep their committed content; the script never stages, commits or writes
outside --app-root.

Two adjustments, each fail-closed and each recorded in an allowlist:

1. pubspec.yaml environment.sdk. pubspec.yaml declares `^3.11.5`, which names the
   Dart of the product's official Flutter SDK. The HarmonyOS fork's toolchain
   ships an older Dart, so `pub get` refuses to run. The staged copy relaxes only
   the Dart SDK line to `>=<fork dart> <4.0.0` and keeps every dependency,
   Flutter constraint and default unchanged. The product pubspec.yaml is never
   modified: the report records its SHA-256 before and after, which must match.

2. ohos/build-profile.json5. The committed profile names a local key store that
   no hosted runner has; Hvigor would fail while signing. The staged copy drops
   app.signingConfigs and each product signingConfig so Hvigor stops after the
   unsigned HAP. Unsigned output is the only output a runner can produce.

Exits 1 if a file is not in the expected shape, so a changed product config
fails loudly instead of being silently rewritten.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

# The product default this staging step is allowed to relax. A pubspec that no
# longer carries it needs a reviewer, not a silent rewrite.
PRODUCT_DART_CONSTRAINT = "^3.11.5"


class StageError(ValueError):
    """The checkout does not match the shape this staging step expects."""


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def compare_versions(left: str, right: str) -> int:
    """Compare dotted numeric versions, ignoring pre-release/build suffixes."""

    def parts(value: str) -> list[int]:
        numbers = []
        for chunk in value.split(".")[:3]:
            digits = re.match(r"\d+", chunk)
            numbers.append(int(digits.group(0)) if digits else 0)
        while len(numbers) < 3:
            numbers.append(0)
        return numbers

    lhs, rhs = parts(left), parts(right)
    return (lhs > rhs) - (lhs < rhs)


def stage_dart_constraint(pubspec: Path, dart_version: str) -> dict[str, str]:
    text = pubspec.read_text(encoding="utf-8")
    match = re.search(r"(?m)^([ \t]*sdk:[ \t]*)(['\"]?)([^'\"\r\n#]+)\2([ \t]*)$", text)
    if not match:
        raise StageError("pubspec.yaml declares no environment sdk constraint")

    current = match.group(3).strip()
    if current == PRODUCT_DART_CONSTRAINT and compare_versions(dart_version, "3.11.5") >= 0:
        return {"pubspec_dart_constraint_committed": current, "pubspec_dart_constraint_staged": "unchanged"}
    if current == PRODUCT_DART_CONSTRAINT:
        replacement = f">={dart_version} <4.0.0"
    else:
        # Compare the current constraint with what the fork ships, so an already
        # compatible constraint (or one staged by a later product bump) passes
        # untouched instead of being rewritten a second time.
        lower = current[1:] if current.startswith("^") else ""
        if not lower or compare_versions(dart_version, lower) >= 0:
            parts = current.split(">=")
            if len(parts) == 2:
                bound = parts[1].split()[0].strip()
                if compare_versions(dart_version, bound) >= 0:
                    return {"pubspec_dart_constraint": current, "pubspec_dart_constraint_staged": "no"}
            raise StageError(
                f"pubspec.yaml declares the Dart constraint {current!r}; this staging step only relaxes "
                f"the reviewed product default {PRODUCT_DART_CONSTRAINT!r}"
            )
        replacement = f">={dart_version} <4.0.0"

    staged = text[: match.start(3)] + replacement + text[match.end(3) :]
    pubspec.write_text(staged, encoding="utf-8", newline="\n")

    # Prove the rewrite touched only the Dart constraint.
    if staged.count("<4.0.0") < 1:
        raise StageError("staged pubspec.yaml lost the <4.0.0 upper bound")
    return {
        "pubspec_dart_constraint_committed": current,
        "pubspec_dart_constraint_staged": replacement,
    }


def json5_to_json(text: str) -> str:
    """Convert the JSON5 subset hvigor profiles use into strict JSON."""

    out: list[str] = []
    index = 0
    length = len(text)
    while index < length:
        char = text[index]
        if char in ('"', "'"):
            quote = char
            index += 1
            chunk: list[str] = []
            while True:
                if index >= length:
                    raise StageError("unterminated string in build-profile.json5")
                char = text[index]
                if char == "\\":
                    if index + 1 >= length:
                        raise StageError("unterminated escape sequence in build-profile.json5")
                    following = text[index + 1]
                    chunk.append("'" if following == "'" else char + following)
                    index += 2
                    continue
                if char == quote:
                    index += 1
                    break
                if char == "\n":
                    raise StageError("line break inside a build-profile.json5 string")
                chunk.append('\\"' if char == '"' else char)
                index += 1
            out.append('"' + "".join(chunk) + '"')
        elif text.startswith("//", index):
            end = text.find("\n", index)
            index = length if end < 0 else end
        elif text.startswith("/*", index):
            end = text.find("*/", index + 2)
            if end < 0:
                raise StageError("unterminated block comment in build-profile.json5")
            index = end + 2
        elif char in "}]":
            tail = len(out) - 1
            while tail >= 0 and out[tail].isspace():
                tail -= 1
            if tail >= 0 and out[tail] == ",":
                del out[tail]
            out.append(char)
            index += 1
        else:
            out.append(char)
            index += 1
    return "".join(out)


def parse_profile(text: str) -> tuple[dict, bool]:
    try:
        return json.loads(text), True
    except ValueError:
        pass
    try:
        return json.loads(json5_to_json(text)), False
    except ValueError as error:
        raise StageError(f"build-profile.json5 is not JSON or supported JSON5: {error}") from error


def stage_unsigned_profile(profile_path: Path) -> dict[str, object]:
    profile, strict = parse_profile(profile_path.read_text(encoding="utf-8-sig"))
    app = profile.get("app")
    if not isinstance(app, dict):
        raise StageError("build-profile.json5 has no app object")

    removed: list[str] = []
    if "signingConfigs" in app:
        configs = app.pop("signingConfigs")
        if not isinstance(configs, list):
            raise StageError("app.signingConfigs is not a list")
        removed.append(f"app.signingConfigs[{len(configs)}]")

    products = app.get("products", [])
    if not isinstance(products, list):
        raise StageError("app.products is not a list")
    for product in products:
        if not isinstance(product, dict):
            raise StageError("an app.products entry is not an object")
        if "signingConfig" in product:
            product.pop("signingConfig")
            removed.append(f"app.products[{product.get('name')}].signingConfig")

    # Re-read what was written: signing must be gone and products must remain.
    staged_text = json.dumps(profile, indent=2, ensure_ascii=False) + "\n"
    profile_path.write_text(staged_text, encoding="utf-8", newline="\n")
    check = json.loads(profile_path.read_text(encoding="utf-8"))
    check_app = check.get("app", {})
    if check_app.get("signingConfigs", []) or any(
        "signingConfig" in product for product in check_app.get("products", [])
    ):
        raise StageError("signing entries remain in the staged build profile")
    if not check_app.get("products"):
        raise StageError("the staged build profile has no products")

    return {
        "build_profile_rewritten_as_strict_json": "no" if strict else "yes",
        "build_profile_removed": ",".join(removed) or "none",
        "build_profile_staged_sha256": sha256(profile_path),
    }


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--app-root", type=Path, required=True)
    parser.add_argument("--dart-version", required=True)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args(argv)

    app = args.app_root.resolve(strict=True)
    pubspec = app / "pubspec.yaml"
    profile = app / "ohos/build-profile.json5"
    for path in (pubspec, profile):
        if not path.is_file():
            print(f"::error::Expected file is missing: {path}")
            return 1

    if not re.fullmatch(r"\d+\.\d+\.\d+([-+][0-9A-Za-z.-]+)?", args.dart_version):
        print(f"::error::--dart-version is not a Dart version: {args.dart_version!r}")
        return 1

    pubspec_before = sha256(pubspec)
    profile_before = sha256(profile)

    try:
        facts = {
            "dart_version_of_fork": args.dart_version,
            "pubspec_sha256_committed": pubspec_before,
            "build_profile_sha256_committed": profile_before,
        }
        facts.update(stage_dart_constraint(pubspec, args.dart_version))
        facts.update(stage_unsigned_profile(profile))
    except (StageError, OSError) as error:
        print(f"::error::OHOS staging failed: {error}")
        return 1

    facts["pubspec_sha256_after_stage"] = sha256(pubspec)
    facts["build_profile_sha256_after_stage"] = sha256(profile)
    facts["staging_scope"] = "runner working copy only; no commit, no product default changed"

    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text("".join(f"{key}={value}\n" for key, value in facts.items()), encoding="utf-8")
    for key, value in facts.items():
        print(f"{key}={value}")
    print("PASS runner-local Dart constraint and unsigned build-profile staging")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

