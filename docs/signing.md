# Signing and certificate alignment

Production signing uses the same private `azurekiln2333/qflistudio-release` service as `qflistudio-next`. This public repository contains no signing keys. The existing application identifiers remain `com.example.livephoto`; migration does not rename the Android application or OHOS bundle.

## Cloud build outputs

| Target | Ordinary CI signing state |
| --- | --- |
| Android | Release APK signed with the runner's debug key |
| Windows / Linux | Unsigned archive |
| macOS | Ad-hoc code signature, without notarization |
| iOS | Unsigned device release `.app` archive |
| OHOS | Unsigned ARM64 HAP, checked for absence of signature entries |

These states follow the reference build policy. Debug and ad-hoc signatures do not establish production certificate equality. No device installation or store acceptance is claimed by packaging workflows.

## Shared production signer

`.github/release-artifacts.json` declares the Android handoff: `cloud-ci.yml`, artifact `livephoto-android`, and `livephoto-*-android.apk`. The central signer requires a successful non-PR run at the exact requested main commit, attempt 1, then verifies the APK application ID and replaces its debug signature using the shared Android release keystore. The central owner registered app slug `livephoto` with `profileSecret: null` through PR #10, merged as `7f4ba34a65dc8a812d1ca8fbec97dcbfb593e410`. PR Check `47511297094` and main Check `47511594805` both completed successfully on attempt 1. The registry and matching documentation map this source repository to `com.example.livephoto`; registration does not accept a source artifact or dispatch production signing.

The central service owns certificate passwords, keys and signing operations. No per-product replacement certificate is generated here. Its shared Android credentials are `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`, plus `RELEASE_GH_TOKEN` for source artifact access.

On 2026-12-05, an authenticated names-only GitHub secret query for `azurekiln2333/qflistudio-release` returned an empty list, independently confirmed by the central owner. Production signing and certificate fingerprint equality remain unverified. Registration and a source manifest do not replace the missing 0/5 credentials.

## OHOS profile boundary

`ohos-ci.yml` produces `livephoto-<version>-ohos-arm64-unsigned.hap` with `BUILD_INFO.txt` and `SHA256SUMS`. It does not produce an APP container. The runner staging step removes the stale local signing selection; source `ohos/build-profile.json5` remains unchanged.

The shared OHOS signing identity uses `OHOS_P12_BASE64`, `OHOS_CERT_BASE64`, `OHOS_KEY_ALIAS`, `OHOS_KEYSTORE_PASSWORD` and `OHOS_KEY_PASSWORD`. An additional release profile must be issued for this exact bundle. A profile from `qflistudio-next` cannot be reused for `com.example.livephoto`. The central registry initially uses `profileSecret: null`, its supported Android-only mode.

To enable OHOS production releases later, the central owner must provision the bundle-specific profile and shared credentials, produce the APP container required alongside the HAP by the current signer schema, and add the OHOS manifest mapping through a reviewed PR. The existing unsigned HAP remains available from cloud CI. Neither a signed HAP nor same-certificate acceptance has been recorded for this migration.
