#!/usr/bin/env python3
"""Install the reviewed HarmonyOS command-line tools on a GitHub-hosted runner.

Every downloaded part is checked against the byte count and SHA-256 committed in
sdk-assets.json before a single archive byte is extracted. The installed SDK is
then verified to carry sdk-pkg.json with the expected API level, the OpenHarmony
NDK toolchains and the ohpm/hvigorw entry points.

Exports for later steps: HOS_SDK_HOME, DEVECO_SDK_HOME, OHOS_NDK_HOME,
NODE_HOME, OHOS_TOOLS_VERSION, OHOS_API_LEVEL, OHOS_NODE_VERSION and
OHOS_TOOLCHAIN_FACTS; adds the tools bin and Node bin to PATH; writes the
toolchain identity report and the action outputs.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

REVIEWED_NODE = "24.14.1"


def fail(message: str):
    raise SystemExit(f"::error::{message}")


def digest(path: Path) -> str:
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(chunk)
    return result.hexdigest()


def append_environment(name: str, values: list[str]) -> None:
    target = os.environ.get(name)
    if not target:
        fail(f"{name} is required")
    with open(target, "a", encoding="utf-8", newline="\n") as stream:
        for value in values:
            if "\n" in value or "\r" in value:
                fail(f"Unexpected newline for {name}")
            stream.write(value + "\n")


def main(argv: list[str]) -> int:
    if os.environ.get("GITHUB_ACTIONS") != "true":
        fail("SDK installation is restricted to GitHub Actions")

    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--api-level", required=True)
    parser.add_argument("--node-version", required=True)
    parser.add_argument("--node-bin", type=Path, required=True)
    args = parser.parse_args(argv)

    manifest = json.loads(args.manifest.read_text(encoding="utf-8-sig"))
    if args.version != manifest["version"] or args.api_level != manifest["apiLevel"]:
        fail("Requested SDK is not the committed reviewed identity")
    if args.node_version != REVIEWED_NODE:
        fail(f"Node must be exactly {REVIEWED_NODE}")

    platform = f"{os.environ['RUNNER_OS']}-{os.environ['RUNNER_ARCH']}"
    selected = manifest["platforms"].get(platform)
    if selected is None:
        fail(f"Unsupported SDK runner: {platform}")

    node = args.node_bin.resolve(strict=True)
    actual_node = subprocess.check_output([str(node), "--version"], text=True).strip()
    if actual_node != f"v{args.node_version}":
        fail(f"Selected Node reports {actual_node}")
    node_home = node.parent.parent if node.parent.name == "bin" else node.parent
    expected_node = node_home / ("node.exe" if os.name == "nt" else "bin/node")
    if not expected_node.is_file() or expected_node.resolve() != node:
        fail("NODE_HOME does not resolve the exact selected Node interpreter")

    root = Path(os.environ["RUNNER_TEMP"]) / f"ohos-sdk-{args.version}-{platform}"
    # A cache can hide a partial extraction, so every run starts from nothing.
    root.mkdir(parents=True, exist_ok=False)
    download = root / "download"
    download.mkdir()

    repository = manifest["repository"]
    release = json.loads(
        subprocess.check_output(["gh", "api", f"repos/{repository}/releases/{manifest['releaseId']}"], text=True)
    )
    if release["id"] != manifest["releaseId"] or release["tag_name"] != args.version:
        fail("SDK release identity changed")
    assets = {item["id"]: item for item in release["assets"]}

    for part in selected["parts"]:
        asset = assets.get(part["id"])
        if not asset or asset["name"] != part["name"] or asset["size"] != part["bytes"]:
            fail(f"SDK asset identity changed: {part['name']}")
        if asset.get("digest") not in (None, "sha256:" + part["sha256"]):
            fail(f"SDK advertised digest changed: {part['name']}")
        destination = download / part["name"]
        print(f"Downloading reviewed asset {repository}#{part['id']}: {part['name']}", flush=True)
        with destination.open("wb") as stream:
            subprocess.run(
                [
                    "gh",
                    "api",
                    f"repos/{repository}/releases/assets/{part['id']}",
                    "-H",
                    "Accept: application/octet-stream",
                ],
                stdout=stream,
                check=True,
            )
        if destination.stat().st_size != part["bytes"] or digest(destination) != part["sha256"]:
            fail(f"Committed SHA-256 or byte count mismatch: {part['name']}")

    archive = download / selected["archive"]
    with archive.open("wb") as stream:
        for part in selected["parts"]:
            with (download / part["name"]).open("rb") as source:
                shutil.copyfileobj(source, stream, 1024 * 1024)
    archive_sha = digest(archive)

    # Extraction happens only after every byte matched the committed digests.
    if selected["archive"].endswith(".tar.gz"):
        subprocess.run(["tar", "-xzf", str(archive), "-C", str(root)], check=True)
    else:
        subprocess.run(["unzip", "-q", str(archive), "-d", str(root)], check=True)

    tools = root / "command-line-tools"
    sdk = tools / "sdk"
    metadata_path = sdk / "default/sdk-pkg.json"
    if not metadata_path.is_file():
        fail("SDK default/sdk-pkg.json is absent; the Flutter OHOS tool cannot detect this SDK")
    metadata = json.loads(metadata_path.read_text(encoding="utf-8-sig")).get("data", {})
    if metadata.get("apiVersion") != args.api_level:
        fail(f"Installed API metadata is {metadata.get('apiVersion')!r}, expected the string {args.api_level!r}")
    sdk_version = metadata.get("version")
    if not isinstance(sdk_version, str) or not sdk_version:
        fail("SDK metadata contains no version")

    ndk = sdk / "default/openharmony"
    for directory in (ndk / "toolchains", ndk / "native/llvm/bin"):
        if not directory.is_dir():
            fail(f"Incomplete SDK: {directory}")

    tool_bin = tools / "bin"
    suffix = ".bat" if os.name == "nt" else ""
    for command in ("ohpm", "hvigorw"):
        candidate = tool_bin / (command + suffix)
        if not candidate.is_file():
            fail(f"Missing SDK entry point: {candidate}")
        if os.name != "nt" and not os.access(candidate, os.X_OK):
            fail(f"SDK entry point is not executable: {candidate}")

    shutil.rmtree(download)

    facts = {
        "ohos_tools_source": f"{repository} release {args.version}, a third-party redistribution of the HarmonyOS command-line tools; not an official Huawei download channel",
        "ohos_tools_release_id": manifest["releaseId"],
        "ohos_tools_release_immutable": manifest["releaseImmutable"],
        "ohos_tools_trust_anchor": "committed per-part SHA-256 and byte count, not a downloaded checksum",
        "ohos_command_line_tools": args.version,
        "ohos_sdk_api_level": args.api_level,
        "ohos_sdk_version": sdk_version,
        "ohos_sdk_metadata_sha256": digest(metadata_path),
        "ohos_tools_combined_archive_sha256": archive_sha,
        "node_version": actual_node,
        "node_home": str(node_home),
        "node_sha256": digest(node),
    }
    facts_path = Path(os.environ["RUNNER_TEMP"]) / "ohos-toolchain.txt"
    facts_path.write_text(
        "".join(f"{key}={value}\n" for key, value in facts.items()), encoding="utf-8"
    )

    append_environment(
        "GITHUB_ENV",
        [
            f"HOS_SDK_HOME={sdk}",
            f"DEVECO_SDK_HOME={sdk}",
            f"OHOS_NDK_HOME={ndk}",
            f"NODE_HOME={node_home}",
            f"OHOS_TOOLS_VERSION={args.version}",
            f"OHOS_API_LEVEL={args.api_level}",
            f"OHOS_NODE_VERSION={args.node_version}",
            f"OHOS_TOOLCHAIN_FACTS={facts_path}",
        ],
    )
    # Node comes last so the runner prepends it ahead of the SDK's bundled Node.
    append_environment("GITHUB_PATH", [str(tool_bin), str(node.parent)])
    append_environment(
        "GITHUB_OUTPUT",
        [
            f"sdk-version={sdk_version}",
            f"api-version={args.api_level}",
            f"sdk-home={sdk}",
            f"node-home={node_home}",
            f"facts-path={facts_path}",
        ],
    )

    print(f"Installed reviewed SDK {sdk_version}, API {args.api_level}, Node {actual_node}")
    print(f"Toolchain facts: {facts_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
