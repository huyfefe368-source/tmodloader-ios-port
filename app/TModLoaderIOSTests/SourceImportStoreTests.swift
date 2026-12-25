import Foundation
import CryptoKit
import XCTest
@testable import TModLoaderIOS

final class SourceImportStoreTests: XCTestCase {
    private func fixture() throws -> (base: URL, source: URL, storage: URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("NativeImportTests-" + UUID().uuidString, isDirectory: true)
        let source = base.appendingPathComponent("user-source", isDirectory: true)
        let storage = base.appendingPathComponent("private-storage", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        return (base, source, storage)
    }

    func testCopyListAndDeleteDoNotTouchOriginal() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let original = f.source.appendingPathComponent("sample.cs")
        let bytes = Data("source only".utf8)
        try bytes.write(to: original)
        let store = SourceImportStore(baseDirectory: f.storage)

        let record = try await store.importItems([original])
        XCTAssertEqual(record.names, ["sample.cs"])
        XCTAssertEqual(record.fileCount, 1)
        XCTAssertEqual(record.byteCount, Int64(bytes.count))
        let list = try await store.listImports()
        XCTAssertEqual(list.map(\.id), [record.id])
        let copy = f.storage.appendingPathComponent(record.id.uuidString.lowercased())
            .appendingPathComponent("items/1/sample.cs")
        XCTAssertEqual(try Data(contentsOf: copy), bytes)

        try await store.removeImport(id: record.id)
        let after = try await store.listImports()
        XCTAssertTrue(after.isEmpty)
        XCTAssertEqual(try Data(contentsOf: original), bytes)
    }

    func testFolderCopiesVisibleFilesOnly() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let sub = f.source.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        try Data([1, 2]).write(to: sub.appendingPathComponent("asset.dat"))
        try Data([3]).write(to: f.source.appendingPathComponent(".hidden"))
        let store = SourceImportStore(baseDirectory: f.storage)

        let record = try await store.importItems([f.source])
        XCTAssertEqual(record.fileCount, 1)
        XCTAssertEqual(record.byteCount, 2)
        let copied = f.storage.appendingPathComponent(record.id.uuidString.lowercased())
            .appendingPathComponent("items/1/user-source")
        XCTAssertTrue(FileManager.default.fileExists(atPath: copied.appendingPathComponent("nested/asset.dat").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copied.appendingPathComponent(".hidden").path))
    }

    func testRejectAppPackageAndSymlinkWithoutLeavingBatch() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let store = SourceImportStore(baseDirectory: f.storage)
        let package = f.source.appendingPathComponent("example.ipa")
        try Data([1]).write(to: package)
        do {
            _ = try await store.importItems([package])
            XCTFail("App package must be rejected")
        } catch let error as SourceImportError { XCTAssertEqual(error, .unsupportedPackage) }
        try FileManager.default.removeItem(at: package)

        let outside = f.base.appendingPathComponent("outside.txt")
        try Data([9]).write(to: outside)
        try FileManager.default.createSymbolicLink(at: f.source.appendingPathComponent("link.txt"),
                                                    withDestinationURL: outside)
        do {
            _ = try await store.importItems([f.source])
            XCTFail("Symbolic link must be rejected")
        } catch let error as SourceImportError { XCTAssertEqual(error, .symbolicLink) }
        let list = try await store.listImports()
        XCTAssertTrue(list.isEmpty)
        let remaining = try FileManager.default.contentsOfDirectory(atPath: f.storage.path)
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertEqual(try Data(contentsOf: outside), Data([9]))
    }

    func testByteLimitAndUnknownDeletion() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let source = f.source.appendingPathComponent("too-large.txt")
        try Data([1, 2, 3, 4, 5]).write(to: source)
        let store = SourceImportStore(baseDirectory: f.storage,
                                      limits: ImportLimits(maximumSelections: 2,
                                                           maximumEntries: 10,
                                                           maximumBytes: 4,
                                                           maximumDepth: 2))
        do {
            _ = try await store.importItems([source])
            XCTFail("Budget should be enforced")
        } catch let error as SourceImportError { XCTAssertEqual(error, .limit) }
        do {
            try await store.removeImport(id: UUID())
            XCTFail("Unknown batch should be rejected")
        } catch let error as SourceImportError { XCTAssertEqual(error, .invalidManifest) }
        let list = try await store.listImports()
        XCTAssertTrue(list.isEmpty)
        XCTAssertEqual(try Data(contentsOf: source).count, 5)
    }

    func testSelectionPersistsAndDeletingSelectedCopyClearsOnlySelection() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let a = f.source.appendingPathComponent("a.txt")
        let b = f.source.appendingPathComponent("b.txt")
        try Data([1]).write(to: a)
        try Data([2]).write(to: b)

        let store = SourceImportStore(baseDirectory: f.storage)
        let first = try await store.importItems([a])
        let second = try await store.importItems([b])
        let initial = try await store.selectedImportID()
        XCTAssertNil(initial)

        try await store.selectImport(id: first.id)
        let reopened = SourceImportStore(baseDirectory: f.storage)
        let restored = try await reopened.selectedImportID()
        XCTAssertEqual(restored, first.id)

        do {
            try await reopened.selectImport(id: UUID())
            XCTFail("Unknown batch must not become selected")
        } catch let error as SourceImportError { XCTAssertEqual(error, .invalidManifest) }
        let stillFirst = try await reopened.selectedImportID()
        XCTAssertEqual(stillFirst, first.id)

        try await reopened.selectImport(id: second.id)
        let switched = try await reopened.selectedImportID()
        XCTAssertEqual(switched, second.id)

        try await reopened.removeImport(id: first.id)
        let untouched = try await reopened.selectedImportID()
        XCTAssertEqual(untouched, second.id, "Removing an unrelated batch must not deselect")
        let remaining = try await reopened.listImports()
        XCTAssertEqual(remaining.map(\.id), [second.id])

        try await reopened.removeImport(id: second.id)
        let cleared = try await reopened.selectedImportID()
        XCTAssertNil(cleared)
        XCTAssertEqual(try Data(contentsOf: a), Data([1]))
        XCTAssertEqual(try Data(contentsOf: b), Data([2]))
    }

    func testMissingAndCorruptSelectionFailClosed() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let source = f.source.appendingPathComponent("source.txt")
        try Data([1, 2]).write(to: source)
        let store = SourceImportStore(baseDirectory: f.storage)
        let record = try await store.importItems([source])
        let selection = f.storage.appendingPathComponent("active-selection.json")

        try Data("not a selection".utf8).write(to: selection)
        let corrupt = try await store.selectedImportID()
        XCTAssertNil(corrupt)

        try await store.selectImport(id: record.id)
        let restored = try await store.selectedImportID()
        XCTAssertEqual(restored, record.id)

        // Simulate loss of the app's own copied batch, without touching source.
        try FileManager.default.removeItem(at: f.storage.appendingPathComponent(record.id.uuidString.lowercased()))
        let missing = try await store.selectedImportID()
        XCTAssertNil(missing)
        XCTAssertEqual(try Data(contentsOf: source), Data([1, 2]))
    }

    func testLauncherGateRequiresEveryActualPrerequisiteAndAdapter() {
        let id = UUID()
        let staged = LauncherGate(status: .scaffold, selectedImportID: id,
                                  launchAdapterAvailable: false)
        XCTAssertFalse(staged.canPlay)
        XCTAssertFalse(staged.blockers.contains(.localData))
        XCTAssertTrue(staged.blockers.contains(.gameDataVerification))
        XCTAssertTrue(staged.blockers.contains(.jit))
        XCTAssertTrue(staged.blockers.contains(.launchAdapter))

        // Pure test inputs, not evidence of a real engine or JIT.
        let complete = PortStatus(jitRequired: true, authorizedJitVerified: true,
                                  managedEngineLinked: true, lawfulGameFilesVerified: true,
                                  graphicsBridgeReady: true)
        XCTAssertFalse(LauncherGate(status: complete, selectedImportID: nil,
                                    launchAdapterAvailable: true).canPlay)
        XCTAssertFalse(LauncherGate(status: complete, selectedImportID: id,
                                    launchAdapterAvailable: false).canPlay)
        XCTAssertTrue(LauncherGate(status: complete, selectedImportID: id,
                                   launchAdapterAvailable: true).canPlay)
        XCTAssertFalse(LauncherGate(status: .scaffold, selectedImportID: id,
                                    launchAdapterAvailable: true).canPlay)
    }

    func testInspectOnlySelectedCommittedCopyAndKeepLaunchBlocked() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let content = f.source.appendingPathComponent("Content", isDirectory: true)
        let images = content.appendingPathComponent("Images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        // Pure synthetic bytes test path structure, not any actual game asset.
        try Data([1, 2, 3]).write(to: images.appendingPathComponent("Fixture.xnb"))
        let store = SourceImportStore(baseDirectory: f.storage)
        let record = try await store.importItems([content])
        do {
            _ = try await store.inspectGameData(id: record.id)
            XCTFail("Unselected copy must not be inspected through this actor")
        } catch let error as SourceImportError { XCTAssertEqual(error, .invalidManifest) }

        try await store.selectImport(id: record.id)
        let report = try await store.inspectGameData(id: record.id)
        XCTAssertEqual(report.assessment, .layoutOnly)
        XCTAssertNil(report.declaredVersion)
        XCTAssertFalse(report.ownershipVerified)
        XCTAssertFalse(report.engineCompatibilityVerified)
        XCTAssertFalse(LauncherGate(status: .scaffold, selectedImportID: record.id,
                                    launchAdapterAvailable: false).canPlay)

        try await store.removeImport(id: record.id)
        do {
            _ = try await store.inspectGameData(id: record.id)
            XCTFail("Deleted batch must not be inspected")
        } catch let error as SourceImportError { XCTAssertEqual(error, .invalidManifest) }
        XCTAssertEqual(try Data(contentsOf: images.appendingPathComponent("Fixture.xnb")), Data([1, 2, 3]))
    }

    func testScaffoldDoesNotClaimEngineOrJIT() {
        let s = PortStatus.scaffold
        XCTAssertTrue(s.jitRequired)
        XCTAssertFalse(s.authorizedJitVerified)
        XCTAssertFalse(s.managedEngineLinked)
        XCTAssertFalse(s.lawfulGameFilesVerified)
        XCTAssertFalse(s.graphicsBridgeReady)
        XCTAssertFalse(s.launchReady)
    }
}

// SPDX-License-Identifier: MIT

final class GameDataValidatorTests: XCTestCase {
    private let marker = Data("synthetic-image-fixture-not-real-game-data".utf8)

    private func fixture() throws -> (batch: URL, content: URL, asset: URL) {
        let batch = FileManager.default.temporaryDirectory
            .appendingPathComponent("GameDataFixture-" + UUID().uuidString, isDirectory: true)
        let content = batch.appendingPathComponent("items/1/Content", isDirectory: true)
        let images = content.appendingPathComponent("Images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let asset = images.appendingPathComponent("Fixture.xnb")
        try marker.write(to: asset)
        return (batch, content, asset)
    }

    private func manifest(_ batch: URL, version: String = "1.4.4.9",
                          path: String = "Images/Fixture.xnb",
                          bytes: Data? = nil) throws {
        let data = bytes ?? marker
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let slot = batch.appendingPathComponent("items/2", isDirectory: true)
        try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: false)
        let value: [String: Any] = [
            "schemaVersion": 1, "desktopBaseVersion": version,
            "files": [["path": path, "byteCount": data.count, "sha256": digest]]
        ]
        try JSONSerialization.data(withJSONObject: value).write(to: slot.appendingPathComponent("tml-data.json"))
    }

    func testPlainContentOnlyReportsLayout() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.batch) }
        let report = try GameDataValidator.inspectCopiedBatch(f.batch)
        XCTAssertEqual(report.assessment, .layoutOnly)
        XCTAssertNil(report.declaredVersion)
        XCTAssertEqual(report.fileCount, 1)
        XCTAssertEqual(report.byteCount, Int64(marker.count))
        XCTAssertFalse(report.ownershipVerified)
        XCTAssertFalse(report.engineCompatibilityVerified)
        XCTAssertEqual(try Data(contentsOf: f.asset), marker)
    }

    func testOwnManifestMatchesButDoesNotVerifyOwnership() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.batch) }
        try manifest(f.batch)
        let report = try GameDataValidator.inspectCopiedBatch(f.batch)
        XCTAssertEqual(report.assessment, .manifestMatched)
        XCTAssertEqual(report.declaredVersion, "1.4.4.9")
        XCTAssertEqual(report.expectedVersion, "1.4.4.9")
        XCTAssertFalse(report.ownershipVerified)
        XCTAssertFalse(report.engineCompatibilityVerified)
        XCTAssertEqual(try Data(contentsOf: f.asset), marker)
    }

    func testWrongDeclaredVersionFails() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.batch) }
        try manifest(f.batch, version: "1.4.5.0")
        XCTAssertThrowsError(try GameDataValidator.inspectCopiedBatch(f.batch)) {
            XCTAssertEqual($0 as? GameDataValidationError, .versionMismatch)
        }
    }

    func testMismatchAndUnlistedFileFail() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.batch) }
        try manifest(f.batch)
        try Data(repeating: 1, count: marker.count).write(to: f.asset)
        XCTAssertThrowsError(try GameDataValidator.inspectCopiedBatch(f.batch)) {
            XCTAssertEqual($0 as? GameDataValidationError, .integrityMismatch)
        }
        try marker.write(to: f.asset)
        try marker.write(to: f.content.appendingPathComponent("Extra.xnb"))
        XCTAssertThrowsError(try GameDataValidator.inspectCopiedBatch(f.batch)) {
            XCTAssertEqual($0 as? GameDataValidationError, .fileSetMismatch)
        }
    }

    func testManifestTraversalNeverOpensPath() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.batch) }
        try manifest(f.batch, path: "../Fixture.xnb")
        XCTAssertThrowsError(try GameDataValidator.inspectCopiedBatch(f.batch)) {
            XCTAssertEqual($0 as? GameDataValidationError, .invalidManifest)
        }
    }

    func testRejectUnsupportedFileAndMissingLayout() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.batch) }
        let unsupported = f.content.appendingPathComponent("unexpected.exe")
        try marker.write(to: unsupported)
        XCTAssertThrowsError(try GameDataValidator.inspectCopiedBatch(f.batch)) {
            XCTAssertEqual($0 as? GameDataValidationError, .unsafeEntry)
        }
        try FileManager.default.removeItem(at: unsupported)
        try FileManager.default.removeItem(at: f.asset)
        XCTAssertThrowsError(try GameDataValidator.inspectCopiedBatch(f.batch)) {
            XCTAssertEqual($0 as? GameDataValidationError, .layout)
        }
    }

    func testWrapperIgnoresInertSiblingButNotContentExecutable() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.batch) }
        let wrapper = f.batch.appendingPathComponent("items/1/DesktopInstall", isDirectory: true)
        try FileManager.default.createDirectory(at: wrapper, withIntermediateDirectories: false)
        let moved = wrapper.appendingPathComponent("Content", isDirectory: true)
        try FileManager.default.moveItem(at: f.content, to: moved)
        // Synthetic text file, not a real game executable.
        let inert = wrapper.appendingPathComponent("Terraria.exe")
        try marker.write(to: inert)

        let report = try GameDataValidator.inspectCopiedBatch(f.batch)
        XCTAssertEqual(report.assessment, .layoutOnly)
        XCTAssertEqual(report.fileCount, 1)
        XCTAssertEqual(report.byteCount, Int64(marker.count))
        XCTAssertEqual(try Data(contentsOf: inert), marker)

        let unsupported = moved.appendingPathComponent("unexpected.exe")
        try marker.write(to: unsupported)
        XCTAssertThrowsError(try GameDataValidator.inspectCopiedBatch(f.batch)) {
            XCTAssertEqual($0 as? GameDataValidationError, .unsafeEntry)
        }
    }

    func testRejectLinkAndNoOriginalMutation() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.batch) }
        let outside = f.batch.appendingPathComponent("unselected-fixture")
        try marker.write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: f.content.appendingPathComponent("Link.xnb"), withDestinationURL: outside)
        XCTAssertThrowsError(try GameDataValidator.inspectCopiedBatch(f.batch)) {
            XCTAssertEqual($0 as? GameDataValidationError, .unsafeEntry)
        }
        XCTAssertEqual(try Data(contentsOf: outside), marker)
    }
}
