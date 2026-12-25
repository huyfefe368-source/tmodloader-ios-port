# Native iOS diagnostic scaffold

This directory is an unofficial native iOS preparation/diagnostic app, not a running port of Terraria or tModLoader. JIT is a mandatory project gate and is **not verified**. The managed engine, lawful game files and graphics bridge remain unverified/not integrated. The app does not advertise a playable engine or attempt to obtain JIT, modify signing/security settings, access another application's container, or execute selected files.

- Open TModLoaderIOS.xcodeproj in Xcode. Shared scheme: TModLoaderIOS.
- App target: iOS 16+, SwiftUI, Swift 5 language mode. No third-party dependencies, private entitlements, embedded game code/data or runtime.
- Simulator compile check: from repo root run:

    xcodebuild -project app/TModLoaderIOS.xcodeproj -scheme TModLoaderIOS -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build

- For XCTest, select an available iOS Simulator destination with xcodebuild -showdestinations and run:

    xcodebuild -project app/TModLoaderIOS.xcodeproj -scheme TModLoaderIOS -destination 'platform=iOS Simulator,id=<available-device-UDID>' CODE_SIGNING_ALLOWED=NO test

- For real-device native scaffold builds, choose a unique bundle identifier and configure a valid Apple development team/signing profile in Xcode. Placeholder identifiers are intentionally deterministic; no credentials or entitlements are supplied. Simulator compilation is not JIT or device verification.

## Native launcher and personal Files/Drive import

The launcher shows the initial Terraria compatibility target (1.4.4.9), the selected private copy and every real launch prerequisite. Play remains disabled: this repository has no linked Terraria/tModLoader engine or supported execution adapter, and no verified device JIT. Neither a file receipt nor a declared version makes Play available.

If a user's own Drive provider is available in iOS Files, select the licensed user's own directory there, or choose individual files if the provider does not support directory selection. No Drive URL, credential or remote download is used by the launcher. The committed local copy and its selected UUID persist across app restarts; choosing another existing copy or deleting one does not modify the original provider files.

The optional **Inspect selected copy** action checks only a committed copy currently selected by UUID. It reports minimal Content layout or agreement with the user-authored manifest/hash list, and the declared version when present. It does not verify actual game version, ownership, runtime compatibility or JIT, and never changes the Play gate. Results are transient and cleared if a different copy is selected or the launcher reloads.

## Native Files import

The user must confirm rights and explicitly choose files/folders via the system Files picker. The app uses the selected security-scoped URL and coordinated read, copies ordinary visible files into Application Support/SourceImports in its own sandbox, and stores a small local manifest (names/count/date/bytes only). Ordinary import does not persist source URLs, traverse links, extract archives, open app packages, send files anywhere, or load executable code. The separate explicit ZIP action extracts inert bytes of a user-selected classic ZIP (stored or DEFLATE, no password, ZIP64, split volumes or RAR) into private staging after strict path, entry, CRC, output and size checks; cancellation and corruption leave no committed copy. Original file unchanged. App/backup/signing packages are rejected; hidden directory contents are skipped. Each batch is bounded to 20 selections, 20,000 entries, 1 GB and depth 32. An unsuccessful batch is removed; the source is unchanged. Deletion explicitly targets a manifest-verified private copy only.

The displayed metadata is an import receipt, **not** verification of game-file ownership, compatibility, or ability to run the game. Device and simulator runtime/JIT capability must be proven separately by supported means.

Tests exercise ordinary source copies, directory contents, package/symlink refusal, limits, source-preserving deletion, and honest launch readiness. No simulator execution result is implied until a macOS runner actually builds/tests the project.
