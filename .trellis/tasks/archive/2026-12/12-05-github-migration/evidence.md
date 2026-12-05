# GitHub migration acceptance

Date: 2026-12-05. Canonical checkout: `E:/MyNewProjects/AppProjects/azurekiln-livephoto-tool-app`. The public GitHub repository is `azurekiln2333/azurekiln-livephoto-tool-app`.

## Source and Git acceptance

- PR #1 passed all 10 checks at `81306be8a6a821847275ab82328c89b5868dcf9d`: Cloud CI `47511267397` and OHOS cloud HAP `47511267327`. It was merged without squashing as `b2e1d62be7476df2c4e1d95a79cbc530100d59bb`, retaining the immutable import history.
- Accepted main source revision: `deab077055a88d684afd049396e4f418853b3876`; Git tree `0e7842a7dfb86c15898f5a9b7b5aad26ba0a4d18`. Old checkout, new GitHub clone and remote main matched exactly. Both working trees were clean, with only main and origin/main, one GitHub remote and no open PR.
- All 404 tracked files matched SHA256 across both checkouts; the remote recursive tree matched their Git blobs. Original import `94a152fdf1110eb39094c3c32dd57fc4061e5dd8` preserves all 202 original files. Of those, 201 current files remain byte-identical; only `.gitignore` changed for authorized output exclusions. Product code, six tools, the single Live Photo input, UI, defaults and native implementations were preserved.
- Trellis `.version` is `0.6.17`; `.developer` records `lichengyu`. Identity, version, durable Claude/Codex/Pi integrations, skills, task/spec/journal files and AGENTS/CLAUDE policy are tracked and not ignored. `session_auto_commit: false` keeps Git index writes with the coordinator.
- Both original memory documents remain locally and are preserved in task `research/`. Historical local commands and 21/24/85 test counts do not represent this migration's verification.
- Cloud hygiene checked all tracked paths and commit messages. No build packages, caches, runtime sessions, keys or AI attribution trailers were found. The merge uses the GitHub account's noreply address; other migration commits use its configured email. No Claude/AI co-author was added.

## Cloud acceptance

Accepted main SHA `deab077055a88d684afd049396e4f418853b3876`:

| Workflow | Run ID | Event / branch | Attempt | Result |
| --- | --- | --- | --- | --- |
| Cloud CI | 47516265753 | push / main | 1 | success: verify, Windows, Linux, macOS, Android, iOS, result |
| OHOS cloud HAP | 47516265750 | push / main | 1 | success: cloud guard, helpers, unsigned ARM64 HAP |

Analysis reported `No issues found`; 81 tests passed and 5 were skipped (4 external-sample groups and 1 preview group). The 34 original formatting exceptions among 40 Dart files require an exact original Git blob and formatter exit 1; modified/new files must pass formatting, while parse/internal errors and symlinks fail. OHOS staging reported `pubspec_dart_constraint_staged=unchanged`.

All builds, tests, analyzers, dependency/SDK installation and packaging executed on GitHub-hosted runners. Build artifacts stay on GitHub. Local work used source/Git/hash inspection, record editing and Herdr only.

This closeout changes records only. Its own main push is followed through both workflows before the final handoff report; the immutable acceptance above describes its parent product and CI implementation. The final report identifies the closeout commit and its run IDs without attempting to embed a commit's own hash inside itself.

## Android central receipt and signing boundary

- Manifest `.github/release-artifacts.json`, blob `b5355338ea298919b487124140b59a7c0c400e95`.
- Workflow `.github/workflows/cloud-ci.yml`, blob `2ee19099f284feae7521c31ca9a8296ac58e139e`, workflow ID `441895839`.
- Packager `tool/ci/package_artifact.py`, blob `204f7c7ea51ac4abf6a2387bf086311a04ca7538`.
- Main run `47516265753`, attempt 1, push/main, completed/success. Artifact `livephoto-android`, ID `15931812771`, digest `sha256:ee407f1deabbe2345bdbd52929bbc056b8128775701f5eb09438a3555880f7ba`, expired=false, expires `2026-12-19T12:14:36Z`. Job logs list `livephoto-1.0.0+1-android.apk`, matching the manifest member glob.
- Central registration PR #10 merged as `7f4ba34a65dc8a812d1ca8fbec97dcbfb593e410`; central PR Check `47511297094` and main Check `47511594805` succeeded on attempt 1. Mapping: livephoto / this repository / com.example.livephoto / profileSecret null.
- Registration is Android-only. Credential names remain absent (0/5): ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD, RELEASE_GH_TOKEN. Production certificate equality and actual APK identity/fingerprint acceptance remain outstanding. No keys were read, created or sent and no signing dispatch occurred.
- OHOS has no bundle-specific profile; cloud output is unsigned HAP, while central OHOS signing requires APP plus HAP. See `docs/signing.md`. Ordinary CI signatures are Android debug, macOS ad-hoc, and other targets unsigned.

## Workspace preservation and retirement

- Independent reports: `independent-migration-hash-audit.json` and `independent-migration-final-sync.json` in `E:/MyNewProjects/Temp/ARecyclerBin/azurekiln-livephoto-tool-app-migration-20261205`.
- All 144 ignored local files have byte-identical backups under that directory's `preserved-local-files/`; important unpreserved files: 0. The pre-clone Trellis scaffold and superseded drafts are also preserved. A repeat hash check after moving the directory to ARecyclerBin found 0 differences.
- Additional worktrees: 0. Each independent clone lists only its own main working tree; no .git file/directory exists in the migration temporary directory.
- Old checkout has three OHOS junctions: one points to the external Flutter SDK at `D:/ProgramFiles/flutter_ohos/packages/flutter_tools/hvigor`; two Hypium links point to an obsolete old path and are dangling. The backup contains no junctions. Retiring the old checkout must not traverse into the external SDK.
- Source and local-file preservation permit retirement of `D:/MyOtherNewProj/livephoto` after the handoff and after its open agent/terminal sessions are closed. This migration does not delete that directory. Keep the preserved local backup until the user chooses to clear ARecyclerBin.

## Herdr handoff and supervision

- New workspace w9C: p1 Codex `gpt-6-astra ultra`; p2-p5 Pi `newapi/gpt-6.1-sol`, thinking max; p8 watchdog `newapi/deepseek-v4.1-flash`, thinking max. The former watchdog pane disappeared and was replaced; the live topology remains one Codex plus four workers plus one watchdog.
- All four new Pi workers completed independent read-only audits. The new Codex confirmed reading global/project rules and accepting the repository while retaining read-only ownership until the final green handoff. The old coordinator alone committed and pushed.
- Active supervisors: old w9A PID 110312, new w9C PID 49160. Scripts, assignments, state and heartbeats are in `E:/MyNewProjects/Temp/azurekiln-livephoto-tool-app-watchdog-20261205`, outside Git. Both heartbeats advanced repeatedly with no inspection/cycle errors. These active operational files are retained in place.
- Exact Pi JSONL assistant-message and user-turn counts are tracked; 95/100 assistant-message thresholds roll over at the next ready state with the full task. Working tools, approval dialogs and user aborts are preserved. Three restricted Sol re-dispatches precede DeepSeek fallback; each new coordinator assignment starts Sol/max. Codex receives continue only for a bound explicit stopped error confirmed twice. Normal idle is not resumed.
- The supervisor recovered a real w9C:p4 connection error at 20:28-20:29 +08 by opening a fresh session, restoring Sol/max and re-sending the full task; the worker subsequently completed. All four final tasks are marked completed. New work must use the assignments entry point described in DEPLOY.md.
- DeepSeek watchdog panes acknowledged their supervisor/heartbeat role. Heartbeat older than 60 seconds or repeated inspection errors are escalated to the new coordinator, without a competing recovery process.

## Explicit remaining work

- `00-bootstrap-guidelines` remains in progress: generic frontend/backend templates are not completed Flutter specifications. `.trellis/spec/project.md` contains the real reviewed project constraints.
- Formal signing depends on central credential provisioning and real artifact identity/fingerprint validation. OHOS additionally needs its own profile and APP source artifact.
- OHOS workflow comments/summary still describe Dart relaxation as unconditional; actual staging is conditional and this SDK recorded unchanged. `docs/development.md` and this evidence document the accurate behavior. Correct those workflow descriptions through a future reviewed PR; no product behavior change is required.