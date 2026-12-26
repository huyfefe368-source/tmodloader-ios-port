# Public source and Apple compile gates

This CI builds the **independent portability scaffold**, not Terraria or a finished tModLoader port. A green CI badge is not physical iPhone JIT evidence. No credentials, provisioning profile, private entitlement, proprietary game files, IPA, or device installation is used.

## Activate and run

Keep the scripts in `ci/`. Copy `ci/ios-compile.yml` unchanged to `.github/workflows/ios-compile.yml` at the repository root. The workflow runs on push/PR and manual dispatch. The optional `compile_dotnet_probe` dispatch input adds managed diagnostic **ARM64 iOS simulator and unsigned device-target** compile checks; leave it off for the initial core build. It may require workload download time and disk space.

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

The workflow has **exactly one macOS job and one runner per run**. Push native/renderer runs use standard `macos-26-intel` (Xcode 26.6 for the native renderer) after the Apple Silicon runner capacity failure. The optional manual simulator compile (not artifact packaging) uses `xcode-27` (Apple Silicon) for the already validated supported .NET toolchain and can include native renderer compilation in the same single job. Manual native-only and pull-request runs use standard `macos-26-intel`; iPhone device compilation always requires arm64, while simulator builds require the selected host architecture. A manual run can opt in to the managed probe. The single job validates source/manifest hygiene and runs the Python and C touch tests; then it compiles both native iOS SDK targets, runs Swift wrapper tests, and selects an available iPhone simulator for XCTest. Both compile products are unsigned compile evidence, not installable IPAs. No private signing credentials or physical-device JIT are tested.

The optional manual `compile_dotnet_probe` input selects the standard `xcode-27` runner for that same single job and adds the official .NET SDK 10.0.405, iOS workload set 10.0.405.1 and Xcode 27.2 simulator and device-target compile after the native steps. It does not start a second machine. The host-only net8 runtime probe remains available via `bash runtime/check-host.sh` on a compatible desktop runtime and has passed earlier separate Linux CI; the default native run does not install that legacy SDK merely to compile a Swift app.


Job artifacts are ordinary Actions artifacts retained briefly, not a published release or installable IPA. Public workflow uses only read permission for repository content and pinned official action commit SHAs, with checkout credential persistence disabled. No custom secrets or write-token permission are required.

The workflow uses one runner to reduce macOS queue pressure. It logs actual Xcode/SDK versions. The optional .NET job still pins its explicitly compatible Xcode version and fails if that version disappears. Do not replace an incompatible SDK/workload with an unverified version. Update this pinned combination using the official compatibility release notes.

## Primary references (checked for this workflow)

- [GitHub standard runner labels/resources](https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job), [xcode-27 arm64 image inventory](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md): identifies Xcode 27.2, iOS 27.2 SDK/runtime, and standard public runner. Image's current iOS simulator is a host VM target, not a physical iPhone.
- [Apple Xcode command-line tool reference](https://developer.apple.com/documentation/xcode/xcode-command-line-tool-reference), [Apple xcodebuild CLI destinations](https://developer.apple.com/library/archive/technotes/tn2339/): Xcode build/test and standard platform destinations.
- [Official checkout v7.0.1](https://github.com/actions/checkout/releases/tag/v7.0.1), [setup-dotnet v6.1.0](https://github.com/actions/setup-dotnet/releases/tag/v6.1.0), [upload-artifact v7.0.2](https://github.com/actions/upload-artifact/releases/tag/v7.0.2), [GitHub workflow permissions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax).
- [Microsoft .NET iOS release compatibility](https://github.com/dotnet/macios/releases), [workload sets](https://learn.microsoft.com/dotnet/core/tools/dotnet-workload-sets), [iOS build properties](https://learn.microsoft.com/dotnet/ios/building-apps/build-properties): Xcode 27.2 workload set and compile-only modes. No runtime feature result from a VM or simulator implies native managed JIT on a handset.

## Verified locally / limits

18 portable validator fixture cases pass; including genuine policy, missing or duplicate metadata, invalid checksum, undeclared resource, unsafe extension, fake executable archive, ownership gate, test scheme and path validation. Workflow YAML parsed, pinned action references checked, shell syntax checked, simulator selection tested on synthetic JSON. No Xcode or Mac runner was available to this local Linux agent; actual GitHub Actions results are required before saying compiled or XCTest passed. Actual publication is performed by the repository owner or their authorized coordinator.

The managed ios-arm64 device-target product is temporary. CI retains logs, architecture, Mach-O platform and executable SHA-256 only; no signed package or device runtime evidence is produced.

Push builds also compile and link the native FNA3D/Vulkan iPhoneOS ARM64 probe using the reviewed public SDL2/MoltenVK dependencies. This sequential step runs within the same selected macOS job (native default Intel Xcode 26.6, optional managed Xcode 27.2); manual native-only builds can opt in via `compile_native_renderer_ios`. Text-only native evidence is retained, not the dependency archives or binary. See graphics/ios-native-compile/README.md; no scene lifecycle, device run, JIT or actual game is certified.

### Original managed device experiment (manual artifact)
Use the single existing job with only `package_managed_probe=true`. It builds
on the standard Intel runner with Xcode 26.6 (iPhoneOS SDK 26.5). It
cross-compiles an ARM64 device app with [.NET SDK 10.0.302 and workload
10.0.302.0](https://github.com/dotnet/macios/releases/tag/dotnet-10.0.1xx-xcode26.6-10301)
and an independent, original IL sample; no
Terraria, FNA, third-party mod, user library or private input enters this job.
The public manual artifact is `managed-probe-ios-arm64-unsigned-not-a-game`:
one unsigned IPA, README, SHA256SUMS. The application must be normally signed
and provisioned before installing on a compatible physical iPhone. The IL
sample ships inside the bundle and the controlled path uses the interpreter,
not native iOS JIT. A successful package proves neither IL execution nor
device startup; inspect the on-device report. Simulator/host results do not
establish either one. Original/redistributable runtime notices accompany the
app. No signatures or account credentials are requested by CI.

### Optional same-process managed FNA3D ABI diagnostic

In a manual dispatch set both package_managed_probe=true and
include_fna_bridge=true; leave other inputs off. One Intel macOS runner builds
the verified FNA3D iPhoneOS framework from the locked native dependency sources,
then embeds it via the ordinary .NET iOS NativeReference before packaging.
No device signing, game, content or JIT implementation is included. No second
SDL application entry point is linked. The embedded native archive inventory
is restricted to the audited flat FNA3D framework; the native binary and its
linked install name, platform, minimum OS, identity, 81 exports, app runpath
and SHA-256 are checked rather than assuming a nested directory is a framework.
The IPA includes managed and native license inventories (five and 37 texts,
respectively), in separate namespaces; SDL2's RGB scene patch is not used by
this ABI check. The output artifact is
managed-fna-probe-ios-arm64-unsigned-not-a-game/ManagedFnaProbe-unsigned.ipa.
The physical iPhone check uses ordinary valid signing for the framework and app.
It tests an in-process C# call to the actual FNA3D library and reverse PNG/stream
callbacks; it does not test managed GPU presentation, game launch or native JIT.

### Internal combined managed GPU build (one runner, not a game)

A manual build with `package_managed_probe=true`, `include_fna_bridge=true`
and `include_managed_gpu=true` compiles the original managed scene and its
modified SDL2 adapter into the same app. Without the third option the older
codec-only build still uses pristine SDL2. The one Intel macOS runner runs
host regressions and cross-compiles the unsigned device target. Both before
and after embedding, it audits nonzero native definitions and dyld exports for
the nine managed scene/frame entry points. Packaging matches the evidence to
the embedded binary byte-for-byte, records digests of its two symbol listings,
checks that the *packaged* CLI assembly contains the opt-in render class,
host report literal, and expected native call names in its metadata streams,
and preserves the modified native input hashes and both notice inventories.
The internal artifact is
`managed-gpu-internal-ios-arm64-unsigned-not-a-game/ManagedGpuIntegration-unsigned.ipa`.
An artifact is not an executed frame, native JIT, mod compatibility or game
startup. Do not publish it as a game release or request another standalone
phone test. No user game inputs or signing credentials are required.
