# Public source and Apple compile gates

This CI builds the **independent portability scaffold**, not Terraria or a finished tModLoader port. A green CI badge is not physical iPhone JIT evidence. No credentials, provisioning profile, private entitlement, proprietary game files, IPA, or device installation is used.

## Activate and run

Keep the scripts in `ci/`. Copy `ci/ios-compile.yml` unchanged to `.github/workflows/ios-compile.yml` at the repository root. The workflow runs on push/PR and manual dispatch. The optional `compile_dotnet_probe` dispatch input drives only the managed diagnostic's **ARM64 iOS simulator** compile; leave it off for the initial core build. It may require workload download time and disk space.

Local portable checks (Python 3.10+; no third-party packages):

```sh
python3 ci/validate_source.py --root .
python3 -m unittest discover -s ci -p 'test_*.py' -v
python3 -m unittest discover -s tests -v
bash graphics/test-host.sh
# On an ordinary host with the pinned legacy .NET 8 SDK, diagnostic only:
bash runtime/check-host.sh
```

In a clean Git checkout use `--tracked` to review every tracked path, including accidentally force-added files. The media manifest starts empty because the scaffold uses original native UI and no external assets. Adding approved original/redistributable media requires its relative path, SHA-256, explicit license and documented provenance in `ci/public-source-manifest.json`. The gate rejects opaque binaries, game data, archives, device-signing material, entitlements, unsafe path/symlink/submodule and case collisions, and checks the immutable upstream pin and honest status flags. It is not a complete secret scanner or a legal determination and never opens blocked credential-name files. Generated build outputs must remain untracked.

## What runs on GitHub

1. Linux: source/manifest hygiene and tests, local upstream-audit fixture tests, original C touch state tests, pinned net8 desktop runtime diagnostic. The legacy target mirrors upstream; it is not a production-runtime endorsement and does not run on iOS.
2. Standard hosted `macos-26` Apple Silicon runner: two sequential native Xcode builds using the runner-selected supported Xcode, generic simulator and generic physical iOS SDK destination. Both compile with `CODE_SIGNING_ALLOWED=NO`. Product platform, bundle executable and arm64 architecture are checked before exporting an ordinary zip of the corresponding `.app`. **Device archive is not an installable IPA** or evidence of authorized signing. Failures preserve logs, not a pretend successful archive.
3. On the same macOS runner: original Swift wrapper tests and native XCTest on the newest available iPhone simulator with iOS 16 or later. The UDID is selected from installed devices; absent runtime or test failure is reported, not skipped or turned green. Nothing here tests JIT on a physical iPhone.
4. Optional manual job: official .NET SDK 10.0.405, iOS workload set 10.0.405.1, Xcode 27.2. Compiles the separate DeviceProbe diagnostic for `iossimulator-arm64` with Microsoft's documented simulator-only no-signing setting; the archive, if verified, is simulator compile evidence, not a physical-device build or JIT result. No signed physical .NET product is attempted. The optional job is independent of native Swift compile outcomes.

Job artifacts are ordinary Actions artifacts retained briefly, not a published release or installable IPA. Public workflow uses only read permission for repository content and pinned official action commit SHAs, with checkout credential persistence disabled. No custom secrets or write-token permission are required.

The native workflow consolidates the jobs to reduce macOS runner queue pressure. It logs actual Xcode/SDK versions. The optional .NET job still pins its explicitly compatible Xcode version and fails if that version disappears. Do not replace an incompatible SDK/workload with an unverified version. Update this pinned combination using the official compatibility release notes.

## Primary references (checked for this workflow)

- [GitHub standard runner labels/resources](https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job), [xcode-27 arm64 image inventory](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md): identifies Xcode 27.2, iOS 27.2 SDK/runtime, and standard public runner. Image's current iOS simulator is a host VM target, not a physical iPhone.
- [Apple Xcode command-line tool reference](https://developer.apple.com/documentation/xcode/xcode-command-line-tool-reference), [Apple xcodebuild CLI destinations](https://developer.apple.com/library/archive/technotes/tn2339/): Xcode build/test and standard platform destinations.
- [Official checkout v7.0.1](https://github.com/actions/checkout/releases/tag/v7.0.1), [setup-dotnet v6.1.0](https://github.com/actions/setup-dotnet/releases/tag/v6.1.0), [upload-artifact v7.0.2](https://github.com/actions/upload-artifact/releases/tag/v7.0.2), [GitHub workflow permissions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax).
- [Microsoft .NET iOS release compatibility](https://github.com/dotnet/macios/releases), [workload sets](https://learn.microsoft.com/dotnet/core/tools/dotnet-workload-sets), [iOS build properties](https://learn.microsoft.com/dotnet/ios/building-apps/build-properties): Xcode 27.2 workload set and simulator compile mode. No runtime feature result from a VM or simulator implies native managed JIT on a handset.

## Verified locally / limits

18 portable validator fixture cases pass; including genuine policy, missing or duplicate metadata, invalid checksum, undeclared resource, unsafe extension, fake executable archive, ownership gate, test scheme and path validation. Workflow YAML parsed, pinned action references checked, shell syntax checked, simulator selection tested on synthetic JSON. No Xcode or Mac runner was available to this local Linux agent; actual GitHub Actions results are required before saying compiled or XCTest passed. Actual publication is performed by the repository owner or their authorized coordinator.
