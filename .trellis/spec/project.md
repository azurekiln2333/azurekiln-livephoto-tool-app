# Live Photo project conventions

This is a Flutter/Dart image toolbox with an ArkTS HarmonyOS bridge; no database or TypeScript web application layer is present. Generic bootstrap frontend/backend placeholders are not completed project specifications.

- lib/core uses Dart standard libraries only. Preserve byte-level container round trips. Bound JPEG EOI searches by image_len; preserve full variable-length vendor extras.
- lib/imaging may use package:image and dart:ui. Text uses Dart UI for Unicode; preserve straight RGBA and image processing order.
- UI tools are registered in lib/tools/tool_registry.dart. Preserve the single Live Photo selection entry, all six tools and existing defaults. Engine/CLI image+video capability remains available.
- AppScope stays above MaterialApp. Keep isolate business errors distinct from transport fallback; widget tests require real async progress.
- ohos/entry/src/main/ets/plugins/LivePhotoPlugin.ets implements the native channel. Cloud HAP compilation and device validation are separate evidence.
- All builds, tests, analysis and dependency installs run only in GitHub Actions. Follow AGENTS.md and avoid AI attribution in commits.

