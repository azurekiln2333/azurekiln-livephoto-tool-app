# Migration evidence (in progress)

Date: 2026-12-05. Source ownership remains with the old checkout until PR CI passes and main is pulled into the new checkout.

## Preserved source and records

- Original source import: `94a152fdf1110eb39094c3c32dd57fc4061e5dd8`, 202 tracked files. The initial absence of Git/GitHub was a historical observation before bootstrap, not current state.
- Public repository: `azurekiln2333/azurekiln-livephoto-tool-app`; PR #1 targets main.
- Trellis 0.6.17, developer lichengyu, Claude/Codex/Pi configurations and project policy are tracked. `session_auto_commit: false` keeps the shared index under the coordinator.
- Both legacy memory files are preserved in `research/` with their historical status explained. Original `.workbuddy-ai/memory/` files are retained locally.
- Generic bootstrap guidelines are unfinished templates; `.trellis/spec/project.md` contains the reviewed Flutter/Dart/ArkTS project constraints. TypeScript/ORM examples are not completed Flutter specifications.

## Cloud validation and migration boundaries

- No local build, test, analyzer, dependency installation, SDK installation or artifact download was used.
- The first completed cloud verification reported 81 passed and 5 skipped tests (4 external sample groups and 1 preview group), with clean analysis. These are distinct from historical 21/24/85 counts.
- The fixed upstream SDK found legacy formatting debt in 34 original Dart files. `tool/ci/check_format.py` permits it only when the entire current file has the identical Git blob as the immutable original import above. New or modified files must pass formatting; parse/internal failures are fatal. The original product sources have not been reformatted by migration.
- Cloud CI packages Windows, Linux, macOS, Android and iOS. Separate OHOS CI builds and inspects an unsigned ARM64 HAP. Full packaging and latest main acceptance are still pending.
- All build artifacts remain on GitHub. Signing state and missing credentials are documented in `docs/signing.md`; production certificate equality is not established. The central owner is registering the Android-only livephoto entry using shared credentials, with no new certificate or signing dispatch.

## Remaining acceptance

Pass PR #1 workflows, merge, pass main workflows, clone main into the empty target directory, compare all tracked file hashes and Git trees across old/new/remote, verify local ignored-file preservation, retire temporary worktrees to ARecyclerBin, record final Herdr handoff and watchdog evidence. Do not delete the old directory before these checks.
