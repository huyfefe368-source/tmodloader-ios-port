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

// SPDX-License-Identifier: MIT
final class SafeZipImportTests: XCTestCase {
    private struct Piece {
        let path: String
        let data: Data
        var encoded: Data? = nil
        var method: UInt16 = 0
        var flags: UInt16 = 0x0800
        var mode: UInt32 = 0x80000000
        var corruptCRC = false
        var localPath: String? = nil
    }

    private func fixture() throws -> (base: URL, input: URL, storage: URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SafeZipFixture-" + UUID().uuidString, isDirectory: true)
        let input = base.appendingPathComponent("chosen", isDirectory: true)
        let storage = base.appendingPathComponent("private", isDirectory: true)
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        return (base, input, storage)
    }

    private func put16(_ value: UInt16, _ out: inout Data) {
        out.append(UInt8(truncatingIfNeeded: value))
        out.append(UInt8(truncatingIfNeeded: value >> 8))
    }
    private func put32(_ value: UInt32, _ out: inout Data) {
        put16(UInt16(truncatingIfNeeded: value), &out)
        put16(UInt16(truncatingIfNeeded: value >> 16), &out)
    }
    private func fixtureCRC(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1 }
        }
        return ~crc
    }

    // Tiny classic ZIP writer for original fixture bytes only. No proprietary
    // game assets, executable payload, third-party archive, or network input.
    private func zip(_ pieces: [Piece]) -> Data {
        var result = Data()
        var central = Data()
        for p in pieces {
            let path = Data(p.path.utf8)
            let localName = Data((p.localPath ?? p.path).utf8)
            let packed = p.encoded ?? p.data
            let crc = fixtureCRC(p.data) ^ (p.corruptCRC ? 1 : 0)
            let descriptor = p.flags & 8 != 0
            let offset = UInt32(result.count)
            put32(0x04034b50, &result); put16(20, &result)
            put16(p.flags, &result); put16(p.method, &result)
            put16(0, &result); put16(0, &result)
            put32(descriptor ? 0 : crc, &result)
            put32(descriptor ? 0 : UInt32(packed.count), &result)
            put32(descriptor ? 0 : UInt32(p.data.count), &result)
            put16(UInt16(localName.count), &result); put16(0, &result)
            result.append(localName); result.append(packed)
            if descriptor {
                put32(0x08074b50, &result); put32(crc, &result)
                put32(UInt32(packed.count), &result); put32(UInt32(p.data.count), &result)
            }
            put32(0x02014b50, &central); put16(0x0314, &central); put16(20, &central)
            put16(p.flags, &central); put16(p.method, &central)
            put16(0, &central); put16(0, &central); put32(crc, &central)
            put32(UInt32(packed.count), &central); put32(UInt32(p.data.count), &central)
            put16(UInt16(path.count), &central); put16(0, &central); put16(0, &central)
            put16(0, &central); put16(0, &central); put32(p.mode, &central); put32(offset, &central)
            central.append(path)
        }
        let centralOffset = UInt32(result.count)
        result.append(central)
        put32(0x06054b50, &result); put16(0, &result); put16(0, &result)
        put16(UInt16(pieces.count), &result); put16(UInt16(pieces.count), &result)
        put32(UInt32(central.count), &result); put32(centralOffset, &result); put16(0, &result)
        return result
    }

    private func assertNoBatch(_ store: SourceImportStore, storage: URL) async throws {
        let records = try await store.listImports()
        XCTAssertTrue(records.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: storage.path).isEmpty)
    }

    func testStoredZipIsExplicitPrivateCopyAndInspectionWorks() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let original = f.input.appendingPathComponent("owned-fixture.zip")
        let bytes = Data([1, 2, 3])
        let packed = zip([Piece(path: "Content/Images/Fixture.xnb", data: bytes)])
        try packed.write(to: original)
        let store = SourceImportStore(baseDirectory: f.storage)
        let progress = Progress(totalUnitCount: 100)
        let record = try await store.importZip(original, progress: progress)
        XCTAssertEqual(record.names, ["owned-fixture.zip"])
        XCTAssertEqual(record.fileCount, 1)
        XCTAssertEqual(record.byteCount, 3)
        XCTAssertEqual(progress.completedUnitCount, 100)
        let oldSelection = try await store.selectedImportID()
        XCTAssertNil(oldSelection)
        try await store.selectImport(id: record.id)
        let report = try await store.inspectGameData(id: record.id)
        XCTAssertEqual(report.assessment, .layoutOnly)
        XCTAssertFalse(report.ownershipVerified)
        XCTAssertFalse(report.engineCompatibilityVerified)
        let copy = f.storage.appendingPathComponent(record.id.uuidString.lowercased())
            .appendingPathComponent("items/1/Content/Images/Fixture.xnb")
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertEqual(try Data(contentsOf: original), packed)
        try await store.removeImport(id: record.id)
        XCTAssertEqual(try Data(contentsOf: original), packed)
    }

    func testDeflateDescriptorMultiChunkAndInertDesktopSibling() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let raw = Data(String(repeating: "Synthetic archive fixture only.\n", count: 5_000).utf8)
        // Python standard zlib, raw RFC 1951 (wbits=-15), generated entirely
        // from the string above. 160,000 output bytes exercise several chunks.
        let compressed = try XCTUnwrap(Data(base64Encoded:
            "7cnBCYAgAADAf1M4Qcs4QYihEAaikdv3aYy778XVRsmjpnD0VOqTw1nfMXsOd7vWvkXvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++9995777333nvvvffee++99957773//wM="))
        XCTAssertEqual(raw.count, 160_000)
        XCTAssertEqual(compressed.count, 440)
        let inert = Data("text fixture, not an executable".utf8)
        let packed = zip([
            Piece(path: "DesktopInstall/Content/Images/Fixture.xnb", data: raw,
                  encoded: compressed, method: 8, flags: 0x0808),
            Piece(path: "DesktopInstall/Terraria.exe", data: inert)
        ])
        let original = f.input.appendingPathComponent("wrapper.zip")
        try packed.write(to: original)
        let store = SourceImportStore(baseDirectory: f.storage)
        let record = try await store.importZip(original)
        XCTAssertEqual(record.fileCount, 2)
        XCTAssertEqual(record.byteCount, Int64(raw.count + inert.count))
        let wrapper = f.storage.appendingPathComponent(record.id.uuidString.lowercased())
            .appendingPathComponent("items/1/DesktopInstall")
        XCTAssertEqual(try Data(contentsOf: wrapper.appendingPathComponent("Content/Images/Fixture.xnb")), raw)
        XCTAssertEqual(try Data(contentsOf: wrapper.appendingPathComponent("Terraria.exe")), inert)
        try await store.selectImport(id: record.id)
        let report = try await store.inspectGameData(id: record.id)
        XCTAssertEqual(report.assessment, .layoutOnly)
        XCTAssertEqual(report.fileCount, 1)
        XCTAssertEqual(try Data(contentsOf: original), packed)

        // Archive itself fits, but its declared/actual expanded payload exceeds
        // the deliberately small independent test budget.
        let limitedStorage = f.base.appendingPathComponent("small-private", isDirectory: true)
        let limited = SourceImportStore(baseDirectory: limitedStorage, limits:
            ImportLimits(maximumSelections: 1, maximumEntries: 100,
                         maximumBytes: 4096, maximumDepth: 32))
        XCTAssertLessThan(packed.count, 4096)
        do {
            _ = try await limited.importZip(original)
            XCTFail("Expanded size must be bounded before decoding")
        } catch let error as ArchiveImportError { XCTAssertEqual(error, .limit) }
        try await assertNoBatch(limited, storage: limitedStorage)
        XCTAssertEqual(try Data(contentsOf: original), packed)
    }

    func testUnsafePathsLinksAndCaseConflictsLeaveNoBatch() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let store = SourceImportStore(baseDirectory: f.storage)
        let data = Data([1])
        let scenarios: [[Piece]] = [
            [Piece(path: "../outside.xnb", data: data)],
            [Piece(path: "/outside.xnb", data: data)],
            [Piece(path: "Content\\Images\\Fixture.xnb", data: data)],
            [Piece(path: "Content/Link.xnb", data: data, mode: 0xa0000000)],
            [Piece(path: "Content/Images/Fixture.xnb", data: data),
             Piece(path: "content/Images/Other.xnb", data: data)],
            [Piece(path: "Content/Images", data: data),
             Piece(path: "Content/Images/Other.xnb", data: data)]
        ]
        for (i, pieces) in scenarios.enumerated() {
            let original = f.input.appendingPathComponent("invalid-\(i).zip")
            let packed = zip(pieces)
            try packed.write(to: original)
            do {
                _ = try await store.importZip(original)
                XCTFail("Unsafe path/node must be refused")
            } catch let error as ArchiveImportError {
                XCTAssertEqual(error, .unsafeEntry)
            }
            XCTAssertEqual(try Data(contentsOf: original), packed)
            try await assertNoBatch(store, storage: f.storage)
        }
    }

    func testBadCRCTruncationAndLocalNameMismatchDoNotCommit() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let store = SourceImportStore(baseDirectory: f.storage)
        let data = Data([1, 2, 3])
        let path = "Content/Images/A.xnb"
        let scenarios: [(Data, ArchiveImportError)] = [
            (zip([Piece(path: path, data: data, corruptCRC: true)]), .integrity),
            (Data(zip([Piece(path: path, data: data)]).dropLast()), .malformed),
            (zip([Piece(path: path, data: data, localPath: "Content/Images/B.xnb")]), .malformed)
        ]
        for (i, scenario) in scenarios.enumerated() {
            let original = f.input.appendingPathComponent("bad-\(i).zip")
            try scenario.0.write(to: original)
            do {
                _ = try await store.importZip(original)
                XCTFail("Malformed/corrupt ZIP must fail")
            } catch let error as ArchiveImportError { XCTAssertEqual(error, scenario.1) }
            XCTAssertEqual(try Data(contentsOf: original), scenario.0)
            try await assertNoBatch(store, storage: f.storage)
        }
    }

    func testArchiveBudgetsAndImplicitDirectories() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let original = f.input.appendingPathComponent("bounded.zip")
        let packed = zip([Piece(path: "Content/Images/A.xnb", data: Data([1, 2, 3]))])
        try packed.write(to: original)
        let limits = [
            ImportLimits(maximumSelections: 1, maximumEntries: 2, maximumBytes: 1000, maximumDepth: 32),
            ImportLimits(maximumSelections: 1, maximumEntries: 20, maximumBytes: 1000, maximumDepth: 2),
            ImportLimits(maximumSelections: 1, maximumEntries: 20, maximumBytes: 20, maximumDepth: 32)
        ]
        for limit in limits {
            let store = SourceImportStore(baseDirectory: f.storage, limits: limit)
            do {
                _ = try await store.importZip(original)
                XCTFail("Entry/depth/source size budgets must fail")
            } catch let error as ArchiveImportError { XCTAssertEqual(error, .limit) }
            try await assertNoBatch(store, storage: f.storage)
        }
        XCTAssertEqual(try Data(contentsOf: original), packed)
    }

    func testEncryptedAndUnsupportedMethodsFailClosed() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let store = SourceImportStore(baseDirectory: f.storage)
        let original = f.input.appendingPathComponent("unsupported.zip")
        for piece in [
            Piece(path: "Content/Images/A.xnb", data: Data([1]), flags: 0x0801),
            Piece(path: "Content/Images/A.xnb", data: Data([1]), method: 12)
        ] {
            try zip([piece]).write(to: original)
            do {
                _ = try await store.importZip(original)
                XCTFail("Unsupported ZIP form must fail")
            } catch let error as ArchiveImportError { XCTAssertEqual(error, .unsupportedFormat) }
            try await assertNoBatch(store, storage: f.storage)
        }
    }

    func testCancellationPreservesPriorSelectionAndOriginal() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let store = SourceImportStore(baseDirectory: f.storage)
        let other = f.input.appendingPathComponent("existing.txt")
        try Data([7]).write(to: other)
        let older = try await store.importItems([other])
        try await store.selectImport(id: older.id)

        let original = f.input.appendingPathComponent("cancel.zip")
        let packed = zip([Piece(path: "Content/Images/A.xnb", data: Data([1, 2, 3]))])
        try packed.write(to: original)
        let progress = Progress(totalUnitCount: 100)
        progress.cancel()
        do {
            _ = try await store.importZip(original, progress: progress)
            XCTFail("Cancelled ZIP must not commit")
        } catch let error as ArchiveImportError { XCTAssertEqual(error, .cancelled) }
        let selected = try await store.selectedImportID()
        let list = try await store.listImports()
        XCTAssertEqual(selected, older.id)
        XCTAssertEqual(list.map(\.id), [older.id])
        XCTAssertEqual(try Data(contentsOf: original), packed)
        XCTAssertEqual(try Data(contentsOf: other), Data([7]))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: f.storage.path)
            .contains(where: { $0.hasPrefix(".partial-") }))
    }

    func testOrdinaryImportLeavesZipAsInertFile() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let original = f.input.appendingPathComponent("inert.zip")
        let bytes = zip([Piece(path: "Content/Images/A.xnb", data: Data([1]))])
        try bytes.write(to: original)
        let store = SourceImportStore(baseDirectory: f.storage)
        let record = try await store.importItems([original])
        XCTAssertEqual(record.fileCount, 1)
        XCTAssertEqual(record.byteCount, Int64(bytes.count))
        let copy = f.storage.appendingPathComponent(record.id.uuidString.lowercased())
            .appendingPathComponent("items/1/inert.zip")
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertEqual(try Data(contentsOf: original), bytes)
    }
}


// End-to-end view model checks using synthetic user-owned fixture bytes only.
final class ArchiveLauncherViewModelTests: XCTestCase {
    @MainActor
    func testExplicitZIPIntakeSelectsCommittedCopyButKeepsPlayBlocked() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ArchiveLauncherTests-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let archive = base.appendingPathComponent("Fixture.zip")
        // Stored ZIP, containing only Content/Images/Fixture.xnb with [1,2,3].
        // No game asset or executable is present in this synthetic fixture.
        let bytes = try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAAAAAAIQAdgLxVAwAAAAMAAAAaAAAAQ29udGVudC9JbWFnZXMvRml4dHVyZS54bmIBAgNQSwECFAAUAAAAAAAAACEAHYC8VQMAAAADAAAAGgAAAAAAAAAAAAAAAAAAAAAAQ29udGVudC9JbWFnZXMvRml4dHVyZS54bmJQSwUGAAAAAAEAAQBIAAAAOwAAAAAA"))
        try bytes.write(to: archive)
        let storage = base.appendingPathComponent("private-storage", isDirectory: true)
        let store = SourceImportStore(baseDirectory: storage)
        let model = ImportViewModel(store: store)
        await model.reload()
        XCTAssertTrue(model.records.isEmpty)

        await model.importArchive([archive])
        let selected = try XCTUnwrap(model.selectedRecord)
        XCTAssertFalse(model.isBusy)
        XCTAssertFalse(model.isImportingArchive)
        XCTAssertFalse(model.archiveCancellationRequested)
        XCTAssertEqual(model.records.map(\.id), [selected.id])
        XCTAssertEqual(try Data(contentsOf: archive), bytes)
        XCTAssertFalse(model.launchGate.canPlay)
        XCTAssertTrue(model.launchGate.blockers.contains(.jit))
        XCTAssertTrue(model.launchGate.blockers.contains(.managedEngine))
        XCTAssertTrue(model.launchGate.blockers.contains(.gameDataVerification))
        XCTAssertTrue(model.launchGate.blockers.contains(.graphics))
        XCTAssertTrue(model.launchGate.blockers.contains(.launchAdapter))

        await model.inspectSelectedData()
        XCTAssertEqual(model.inspection?.assessment, .layoutOnly)
        XCTAssertFalse(model.launchGate.canPlay)

        let restored = ImportViewModel(store: SourceImportStore(baseDirectory: storage))
        await restored.reload()
        XCTAssertEqual(restored.selectedRecord?.id, selected.id)
        XCTAssertFalse(restored.launchGate.canPlay)
    }

    @MainActor
    func testInvalidZIPIntakePreservesPriorSelectionAndDoesNotAutoExtractNormalImport() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ArchiveLauncherTests-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let archive = base.appendingPathComponent("Invalid.zip")
        let bytes = Data("not a ZIP archive".utf8)
        try bytes.write(to: archive)
        let storage = base.appendingPathComponent("private-storage", isDirectory: true)
        let store = SourceImportStore(baseDirectory: storage)
        let model = ImportViewModel(store: store)

        // Ordinary import remains an inert copy, even for ZIP-named files.
        await model.importItems([archive])
        let previous = try XCTUnwrap(model.selectedRecord)
        XCTAssertEqual(previous.names, ["Invalid.zip"])
        await model.importArchive([archive])
        XCTAssertEqual(model.selectedRecord?.id, previous.id)
        XCTAssertEqual(model.records.map(\.id), [previous.id])
        XCTAssertFalse(model.isBusy)
        XCTAssertFalse(model.isImportingArchive)
        XCTAssertFalse(model.archiveCancellationRequested)
        XCTAssertNotNil(model.feedback)
        XCTAssertFalse(model.launchGate.canPlay)
        let persisted = try await store.selectedImportID()
        XCTAssertEqual(persisted, previous.id)
        XCTAssertEqual(try Data(contentsOf: archive), bytes)

        await model.importArchive([])
        await model.importArchive([archive, archive])
        model.cancelArchiveImport() // no-op outside an extraction operation
        XCTAssertEqual(model.selectedRecord?.id, previous.id)
        XCTAssertFalse(model.archiveCancellationRequested)
        XCTAssertFalse(model.launchGate.canPlay)
    }
}
