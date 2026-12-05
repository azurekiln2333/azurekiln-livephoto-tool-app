# OHOS signing facts

Read-only findings from the reference setup (`qflistudio-next` CI and the central
private signer `qflistudio-release`). No credential was read, copied or printed.
This repository holds no signing material and its workflows never sign.

## What this repository's CI produces

`.github/workflows/ohos-ci.yml` builds the HAP with
`flutter build hap --release --target-platform ohos-arm64 --no-codesign` and
fails the job when a `*-signed.hap` or any `META-INF` signature entry appears.
The artifact is `livephoto-<version>-ohos-arm64-unsigned.hap` with
`BUILD_INFO.txt` and `SHA256SUMS`. It is a HAP, not an APP, and a device rejects
it until it is signed.

`ohos/build-profile.json5` is committed with `app.signingConfigs: []` and
`products[0].signingConfig: "default"`, which names no key store on this machine.
The CI working copy drops the stale `signingConfig` selection through
`tool/ci/ohos_stage.py`; the committed file keeps its content.

## What the central signer does (facts from `qflistudio-release`)

| Fact | Value |
| --- | --- |
| Signer repository | `azurekiln2333/qflistudio-release` (private), workflow `sign-release.yml`, manual `workflow_dispatch` only |
| Invocation | `hap-sign-tool.jar sign-app -mode localSign -signAlg SHA256withECDSA`, then `verify-app` |
| Key store | `release.p12`, alias and passwords from Actions secrets `OHOS_KEY_ALIAS`, `OHOS_KEYSTORE_PASSWORD`, `OHOS_KEY_PASSWORD`; base64 in `OHOS_P12_BASE64` |
| Certificate | `release.cer`, base64 in `OHOS_CERT_BASE64` |
| Profile | `release.p7b`, base64 in one `OHOS_PROFILE_*` secret per product |
| Shared OHOS tools | `ohos-sdk.json`: `ErBWs/ohos-sdk` release `26.0.0.821`, `hap-sign-tool.jar` and `app_packing_tool.jar` from `command-line-tools/sdk/default/openharmony/toolchains/lib` |
| Profile requirements | CMS-verified with `openssl cms -verify`; `type: release`; `app-distribution-type: app_gallery`; `bundle-info.bundle-name` must equal the app mapping |
| Distribution limit | An `app_gallery` release profile is for AppGallery submission; such a package cannot be sideloaded to a device |
| Artifact acquisition | The signer reads each source repository's `.github/release-artifacts.json` at the resolved commit and downloads a successful non-PR run's artifact; only attempt 1 is accepted |
| Signature inputs | The signer only signs unsigned package containers; it validates `module.json`/`config.json` `app.bundleName`, rejects `app.debug: true`, and derives `-compatibleVersion` from the compiled `minAPIVersion` |

## What the same-certificate release path needs

1. Register this product in the signer's `apps.json` with the repository
   `azurekiln2333/azurekiln-livephoto-tool-app`, its bundle name and a profile
   secret name.
2. That product's AppGallery release profile (`*Release.p7b`) must be issued for
   that exact bundle name. A profile is bundle-bound, so a profile issued for
   another product's bundle cannot sign this HAP.
3. `.github/release-artifacts.json` in this repository must name
   `ohos-ci.yml`, the artifact `livephoto-<version>-ohos-arm64` and the bundle
   name, matching the workflow above.
4. The signer's `OHOS_P12_BASE64`, `OHOS_CERT_BASE64`, `OHOS_KEY_ALIAS` and
   password secrets are shared across products; these are already configured
   for the existing products.

Items 1–3 are the remaining work. The bundle name in this app is
`com.example.livephoto` (`ohos/AppScope/app.json5`), a Flutter example bundle and
the same value as `android/app/build.gradle.kts` `applicationId`. A production
release needs that identifier decided by the product owner before a profile is
requested, because both the OHOS profile and the Android application ID are
bound to it.

## Android

`android/app/build.gradle.kts` signs `release` with `signingConfigs.getByName("debug")`.
This matches the reference CI: ordinary builds produce a debug-key APK. Central
release signing replaces it. No Android packaging job is part of this task, so
the workflow above covers OHOS only.
