import Foundation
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
