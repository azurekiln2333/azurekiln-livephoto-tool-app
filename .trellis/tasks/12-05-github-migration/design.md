# Design

The old checkout is the integration writer until migration acceptance. The coordinator owns all Git index mutations; external Pi agents edit disjoint assigned files. An empty main bootstrap creates a PR base, and original source is preserved in a separate commit before CI changes. New-directory Trellis scaffolding accidentally generated before clone is preserved in Temp before pulling the accepted GitHub tree.

GitHub-hosted jobs validate source hygiene, Dart analysis/tests and platform packages. Signing follows qflistudio-next: ordinary CI emits debug, ad-hoc or unsigned packages; official certificates remain in private qflistudio-release. Record exact implemented signing coverage. No release claims without evidence.

A SHA256 manifest of the original 202 source files provides preservation evidence. After merge, compare all tracked files between old/new, Git trees against GitHub API, and inspect ignored files separately. Preserve local runtime/history that has unique value before retiring old checkout.

Rollback: old checkout and ignored artifacts remain available; no destructive deletion occurs. Temp outputs move to ARecyclerBin after validation.

