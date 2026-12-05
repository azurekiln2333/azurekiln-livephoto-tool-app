"""Check formatting in Actions while preserving the immutable source import."""
from __future__ import annotations

import os
import subprocess
from pathlib import Path


# Existing formatting debt is allowed only while the entire file remains equal
# to its original imported blob. Any changed or new Dart file must be formatted.
BASELINE = '94a152fdf1110eb39094c3c32dd57fc4061e5dd8'


def git(*args: str) -> bytes:
    return subprocess.check_output(['git', *args])


def main() -> None:
    if os.environ.get('GITHUB_ACTIONS') != 'true' or os.environ.get('RUNNER_ENVIRONMENT') != 'github-hosted':
        raise SystemExit('Formatting checks run only on GitHub-hosted Actions.')
    git('cat-file', '-e', f'{BASELINE}^{{commit}}')
    paths = [p.decode('utf-8') for p in git('ls-files', '-z', '--', 'lib', 'test', 'tool').split(b'\0')
             if p.endswith(b'.dart')]
    if not paths:
        raise SystemExit('No tracked Dart sources were found.')
    legacy = []
    failed = []
    for path in paths:
        if Path(path).is_symlink():
            failed.append(path)
            print(f'::error file={path}::Tracked Dart sources must not be symbolic links')
            continue
        result = subprocess.run(['dart', 'format', '--output=none', '--set-exit-if-changed', path],
                                capture_output=True, text=True)
        print(result.stdout, end='')
        print(result.stderr, end='')
        if result.returncode == 0:
            continue
        original = subprocess.run(['git', 'rev-parse', '--verify', f'{BASELINE}:{path}'],
                                  capture_output=True)
        current = git('hash-object', '--', path).strip()
        if result.returncode == 1 and original.returncode == 0 and original.stdout.strip() == current:
            legacy.append(path)
            print(f'::warning file={path}::Unchanged formatting debt from source import {BASELINE[:7]}')
        else:
            failed.append(path)
            print(f'::error file={path}::Formatting failed (exit {result.returncode})')
    summary = (f'Checked {len(paths)} Dart files; {len(legacy)} unchanged legacy formatting exceptions; '
               f'{len(failed)} failures.\n\n' + ''.join(f'- Legacy: `{p}`\n' for p in legacy))
    print(summary)
    if os.environ.get('GITHUB_STEP_SUMMARY'):
        with Path(os.environ['GITHUB_STEP_SUMMARY']).open('a', encoding='utf-8') as stream:
            stream.write('### Formatting migration baseline\n\n' + summary)
    if failed:
        raise SystemExit(1)


if __name__ == '__main__':
    main()
