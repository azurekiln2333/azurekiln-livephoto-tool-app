# Cloud build and validation

Every build, test, analyzer run, dependency install and SDK install for this
project happens on GitHub-hosted Actions runners. The developer machine only
reads and edits source, inspects Git metadata and text, and queries Actions
through `gh`. Run results are read from the GitHub API and job logs; build
outputs stay on GitHub as Actions artifacts.

Local builds, tests, benchmarks, emulators, native compilation, `flutter`/`dart`
commands, Gradle/CMake/Ninja/Xcode/Hvigor invocations, `pub get`, SDK installs
and artifact downloads to this workspace are prohibited. `AGENTS.md` is the
authoritative policy; this document records how the workflows implement it.

## Workflows

Two workflows live in `.github/workflows/`. Both trigger on `push` to `main`,
on `pull_request` targeting `main`, and via `workflow_dispatch`. The
`pull_request` trigger is required so a change can be validated before merge.

### `cloud-ci.yml` — Cloud CI

| Job | Runner | Purpose |
| --- | --- | --- |
| `verify` | `ubuntu-24.04` | Source hygiene, formatting check against the import baseline, `flutter analyze`, `flutter test --no-pub --coverage` |
| `package` (matrix, 5 targets) | windows-2022, ubuntu-24.04, macos-15, ubuntu-24.04, macos-15 | windows, linux, macos, android, ios release builds |
| `result` | `ubuntu-24.04` | Fails unless both `verify` and `package` succeeded |

Guards in the jobs:

- The `verify` job and every `package` matrix job assert `GITHUB_ACTIONS=true`
  and `RUNNER_ENVIRONMENT=github-hosted` before doing work. The `result` job
  has no such guard; it only re-reads `needs.verify.result` and
  `needs.package.result` and fails unless both are `success`.
- `python3 -B tool/ci/check_source_hygiene.py --tracked` and
  `python3 -B tool/ci/check_source_hygiene.py --messages <git-log>` run first.
  `--tracked` classifies every path git *tracks* and fails when a tracked path
  is a regenerated output directory (`.dart_tool`, `build`, `.gradle`,
  `oh_modules`, `.hvigor`, `Pods`, `DerivedData`, `node_modules`,
  `__pycache__`, `coverage`, …), local runtime state (`.trellis/.runtime/`,
  `.pi/sessions/`, `.codex/sessions/`, `.claude/sessions/`, …), local machine
  state (`local.properties`, `settings.json`, `Generated.xcconfig`, …), a
  signing or package file type (`*.keystore`, `*.jks`, `*.p12`, `*.pem`,
  `*.key`, `*.mobileprovision`, `*.apk`, `*.hap`, `*.ipa`, `*.so`, `*.dll`, …),
  or contains a secret signature. It also fails when required project files
  (`.trellis/.version`, `AGENTS.md`, `pubspec.yaml`, `lib/main.dart`, the two
  workflow files, …) are no longer tracked, or when no `lib/` or `test/` Dart
  file is tracked. `--messages` rejects commit messages with assistant
  attribution trailers.
- `tool/ci/check_format.py` refuses to run outside GitHub-hosted Actions.
- `tool/ci/package_artifact.py` refuses to run outside GitHub-hosted Actions.

Pinned toolchain:

| Component | Pin |
| --- | --- |
| Flutter | `3.41.9`, stable channel (`FLUTTER_VERSION`) |
| Flutter framework commit | `00b0c91f06209d9e4a41f71b7a512d6eb3b9c694` (`FLUTTER_COMMIT`) |
| Java (Android job) | Temurin `17` |
| `actions/checkout` | `3d3c42e5aac5ba805825da76410c181273ba90b1` |
| `subosito/flutter-action` | `1a449444c387b1966244ae4d4f8c696479add0b2` |
| `actions/setup-java` | `cf277c60eb25467037889841efdb72551f06f6c3` |
| `actions/upload-artifact` | `cf430e030ddbb5b0abf93d22962f4752f3646cd9` |

The verify job asserts `git -C "$FLUTTER_ROOT" rev-parse HEAD` equals the
pinned Flutter commit. A drifting SDK fails the job instead of changing test
results silently. Actions are pinned by full commit SHA.

iOS builds with `--no-codesign`. Android builds `flutter build apk --release`.
Windows, Linux and macOS build `flutter build <target> --release`.

### `ohos-ci.yml` — OHOS cloud HAP

Three jobs:

1. `cloud-guard` — asserts the cloud runner context (`GITHUB_ACTIONS`, `CI`,
   `RUNNER_ENVIRONMENT=github-hosted`, run id, SHA, workspace) before anything
   else runs.
2. `helpers` — compiles the OHOS Python helpers, `bash -n` and `shellcheck`s
   the shell helpers, and reads the app version plus the Dart constraint.
3. `ohos` — installs the pinned HarmonyOS command-line tools through the local
   composite action `.github/actions/setup-ohos`, installs the pinned Flutter
   OHOS fork, stages the runner copy of `pubspec.yaml`, runs `flutter analyze`,
   builds an unsigned ARM64 HAP, inspects it, and uploads a checksummed
   artifact.

Pinned toolchain:

| Component | Pin |
| --- | --- |
| HarmonyOS command-line tools | `26.0.0.821` (`OHOS_TOOLS_VERSION`) |
| HarmonyOS API level | `26` (`OHOS_API_LEVEL`) |
| Node | `24.14.1` (`OHOS_NODE_VERSION`) |
| Flutter OHOS fork | `3.41.10-ohos-1.0.1` (`OHOS_FLUTTER_VERSION`) |
| Flutter OHOS fork commit | `adaf911c35c9136a7d18fc424d714c9ec7724e60` (`OHOS_FLUTTER_COMMIT`) |
| Native ABI | `arm64-v8a` (`OHOS_ABI`) |
| Bundle name | `com.example.livephoto` (`OHOS_BUNDLE_NAME`) |

At runtime the setup action resolved SDK package version `26.0.0.105`; the job
asserts the returned API level equals `26` and fails otherwise. The tools are a
third-party redistribution from the `ErBWs/ohos-sdk` release, not an official
Huawei channel.

`tool/ci/ohos_stage.py` runs on the runner copy before `pub get`. It drops local
signing entries from `ohos/build-profile.json5` and, conditionally, rewrites
`pubspec.yaml`'s `environment.sdk` only when the fork's Dart version does not
satisfy the committed constraint; if the constraint already admits the fork's
Dart it leaves the file untouched. The step records
`pubspec_dart_constraint_committed=^3.11.5` and
`pubspec_dart_constraint_staged=<value|unchanged>` in `staging-facts.txt`, and
asserts `git show HEAD:pubspec.yaml` still declares `sdk: ^3.11.5`. In run
`47511267327` the recorded line was
`pubspec_dart_constraint_staged=unchanged`: the fork's Dart satisfied the
committed constraint, so no relaxation happened for this SDK. The mechanism
exists for a fork whose Dart falls outside the constraint. Nothing is committed
from the runner and the product SDK constraint was not modified.

## Formatting baseline exception

`tool/ci/check_format.py` runs `dart format --output=none
--set-exit-if-changed` over every tracked `.dart` file under `lib`, `test` and
`tool` (40 files at the migration baseline).

The immutable source import is commit
`94a152fdf1110eb39094c3c32dd57fc4061e5dd8` (`BASELINE`). The upstream-SDK
formatting check reports 34 of those original Dart files as unformatted. The
checker freezes exactly that debt:

- A file is exempted only when it *fails* `dart format` **and** its current Git
  blob hash equals `git rev-parse 94a152f:<path>`. It is then reported as a
  `::warning`-level "Unchanged formatting debt from source import 94a152f".
- A file that fails `dart format` and is *not* byte-identical to its baseline
  blob — a newly added Dart file, or a modified one — is a hard failure
  (`::error`, exit 1). A file that passes the formatter is fine regardless of
  whether it is new or changed.
- Any tracked Dart source that is a symbolic link is a hard failure.
- The exemption is per file and byte-exact; touching a legacy file, even
  cosmetically, makes strict formatting apply to it.
- Formatting is never bypassed by reformatting the original product sources.

The check also writes the checked/exception/failure counts and the list of
exempted paths into the step summary.

## Signing level actually produced

No workflow in this repository holds a release certificate, keystore,
provisioning profile or signing key material.

| Target | Signing state produced by CI |
| --- | --- |
| windows | unsigned archive |
| linux | unsigned archive |
| macos | ad-hoc signature (`codesign --sign -`), not notarized |
| ios | unsigned (built with `--no-codesign`) |
| android | release build signed with the default debug certificate; not production signed |
| ohos | unsigned HAP; a device rejects it until signed |

`tool/ci/package_artifact.py` writes these facts into `BUILD_INFO.txt` per
artifact. The OHOS job additionally asserts no `*-signed.hap` exists on the
runner, and its `SIGNING_STATE` string states the limitation.

Formal same-certificate signing is performed only by the private central
repository `qflistudio-release`, which this repository does not contact. This
repository does not establish that the published artifacts carry the same
certificate as formal releases; that equality is not claimed here.

`.github/release-artifacts.json` registers the Android entry
(`livephoto-android`, `livephoto-*-android.apk`, applicationId
`com.example.livephoto`) so the central signer can locate the cloud-built APK.
It does not add a certificate or a signing step.

The central registry entry is merged in the private repository
`qflistudio-release`: PR #10 `feat(registry): register livephoto Android
signing`, merge commit `7f4ba34a65dc8a812d1ca8fbec97dcbfb593e410`, changing only
`apps.json` and its development table. It registers
`repo: azurekiln2333/azurekiln-livephoto-tool-app`,
`bundleName: com.example.livephoto`, and `profileSecret: null` — the
Android-only shared signing route with no OHOS profile. The `main` Check run
`47511594805` on that merge state is green (`sdk-tools`,
`lint-and-tests`, `acquisition-smoke`). Registration is not signing: all five
required Android/source-access secrets are absent (0/5), so no production
signed artifact exists, and current-key equality with other products is not
established.

## Artifacts and provenance

`package_artifact.py` (desktop/Android/iOS) and `ohos_package.py` (OHOS) both:

- verify the expected executables, `App.framework`, `libapp.so`, `icudtl.dat`
  or APK/HAP entries before packaging;
- write `BUILD_INFO.txt` with `app_version`, `target`, `app_commit`
  (`GITHUB_SHA`), `flutter_version`, `flutter_commit`, `signing`,
  `device_validation=none` and the run URL;
- write `SHA256SUMS`. The desktop/Android/iOS packager reads back and verifies the checksums; the OHOS packager calculates and records each digest.

Artifacts are uploaded with `if-no-files-found: error` and 14-day retention.
Coverage (`coverage/lcov.info`) is uploaded by the verify job.

## Reading results with `gh`

```bash
gh run list --branch main            # recent runs for main
gh run list --workflow cloud-ci.yml  # filter by workflow file
gh run view <run-id>                 # job table, annotations, artifacts
gh run view --job=<job-id>           # single job
gh run view --job=<job-id> --log     # job log (available once the run finishes)
gh run list --branch <branch> --limit 20
```

Facts to record from a run: run ID, job conclusions, `GITHUB_SHA`,
`BUILD_INFO.txt` contents and `SHA256SUMS` digests.

## Current validation state

- Baseline 94a152f: 40 tracked Dart files; the pinned upstream SDK reports 34
  of them as formatted differently. `check_format.py` freezes them under the
  blob-equality rule above.
- The count of 85 belongs to historical runs before the migration and does not
  describe the current suite.
- The first completed cloud verification reported 81 tests passed and 5
  skipped (4 groups requiring external samples and 1 preview group), with a
  clean `flutter analyze`.
- PR #1 passed all 10 checks at head
  `81306be8a6a821847275ab82328c89b5868dcf9d`: Cloud CI `47511267397`
  completed successfully for all five targets and verification; OHOS cloud
  HAP `47511267327` completed successfully for all three jobs.
- PR #1 was merged without squashing as `b2e1d62` on 2026-12-05, retaining
  the immutable source baseline required by the formatting exception.
- Main runs are separate acceptance evidence from these PR runs. The final
  migration task evidence records the accepted main SHA, workflow run IDs,
  attempts, source completeness and workspace handoff.
- Central Check `47511594805` belongs to `qflistudio-release`; it validates
  central registration, not this repository's source artifacts. Production
  certificate equality remains unverified pending the shared credentials.

## Scope note

The migration changed only CI, Trellis records, project policy and this
documentation. The six tools, the single Live Photo selection entry, existing
UI, defaults and runtime behaviour are untouched.
