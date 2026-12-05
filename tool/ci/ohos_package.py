#!/usr/bin/env python3
"""Stage one OHOS artifact directory with build facts and checksums.

Usage: python3 tool/ci/ohos_package.py \
           --package <file> --package-name <name> \
           --output <dir> --target <target> \
           --signing "<signing state>" --facts <facts file> [--facts <facts file> ...]

The target name is both the artifact name and an output fact. Every input is
copied under its committed name; BUILD_INFO.txt records the source revision, the
toolchain facts supplied by the calling job and the signing state, and
SHA256SUMS lists every other file in the directory.

Nothing here signs, and nothing writes to stdout except the staged listing.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import sys
from pathlib import Path

# Facts that must never be guessed. An empty or placeholder value would let an
# artifact claim provenance it does not have.
UNKNOWN_VALUES = {"", "unknown", "pending", "none"}


def _digest(path: Path) -> str:
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(chunk)
    return result.hexdigest()


def _facts_lines(paths: list[Path]) -> list[str]:
    lines: list[str] = []
    for path in paths:
        if not path.is_file():
            raise SystemExit(f"::error::Facts file is missing: {path}")
        for line in path.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if line:
                lines.append(line)
    return lines


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--package", type=Path, action="append", required=True)
    parser.add_argument("--package-name", action="append", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--target", required=True)
    parser.add_argument("--signing", required=True)
    parser.add_argument("--facts", type=Path, action="append", default=[])
    parser.add_argument("--license", type=Path)
    parser.add_argument("--device-validation", default="none")
    args = parser.parse_args(argv)

    if len(args.package) != len(args.package_name):
        sys.stderr.write("::error::Each --package needs one --package-name\n")
        return 2
    if args.signing.strip().lower() in UNKNOWN_VALUES:
        sys.stderr.write("::error::--signing must describe the signing state of the package\n")
        return 2

    output = args.output.resolve()
    if output.exists():
        sys.stderr.write(f"::error::Output directory already exists: {output}\n")
        return 1
    output.mkdir(parents=True)

    for source, name in zip(args.package, args.package_name):
        if not source.is_file() or source.stat().st_size == 0:
            sys.stderr.write(f"::error::Package is missing or empty: {source}\n")
            return 1
        if Path(name).name != name:
            sys.stderr.write(f"::error::Package name must be a bare file name: {name}\n")
            return 1
        shutil.copyfile(source, output / name)

    if args.license is not None:
        if not args.license.is_file():
            sys.stderr.write(f"::error::License file is missing: {args.license}\n")
            return 1
        shutil.copyfile(args.license, output / "LICENSE")

    commit = os.environ.get("GITHUB_SHA") or "local"
    run = ""
    if os.environ.get("GITHUB_RUN_ID"):
        server = os.environ.get("GITHUB_SERVER_URL", "https://github.com")
        repository = os.environ.get("GITHUB_REPOSITORY", "")
        run = f"{server}/{repository}/actions/runs/{os.environ['GITHUB_RUN_ID']}"

    header = [
        f"target={args.target}",
        f"app_version={os.environ.get('APP_VERSION', 'unknown')}",
        f"app_commit={commit}",
        f"build_mode=release",
        f"runner={os.environ.get('RUNNER_OS', 'unknown')} {os.environ.get('RUNNER_ARCH', 'unknown')} {os.environ.get('ImageOS', '')}".rstrip(),
        f"signing={args.signing}",
        f"device_validation={args.device_validation}",
    ]
    if run:
        header.append(f"run={run}")

    facts = _facts_lines(args.facts)
    (output / "BUILD_INFO.txt").write_text("\n".join(header + ["--- toolchain ---"] + facts) + "\n", encoding="utf-8")

    names = sorted(path.name for path in output.iterdir() if path.name != "SHA256SUMS")
    sums = [f"{_digest(output / name)}  {name}" for name in names]
    (output / "SHA256SUMS").write_text("\n".join(sums) + "\n", encoding="utf-8")

    print(f"Staged {args.target}:")
    for path in sorted(output.iterdir()):
        print(f"  {path.name} ({path.stat().st_size} bytes)")
    print((output / "SHA256SUMS").read_text(encoding="utf-8").rstrip())
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
