"""Inspect cloud-built packages and attach source provenance and SHA256 sums."""
from __future__ import annotations

import hashlib
import os
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import zipfile
from pathlib import Path


def require_file(path: Path) -> Path:
    if not path.is_file() or path.stat().st_size == 0:
        raise SystemExit(f'Missing or empty artifact: {path}')
    return path


def main() -> None:
    if os.environ.get('GITHUB_ACTIONS') != 'true' or os.environ.get('RUNNER_ENVIRONMENT') != 'github-hosted':
        raise SystemExit('Packaging is restricted to GitHub-hosted Actions.')
    target = sys.argv[1]
    version = re.search(r'^version:\s*(\S+)', Path('pubspec.yaml').read_text(encoding='utf-8'), re.M).group(1)
    output = Path('build/ci-artifacts') / target
    output.mkdir(parents=True, exist_ok=True)
    name = f'livephoto-{version}-{target}'
    signing = 'unsigned'
    if target == 'windows':
        source = Path('build/windows/x64/runner/Release')
        for entry in ('livephoto.exe', 'flutter_windows.dll', 'data/app.so', 'data/icudtl.dat'):
            require_file(source / entry)
        data = (source / 'livephoto.exe').read_bytes()
        offset = struct.unpack_from('<I', data, 0x3c)[0]
        if data[offset:offset + 4] != b'PE\0\0' or struct.unpack_from('<H', data, offset + 4)[0] != 0x8664:
            raise SystemExit('Expected Windows x64 PE executable')
        with zipfile.ZipFile(output / f'{name}.zip', 'w', zipfile.ZIP_DEFLATED) as archive:
            for item in sorted(source.rglob('*')):
                if item.is_file():
                    archive.write(item, Path(name) / item.relative_to(source))
    elif target == 'linux':
        source = Path('build/linux/x64/release/bundle')
        for entry in ('livephoto', 'lib/libapp.so', 'lib/libflutter_linux_gtk.so', 'data/icudtl.dat'):
            require_file(source / entry)
        header = (source / 'livephoto').read_bytes()[:20]
        if header[:6] != b'\x7fELF\x02\x01' or struct.unpack_from('<H', header, 18)[0] != 62:
            raise SystemExit('Expected Linux x86-64 ELF executable')
        with tarfile.open(output / f'{name}.tar.gz', 'w:gz') as archive:
            archive.add(source, arcname=name)
    elif target in ('macos', 'ios'):
        root = Path('build/macos/Build/Products/Release') if target == 'macos' else Path('build/ios/iphoneos')
        apps = list(root.glob('*.app'))
        if len(apps) != 1:
            raise SystemExit(f'Expected one .app under {root}, got {apps}')
        source = apps[0]
        if target == 'macos':
            executable = require_file(source / 'Contents/MacOS/livephoto')
            subprocess.run(['codesign', '--force', '--deep', '--sign', '-', str(source)], check=True)
            subprocess.run(['codesign', '--verify', '--deep', '--strict', str(source)], check=True)
            signing = 'ad-hoc; not notarized'
        else:
            executable = require_file(source / 'Runner')
            require_file(source / 'Frameworks/App.framework/App')
        subprocess.run(['lipo', '-archs', str(executable)], check=True)
        with tarfile.open(output / f'{name}.tar.gz', 'w:gz') as archive:
            archive.add(source, arcname=source.name)
    elif target == 'android':
        source = require_file(Path('build/app/outputs/flutter-apk/app-release.apk'))
        with zipfile.ZipFile(source) as archive:
            for entry in ('AndroidManifest.xml', 'lib/arm64-v8a/libapp.so', 'lib/arm64-v8a/libflutter.so'):
                if entry not in archive.namelist():
                    raise SystemExit(f'APK missing {entry}')
        signing = 'debug certificate; release build; not production signed'
        shutil.copy2(source, output / f'{name}.apk')
    else:
        raise SystemExit(f'Unknown target: {target}')
    facts = {
        'app_version': version, 'target': target,
        'app_commit': os.environ['GITHUB_SHA'],
        'flutter_version': os.environ['FLUTTER_VERSION'],
        'flutter_commit': os.environ['FLUTTER_COMMIT'],
        'signing': signing, 'device_validation': 'none',
        'run': f"{os.environ['GITHUB_SERVER_URL']}/{os.environ['GITHUB_REPOSITORY']}/actions/runs/{os.environ['GITHUB_RUN_ID']}",
    }
    (output / 'BUILD_INFO.txt').write_text(''.join(f'{key}={value}\n' for key, value in facts.items()), encoding='utf-8')
    checksums = []
    for item in sorted(output.iterdir()):
        if item.name != 'SHA256SUMS':
            digest = hashlib.sha256(item.read_bytes()).hexdigest()
            checksums.append(f'{digest}  {item.name}\n')
    (output / 'SHA256SUMS').write_text(''.join(checksums), encoding='utf-8')
    for line in checksums:
        digest, filename = line.rstrip('\n').split('  ', 1)
        if hashlib.sha256((output / filename).read_bytes()).hexdigest() != digest:
            raise SystemExit(f'Checksum mismatch: {filename}')
    print((output / 'BUILD_INFO.txt').read_text(encoding='utf-8'))
    print((output / 'SHA256SUMS').read_text(encoding='utf-8'))


if __name__ == '__main__':
    main()
