#!/usr/bin/env python3
"""Inspect an unsigned HAP and record the facts a reviewer needs.

Usage: python3 tool/ci/ohos_inspect_hap.py --hap <file> --bundle <name> \
           --facts <output.txt> [--abi arm64-v8a]

Checks, in order, that a build really produced an installable-payload container:

* the file is a ZIP archive whose entries all pass their CRC;
* module.json is a JSON object carrying app.bundleName and a compiled
  versionName/versionCode;
* libs/<abi>/libflutter.so and libs/<abi>/libapp.so exist, are non-empty and are
  64-bit little-endian AArch64 ELF objects;
* no ABI other than the requested one is packaged;
* nothing in the archive is a signature (a runner without signing material can
  never emit a signed HAP).

Writes key=value facts for BUILD_INFO.txt and prints them. Exits 1 on the first
contract violation and 2 on bad usage.
"""

from __future__ import annotations

import argparse
import json
import sys
import zipfile
from pathlib import Path

# ELF header offsets: class at 4 (2 = 64-bit), data at 5 (1 = little-endian),
# e_machine at 18..20 (183 = EM_AARCH64).
ELF_MAGIC = b"\x7fELF"
ELF_64BIT = 2
ELF_LITTLE_ENDIAN = 1
EM_AARCH64 = 183

# Entries a signed container carries. Their presence means signing material was
# on the runner, which this project does not allow.
SIGNATURE_ENTRIES = ("META-INF/CERT.RSA", "META-INF/CERT.SF", "META-INF/MANIFEST.MF")
SIGNATURE_SUFFIXES = (".sig", ".p7b")

REQUIRED_LIBRARIES = ("libflutter.so", "libapp.so")
MAX_ENTRIES = 100_000


class HapError(ValueError):
    """The archive violates the unsigned HAP contract."""


def _engine_libraries(abi: str) -> tuple[str, ...]:
    return tuple(f"libs/{abi}/{name}" for name in REQUIRED_LIBRARIES)


def _elf_facts(name: str, header: bytes) -> None:
    if len(header) < 20 or header[:4] != ELF_MAGIC:
        raise HapError(f"{name} is not an ELF object")
    if header[4] != ELF_64BIT:
        raise HapError(f"{name} is not a 64-bit ELF object")
    if header[5] != ELF_LITTLE_ENDIAN:
        raise HapError(f"{name} is not a little-endian ELF object")
    machine = int.from_bytes(header[18:20], "little")
    if machine != EM_AARCH64:
        raise HapError(f"{name} has ELF machine {machine}, expected {EM_AARCH64} (AArch64)")


def inspect(hap: Path, bundle: str, abi: str) -> list[str]:
    if not hap.is_file() or hap.stat().st_size == 0:
        raise HapError(f"{hap} is missing or empty")
    if not zipfile.is_zipfile(hap):
        raise HapError(f"{hap} is not a ZIP archive")

    with zipfile.ZipFile(hap) as archive:
        infos = archive.infolist()
        if len(infos) > MAX_ENTRIES:
            raise HapError(f"{hap} holds {len(infos)} entries, more than the {MAX_ENTRIES} limit")
        damaged = archive.testzip()
        if damaged:
            raise HapError(f"{hap} entry fails its CRC check: {damaged}")

        names = {info.filename.rstrip("/") for info in infos}
        sizes = {info.filename.rstrip("/"): info.file_size for info in infos}

        signed = sorted(
            name
            for name in names
            if name.upper().startswith("META-INF/")
            and (name in SIGNATURE_ENTRIES or name.lower().endswith(SIGNATURE_SUFFIXES))
        )
        if signed:
            raise HapError(f"{hap} carries signature entries: {', '.join(signed)}")

        required = ("module.json", *_engine_libraries(abi))
        missing = [name for name in required if not sizes.get(name)]
        if missing:
            raise HapError(f"{hap} lacks a non-empty {', '.join(missing)}")

        abis = sorted({name.split("/")[1] for name in names if name.startswith("libs/") and name.count("/") >= 2})
        if abis != [abi]:
            raise HapError(f"{hap} packages the ABI set {abis}, expected only {abi}")

        for name in _engine_libraries(abi):
            with archive.open(name) as stream:
                _elf_facts(name, stream.read(20))

        try:
            module = json.loads(archive.read("module.json"))
        except (ValueError, RuntimeError):
            raise HapError("module.json is not UTF-8 JSON") from None
        if not isinstance(module, dict):
            raise HapError("module.json is not a JSON object")
        app = module.get("app")
        if not isinstance(app, dict):
            raise HapError("module.json has no app object")
        if app.get("bundleName") != bundle:
            raise HapError(f"module.json bundleName is {app.get('bundleName')!r}, expected {bundle!r}")
        version_name = app.get("versionName")
        version_code = app.get("versionCode")
        if not isinstance(version_name, str) or not version_name:
            raise HapError("module.json has no compiled versionName")
        if type(version_code) is not int:
            raise HapError("module.json has no compiled integer versionCode")

        return [
            f"hap_bundle={app.get('bundleName')}",
            f"hap_version_name={version_name}",
            f"hap_version_code={version_code}",
            f"hap_abis={' '.join(abis)}",
            f"hap_entries={len(infos)}",
            f"hap_bytes={hap.stat().st_size}",
            "hap_signed=0",
        ]


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--hap", type=Path, required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--facts", type=Path, required=True)
    parser.add_argument("--abi", default="arm64-v8a")
    args = parser.parse_args(argv)

    try:
        facts = inspect(args.hap, args.bundle, args.abi)
    except (HapError, OSError, zipfile.BadZipFile) as error:
        print(f"::error::Unsigned HAP inspection failed: {error}")
        return 1

    args.facts.parent.mkdir(parents=True, exist_ok=True)
    args.facts.write_text("\n".join(facts) + "\n", encoding="utf-8")
    for fact in facts:
        print(fact)
    print("PASS unsigned HAP entries, bundle name, ABI set and AArch64 engine libraries")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
