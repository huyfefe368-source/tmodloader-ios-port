import Foundation
import CryptoKit
import Compression

struct ImportedSource: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let importedAt: Date
    let names: [String]
    let fileCount: Int
    let byteCount: Int64
}

// Store just the UUID of a committed copy within the app sandbox.
private struct ActiveImportSelection: Codable {
    let id: UUID
}

struct ImportLimits: Sendable {
    let maximumSelections: Int
    let maximumEntries: Int
    let maximumBytes: Int64
    let maximumDepth: Int

    static let standard = ImportLimits(
        maximumSelections: 20, maximumEntries: 20_000,
        maximumBytes: 1_000_000_000, maximumDepth: 32
    )
}

enum SourceImportError: LocalizedError, Equatable {
    case emptySelection, notLocalFile, unsupportedPackage, symbolicLink
    case invalidName, outOfSelection, unsupportedFile, selfImport
    case limit, unreadable, invalidManifest

    var errorDescription: String? {
        switch self {
        case .emptySelection: return "Chưa chọn tệp hoặc thư mục."
        case .notLocalFile: return "Chỉ hỗ trợ tệp được chọn trong ứng dụng Tệp."
        case .unsupportedPackage: return "Không nhập IPA, gói ứng dụng, bản sao lưu ứng dụng hoặc hồ sơ ký mã."
        case .symbolicLink: return "Không nhập liên kết tượng trưng."
        case .invalidName: return "Tên tệp không hợp lệ."
        case .outOfSelection: return "Tệp nằm ngoài thư mục đã chọn."
        case .unsupportedFile: return "Chỉ sao chép tệp thông thường và thư mục."
        case .selfImport: return "Không thể nhập lại vùng lưu trữ riêng của ứng dụng."
        case .limit: return "Bản nhập vượt giới hạn số tệp/thư mục, dung lượng hoặc độ sâu."
        case .unreadable: return "Không thể đọc hoặc sao chép mục đã chọn."
        case .invalidManifest: return "Bản sao nhập không hợp lệ."
        }
    }
}

private struct ImportBudget: Sendable {
    var entries = 0
    var files = 0
    var bytes: Int64 = 0

    mutating func visit(depth: Int, limits: ImportLimits) throws {
        guard depth <= limits.maximumDepth, entries < limits.maximumEntries else {
            throw SourceImportError.limit
        }
        entries += 1
    }

    mutating func addFile(size: Int64, limits: ImportLimits) throws {
        guard size >= 0, bytes <= limits.maximumBytes,
              size <= limits.maximumBytes - bytes else { throw SourceImportError.limit }
        files += 1
        bytes += size
    }
}

/// Ordinary import copies only explicit Files-picker selections; it never
/// extracts archives. The separate explicit ZIP import extracts inert bytes
/// into private staging. No app-container search or code execution, and
/// original files are never moved or deleted.
actor SourceImportStore {
    private let directoryOverride: URL?
    private let limits: ImportLimits

    init(baseDirectory: URL? = nil, limits: ImportLimits = .standard) {
        self.directoryOverride = baseDirectory
        self.limits = limits
    }

    private func root() throws -> URL {
        let fm = FileManager.default
        let directory: URL
        if let directoryOverride {
            directory = directoryOverride
        } else {
            directory = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                   appropriateFor: nil, create: true)
                .appendingPathComponent("SourceImports", isDirectory: true)
        }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    // These are tiny app-owned metadata documents, never provider content.
    // Do not follow a symlink or load an unbounded/corrupt JSON document.
    private func readMetadata<T: Decodable>(_ type: T.Type, at url: URL,
                                             maximumBytes: Int) -> T? {
        guard (try? TransferEngine.fileType(url)) == .typeRegular,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              size > 0, size <= Int64(maximumBytes),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximumBytes + 1),
              data.count <= maximumBytes else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func listImports() throws -> [ImportedSource] {
        let directory = try root()
        let fm = FileManager.default
        let children = try fm.contentsOfDirectory(at: directory,
                                                   includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles])
        return children.compactMap { child -> ImportedSource? in
            let items = child.appendingPathComponent("items", isDirectory: true)
            guard let id = UUID(uuidString: child.lastPathComponent),
                  child.lastPathComponent == id.uuidString.lowercased(),
                  TransferEngine.isWithin(child, root: directory),
                  (try? TransferEngine.fileType(child)) == .typeDirectory,
                  TransferEngine.isWithin(items, root: child),
                  (try? TransferEngine.fileType(items)) == .typeDirectory,
                  let record = readMetadata(ImportedSource.self,
                                            at: child.appendingPathComponent("manifest.json"),
                                            maximumBytes: 65_536),
                  record.id == id else { return nil }
            return record
        }.sorted { $0.importedAt > $1.importedAt }
    }

    private func selectionURL(in directory: URL) -> URL {
        directory.appendingPathComponent("active-selection.json", isDirectory: false)
    }

    private func readSelection(in directory: URL) -> UUID? {
        guard let selection = readMetadata(ActiveImportSelection.self,
                                           at: selectionURL(in: directory), maximumBytes: 1_024)
        else { return nil }
        return selection.id
    }

    /// Restore only a selection whose manifest still exists in our sandbox.
    /// Never maintain access to the original Files/Drive provider URL.
    func selectedImportID() throws -> UUID? {
        let directory = try root()
        guard let id = readSelection(in: directory) else { return nil }
        let available = try listImports()
        return available.contains(where: { $0.id == id }) ? id : nil
    }

    /// Choose a committed private copy, not an arbitrary path or remote URL.
    func selectImport(id: UUID?) throws {
        let directory = try root()
        let url = selectionURL(in: directory)
        if let id {
            let available = try listImports()
            guard available.contains(where: { $0.id == id }) else {
                throw SourceImportError.invalidManifest
            }
            try JSONEncoder().encode(ActiveImportSelection(id: id))
                .write(to: url, options: .atomic)
        } else if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Inspect only the current manifest-verified private copy. The
    /// validator never receives a picker URL or caller-supplied path.
    func inspectGameData(id: UUID) throws -> GameDataInspection {
        guard let active = try selectedImportID(), active == id else {
            throw SourceImportError.invalidManifest
        }
        let directory = try root()
        let batch = directory.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
        guard TransferEngine.isWithin(batch, root: directory),
              (try? TransferEngine.fileType(batch)) == .typeDirectory else {
            throw SourceImportError.invalidManifest
        }
        return try GameDataValidator.inspectCopiedBatch(batch)
    }

    func importItems(_ selected: [URL]) throws -> ImportedSource {
        guard !selected.isEmpty else { throw SourceImportError.emptySelection }
        guard selected.count <= limits.maximumSelections else { throw SourceImportError.limit }

        let fm = FileManager.default
        let directory = try root()
        let id = UUID()
        let identifier = id.uuidString.lowercased()
        let staging = directory.appendingPathComponent(".partial-" + identifier, isDirectory: true)
        let final = directory.appendingPathComponent(identifier, isDirectory: true)
        let items = staging.appendingPathComponent("items", isDirectory: true)
        try fm.createDirectory(at: items, withIntermediateDirectories: true)
        var committed = false
        defer { if !committed { try? fm.removeItem(at: staging) } }

        var budget = ImportBudget()
        var names: [String] = []
        for (index, source) in selected.enumerated() {
            guard source.isFileURL else { throw SourceImportError.notLocalFile }
            let name = try TransferEngine.safeName(source.lastPathComponent)
            let slot = items.appendingPathComponent(String(index + 1), isDirectory: true)
            try fm.createDirectory(at: slot, withIntermediateDirectories: true)
            let destination = slot.appendingPathComponent(name)
            budget = try TransferEngine.coordinatedCopy(
                source: source, destination: destination, storageRoot: directory,
                startingBudget: budget, limits: limits
            )
            names.append(name)
        }
        let record = ImportedSource(id: id, importedAt: Date(), names: names,
                                    fileCount: budget.files, byteCount: budget.bytes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: staging.appendingPathComponent("manifest.json"),
                                         options: .atomic)
        try fm.moveItem(at: staging, to: final)
        committed = true
        return record
    }

    /// Delete only a manifest-verified batch in this app's private storage.
    /// No original picker URL is persisted or available to this method.
    func removeImport(id: UUID) throws {
        let directory = try root()
        let destination = directory.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
        guard TransferEngine.isWithin(destination, root: directory),
              (try? TransferEngine.fileType(destination)) == .typeDirectory,
              let record = readMetadata(ImportedSource.self,
                                        at: destination.appendingPathComponent("manifest.json"),
                                        maximumBytes: 65_536),
              record.id == id else { throw SourceImportError.invalidManifest }
        try FileManager.default.removeItem(at: destination)
        // A stale selection is never eligible. Clear the local preference
        // best-effort; even if that fails, selectedImportID checks manifests.
        if readSelection(in: directory) == id {
            try? FileManager.default.removeItem(at: selectionURL(in: directory))
        }
    }
}

private enum TransferEngine {
    /// These app/backup packages are outside this source-import workflow.
    private static let blockedExtensions: Set<String> = [
        "ipa", "app", "appex", "mobileprovision", "provisionprofile", "imazingapp",
        "dmg", "pkg"
    ]

    static func safeName(_ name: String) throws -> String {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
              !name.contains("\0"), name.utf8.count <= 255 else {
            throw SourceImportError.invalidName
        }
        let ext = (name as NSString).pathExtension.lowercased()
        guard !blockedExtensions.contains(ext) else { throw SourceImportError.unsupportedPackage }
        return name
    }

    static func fileType(_ url: URL) throws -> FileAttributeType {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let type = attributes[.type] as? FileAttributeType else {
            throw SourceImportError.unsupportedFile
        }
        return type
    }

    static func isWithin(_ child: URL, root: URL) -> Bool {
        let c = child.resolvingSymlinksInPath().standardizedFileURL.path
        let r = root.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = r.hasSuffix("/") ? r : r + "/"
        return c == r || c.hasPrefix(prefix)
    }

    static func coordinatedCopy(source: URL, destination: URL, storageRoot: URL,
                                startingBudget: ImportBudget, limits: ImportLimits) throws -> ImportBudget {
#if os(iOS) || os(macOS)
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var outcome: Result<ImportBudget, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: source, options: [], error: &coordinationError) { permitted in
            outcome = Result {
                try copySelected(source: permitted, destination: destination,
                                 storageRoot: storageRoot, startingBudget: startingBudget,
                                 limits: limits)
            }
        }
        if coordinationError != nil { throw SourceImportError.unreadable }
        guard let outcome else { throw SourceImportError.unreadable }
        return try outcome.get()
#else
        return try copySelected(source: source, destination: destination,
                                storageRoot: storageRoot, startingBudget: startingBudget,
                                limits: limits)
#endif
    }

    private static func copySelected(source: URL, destination: URL, storageRoot: URL,
                                     startingBudget: ImportBudget, limits: ImportLimits) throws -> ImportBudget {
        // Avoid recursive import of our own staging tree or a parent containing it.
        guard !isWithin(source, root: storageRoot), !isWithin(storageRoot, root: source) else {
            throw SourceImportError.selfImport
        }
        var budget = startingBudget
        try copyEntry(source, to: destination, selectedRoot: source,
                      depth: 0, budget: &budget, limits: limits)
        return budget
    }

    private static func regularSize(_ url: URL) throws -> Int64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = (attributes[.size] as? NSNumber)?.int64Value, size >= 0 else {
            throw SourceImportError.unreadable
        }
        return size
    }

    private static func copyEntry(_ source: URL, to destination: URL, selectedRoot: URL,
                                  depth: Int, budget: inout ImportBudget, limits: ImportLimits) throws {
        _ = try safeName(source.lastPathComponent)
        try budget.visit(depth: depth, limits: limits)
        let fm = FileManager.default
        let type = try fileType(source)
        guard type != .typeSymbolicLink else { throw SourceImportError.symbolicLink }
        guard isWithin(source, root: selectedRoot) else { throw SourceImportError.outOfSelection }

        if type == .typeDirectory {
            try fm.createDirectory(at: destination, withIntermediateDirectories: false)
            let children = try fm.contentsOfDirectory(at: source,
                                                      includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles])
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for child in children {
                let name = try safeName(child.lastPathComponent)
                try copyEntry(child, to: destination.appendingPathComponent(name),
                              selectedRoot: selectedRoot, depth: depth + 1,
                              budget: &budget, limits: limits)
            }
        } else if type == .typeRegular {
            let expected = try regularSize(source)
            guard expected <= limits.maximumBytes - budget.bytes else {
                throw SourceImportError.limit
            }
            try fm.copyItem(at: source, to: destination)
            // Account for the actual private copy, not only provider metadata.
            guard try fileType(destination) == .typeRegular else {
                throw SourceImportError.unsupportedFile
            }
            try budget.addFile(size: regularSize(destination), limits: limits)
        } else {
            throw SourceImportError.unsupportedFile
        }
    }
}

// SPDX-License-Identifier: MIT

enum GameDataAssessment: String, Codable, Equatable, Sendable {
    case layoutOnly
    case manifestMatched
}

struct GameDataInspection: Codable, Equatable, Sendable {
    let assessment: GameDataAssessment
    let declaredVersion: String?
    let expectedVersion: String
    let fileCount: Int
    let byteCount: Int64
    // Neither layout nor a user-authored hash list proves these conditions.
    var ownershipVerified: Bool { false }
    var engineCompatibilityVerified: Bool { false }
}

enum GameDataValidationError: LocalizedError, Equatable {
    case layout, unsafeEntry, limit, invalidManifest, versionMismatch
    case fileSetMismatch, integrityMismatch, unreadable

    var errorDescription: String? {
        switch self {
        case .layout: return "Cần đúng một thư mục Content chứa dữ liệu ảnh XNB; chỉ chọn dữ liệu mà anh có quyền sử dụng."
        case .unsafeEntry: return "Bản sao chứa đường dẫn, liên kết, gói hoặc loại tệp không được hỗ trợ."
        case .limit: return "Dữ liệu vượt giới hạn kiểm tra cục bộ."
        case .invalidManifest: return "Danh mục tml-data.json không đúng cấu trúc."
        case .versionMismatch: return "Phiên bản nền xây dựng khai báo không khớp 1.4.4.9 trong bản ghim."
        case .fileSetMismatch: return "Danh mục và các tệp thực tế không trùng khớp."
        case .integrityMismatch: return "Dung lượng hoặc mã kiểm tra SHA-256 không khớp."
        case .unreadable: return "Không thể kiểm tra bản sao cục bộ."
        }
    }
}

/// Read-only inspection of an already committed, actor-owned private import.
/// Call only with a UUID resolved from SourceImportStore's validated records.
/// No caller-provided relative path is ever used to open a file; manifests are
/// compared against actual enumerated paths, not followed as instructions.
enum GameDataValidator {
    static let expectedDesktopVersion = "1.4.4.9"
    private static let manifestName = "tml-data.json"
    private static let maxEntries = 20_000
    private static let maxBytes: Int64 = 1_000_000_000
    private static let maxManifestBytes: Int64 = 5_000_000
    private static let maxDepth = 32
    private static let dataExtensions: Set<String> = [
        "xnb", "png", "jpg", "jpeg", "bmp", "wav", "ogg", "mp3", "flac",
        "ttf", "otf"
    ]
    private static let blockedSuffixes: Set<String> = [
        "app", "ipa", "appex", "exe", "dll", "dylib", "so", "tmod", "zip",
        "rar", "7z", "pkg", "dmg", "mobileprovision", "provisionprofile"
    ]

    private struct Entry {
        let url: URL
        let bytes: Int64
    }

    private struct Manifest: Decodable {
        struct File: Decodable {
            let path: String
            let byteCount: Int64
            let sha256: String
        }
        let schemaVersion: Int
        let desktopBaseVersion: String
        let files: [File]
    }

    static func inspectCopiedBatch(_ batchDirectory: URL) throws -> GameDataInspection {
        do { return try inspect(batchDirectory) }
        catch let error as GameDataValidationError { throw error }
        catch { throw GameDataValidationError.unreadable }
    }

    private static func inspect(_ batch: URL) throws -> GameDataInspection {
        guard batch.isFileURL, try type(batch) == .typeDirectory else {
            throw GameDataValidationError.layout
        }
        let items = batch.appendingPathComponent("items", isDirectory: true)
        let slots = try children(items, within: batch)
        guard (1...20).contains(slots.count),
              Set(slots.map(\.lastPathComponent)) == Set((1...slots.count).map { String($0) }) else {
            throw GameDataValidationError.layout
        }

        var content: URL?
        var manifest: URL?
        func collect(_ url: URL) throws {
            let name = url.lastPathComponent
            let kind = try type(url)
            if name == "Content", kind == .typeDirectory, content == nil {
                content = url
            } else if name == manifestName, kind == .typeRegular, manifest == nil {
                manifest = url
            } else {
                throw GameDataValidationError.layout
            }
        }

        for slot in slots {
            let selections = try children(slot, within: batch)
            guard selections.count == 1, let selected = selections.first else {
                throw GameDataValidationError.layout
            }
            let name = selected.lastPathComponent
            if name == "Content" || name == manifestName {
                try collect(selected)
            } else if try type(selected) == .typeDirectory {
                // A full private desktop install wrapper may contain inert
                // siblings. Inspect their names/types/containment only; never
                // open, hash, recurse into, or execute those sibling items.
                let nested = try children(selected, within: batch)
                let candidates = nested.filter {
                    let name = $0.lastPathComponent
                    return name.lowercased() == "content" || name.lowercased() == manifestName
                }
                guard candidates.contains(where: { $0.lastPathComponent == "Content" }) else {
                    throw GameDataValidationError.layout
                }
                // Case variants and multiple recognized candidates fail
                // rather than selecting an ambiguous Content directory.
                for child in candidates { try collect(child) }
            } else {
                throw GameDataValidationError.layout
            }
        }
        guard let root = content else { throw GameDataValidationError.layout }

        var visited = 0
        var total: Int64 = 0
        var foldedPaths = Set<String>()
        var assets: [String: Entry] = [:]

        func walk(_ folder: URL, components: [String]) throws {
            guard components.count < maxDepth else { throw GameDataValidationError.limit }
            for url in try children(folder, within: root) {
                guard visited < maxEntries else { throw GameDataValidationError.limit }
                visited += 1
                let name = url.lastPathComponent
                let pathComponents = components + [name]
                let path = pathComponents.joined(separator: "/")
                let folded = path.precomposedStringWithCanonicalMapping.lowercased()
                guard path.utf8.count <= 4096, foldedPaths.insert(folded).inserted else {
                    throw GameDataValidationError.unsafeEntry
                }
                switch try type(url) {
                case .typeDirectory:
                    guard !blockedSuffixes.contains(url.pathExtension.lowercased()) else {
                        throw GameDataValidationError.unsafeEntry
                    }
                    try walk(url, components: pathComponents)
                case .typeRegular:
                    guard dataExtensions.contains(url.pathExtension.lowercased()) else {
                        throw GameDataValidationError.unsafeEntry
                    }
                    let size = try sizeOf(url)
                    guard size > 0, size <= maxBytes - total else {
                        throw GameDataValidationError.limit
                    }
                    total += size
                    assets[path] = Entry(url: url, bytes: size)
                default:
                    throw GameDataValidationError.unsafeEntry
                }
            }
        }

        try walk(root, components: [])
        // The pinned upstream TMLContentManager enumerates Content/Images/*.xnb.
        // This is only a minimal recognizable layout, not a complete asset set.
        guard assets.keys.contains(where: { $0.hasPrefix("Images/") && $0.lowercased().hasSuffix(".xnb") }) else {
            throw GameDataValidationError.layout
        }

        guard let manifest else {
            return GameDataInspection(assessment: .layoutOnly, declaredVersion: nil,
                                      expectedVersion: expectedDesktopVersion,
                                      fileCount: assets.count, byteCount: total)
        }
        let document = try readManifest(manifest)
        guard document.desktopBaseVersion == expectedDesktopVersion else {
            throw GameDataValidationError.versionMismatch
        }
        guard document.files.count == assets.count else {
            throw GameDataValidationError.fileSetMismatch
        }

        // Validate the complete declared set before hashing any large file.
        var expected: [String: Manifest.File] = [:]
        for file in document.files {
            let pieces = file.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard !pieces.isEmpty, pieces.count <= maxDepth,
                  file.path.utf8.count <= 4096, pieces.allSatisfy(validComponent),
                  file.byteCount > 0, file.byteCount <= maxBytes,
                  file.sha256.utf8.count == 64,
                  file.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  expected.updateValue(file, forKey: file.path) == nil else {
                throw GameDataValidationError.invalidManifest
            }
        }
        guard Set(expected.keys) == Set(assets.keys) else {
            throw GameDataValidationError.fileSetMismatch
        }
        for (path, entry) in assets {
            guard let file = expected[path], entry.bytes == file.byteCount,
                  try hash(entry, within: root) == file.sha256 else {
                throw GameDataValidationError.integrityMismatch
            }
        }
        return GameDataInspection(assessment: .manifestMatched,
                                  declaredVersion: document.desktopBaseVersion,
                                  expectedVersion: expectedDesktopVersion,
                                  fileCount: assets.count, byteCount: total)
    }

    private static func validComponent(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.utf8.count <= 255 &&
            !name.contains("/") && !name.contains("\\") && !name.contains(":") &&
            !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    private static func type(_ url: URL) throws -> FileAttributeType {
        let values = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let kind = values[.type] as? FileAttributeType,
              kind == .typeDirectory || kind == .typeRegular else {
            throw GameDataValidationError.unsafeEntry
        }
        return kind
    }

    private static func sizeOf(_ url: URL) throws -> Int64 {
        let values = try FileManager.default.attributesOfItem(atPath: url.path)
        guard values[.type] as? FileAttributeType == .typeRegular,
              let size = (values[.size] as? NSNumber)?.int64Value, size >= 0 else {
            throw GameDataValidationError.unsafeEntry
        }
        return size
    }

    private static func within(_ url: URL, root: URL) -> Bool {
        let r = root.resolvingSymlinksInPath().standardizedFileURL.path
        let u = url.resolvingSymlinksInPath().standardizedFileURL.path
        return u == r || u.hasPrefix(r.hasSuffix("/") ? r : r + "/")
    }

    private static func children(_ folder: URL, within root: URL) throws -> [URL] {
        guard within(folder, root: root), try type(folder) == .typeDirectory else {
            throw GameDataValidationError.unsafeEntry
        }
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        guard urls.count <= maxEntries else { throw GameDataValidationError.limit }
        for child in urls {
            guard validComponent(child.lastPathComponent), within(child, root: root) else {
                throw GameDataValidationError.unsafeEntry
            }
            _ = try type(child)
        }
        return urls
    }

    private static func readManifest(_ url: URL) throws -> Manifest {
        let size = try sizeOf(url)
        guard size > 0, size <= maxManifestBytes else { throw GameDataValidationError.limit }
        let data = try Data(contentsOf: url)
        guard data.count == Int(size), data.count <= Int(maxManifestBytes) else {
            throw GameDataValidationError.invalidManifest
        }
        do {
            // Strict field names; no instructions, URLs, executable or ownership
            // fields. JSONDecoder enforces value types; duplicate paths fail.
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  Set(object.keys) == ["schemaVersion", "desktopBaseVersion", "files"],
                  let rows = object["files"] as? [[String: Any]],
                  rows.count > 0, rows.count <= maxEntries,
                  rows.allSatisfy({ Set($0.keys) == ["path", "byteCount", "sha256"] }) else {
                throw GameDataValidationError.invalidManifest
            }
            let document = try JSONDecoder().decode(Manifest.self, from: data)
            guard document.schemaVersion == 1 else { throw GameDataValidationError.invalidManifest }
            return document
        } catch { throw GameDataValidationError.invalidManifest }
    }

    private static func hash(_ entry: Entry, within root: URL) throws -> String {
        guard within(entry.url, root: root), try sizeOf(entry.url) == entry.bytes else {
            throw GameDataValidationError.integrityMismatch
        }
        let handle = try FileHandle(forReadingFrom: entry.url)
        defer { try? handle.close() }
        var hash = SHA256()
        var seen: Int64 = 0
        while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty {
            guard Int64(chunk.count) <= entry.bytes - seen else {
                throw GameDataValidationError.integrityMismatch
            }
            seen += Int64(chunk.count)
            hash.update(data: chunk)
        }
        guard seen == entry.bytes, try sizeOf(entry.url) == entry.bytes else {
            throw GameDataValidationError.integrityMismatch
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// SPDX-License-Identifier: MIT
// Strict classic ZIP intake, using Apple's public raw-DEFLATE implementation.

enum ArchiveImportError: LocalizedError, Equatable {
    case unsupportedFormat, malformed, unsafeEntry, limit, integrity, cancelled, unreadable

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: return "Chỉ hỗ trợ ZIP thường (lưu trữ/Deflate), không mật khẩu, không ZIP64 hoặc nhiều phần. RAR/7z chưa hỗ trợ."
        case .malformed: return "Cấu trúc ZIP không hợp lệ hoặc không đầy đủ."
        case .unsafeEntry: return "ZIP chứa đường dẫn, liên kết, gói hoặc tên mục không an toàn."
        case .limit: return "ZIP vượt giới hạn dung lượng, độ nén, số mục hoặc độ sâu."
        case .integrity: return "Dữ liệu giải nén không khớp dung lượng hoặc CRC."
        case .cancelled: return "Đã hủy nhập ZIP; không tạo bản sao mới."
        case .unreadable: return "Không thể đọc hoặc lưu bản sao ZIP cục bộ."
        }
    }
}

extension SourceImportStore {
    /// Explicitly selected local Files-provider ZIP only. Never auto-selects,
    /// executes input, searches another app, or modifies the original.
    func importZip(_ source: URL, progress: Progress? = nil) throws -> ImportedSource {
        do {
            return try importCheckedZip(source, progress: progress)
        } catch let error as ArchiveImportError {
            throw error
        } catch {
            throw ArchiveImportError.unreadable
        }
    }

    private func importCheckedZip(_ source: URL, progress: Progress?) throws -> ImportedSource {
        progress?.totalUnitCount = 100
        progress?.completedUnitCount = 0
        try SafeZip.checkCancellation(progress)
        guard limits.maximumSelections >= 1 else { throw ArchiveImportError.limit }
        guard source.isFileURL, source.pathExtension.lowercased() == "zip" else {
            throw ArchiveImportError.unsupportedFormat
        }
        let name = source.lastPathComponent
        guard SafeZip.validName(name), (try? TransferEngine.safeName(name)) != nil else {
            throw ArchiveImportError.unsafeEntry
        }

        let fm = FileManager.default
        let directory = try root()
        let id = UUID()
        let identifier = id.uuidString.lowercased()
        let staging = directory.appendingPathComponent(".partial-" + identifier, isDirectory: true)
        let final = directory.appendingPathComponent(identifier, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        var committed = false
        defer { if !committed { try? fm.removeItem(at: staging) } }

        let snapshot = staging.appendingPathComponent(".zip-input")
        let expanded = staging.appendingPathComponent(".zip-expanded", isDirectory: true)
        let slot = staging.appendingPathComponent("items/1", isDirectory: true)
        let compressedBytes = try SafeZip.coordinatedSnapshot(
            source, at: snapshot, storageRoot: directory, limits: limits, progress: progress)
        try SafeZip.checkCancellation(progress)
        try fm.createDirectory(at: expanded, withIntermediateDirectories: false)
        let summary = try SafeZip.extractSnapshot(
            snapshot, compressedBytes: compressedBytes, to: expanded, limits: limits, progress: progress)
        try SafeZip.checkCancellation(progress)

        // Preserve one top-level folder as the selected folder. If the archive
        // contains several root entries, keep them under one private wrapper.
        // This matches the existing GameDataValidator's direct Content/wrapper
        // workflow; it does not invent a missing Content layout.
        try fm.createDirectory(at: slot, withIntermediateDirectories: true)
        let top = try fm.contentsOfDirectory(at: expanded, includingPropertiesForKeys: nil)
        if top.count == 1, let only = top.first,
           try TransferEngine.fileType(only) == .typeDirectory {
            try fm.moveItem(at: only, to: slot.appendingPathComponent(only.lastPathComponent))
            try fm.removeItem(at: expanded)
        } else {
            try fm.moveItem(at: expanded, to: slot.appendingPathComponent("ZIP-source", isDirectory: true))
        }
        try fm.removeItem(at: snapshot)
        let record = ImportedSource(id: id, importedAt: Date(), names: [name],
                                    fileCount: summary.files, byteCount: summary.bytes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)
        try SafeZip.checkCancellation(progress)
        try fm.moveItem(at: staging, to: final)
        committed = true
        progress?.completedUnitCount = 100
        return record
    }
}

private enum SafeZip {
    private static let chunkSize = 65_536
    private static let maximumCentralBytes: UInt64 = 32_000_000
    private static let allowedFlags: UInt16 = 0x080e // deflate options, descriptor, UTF-8
    private static let localSignature: UInt32 = 0x04034b50
    private static let centralSignature: UInt32 = 0x02014b50
    private static let endSignature: UInt32 = 0x06054b50
    private static let descriptorSignature: UInt32 = 0x08074b50

    private struct Row {
        let components: [String]
        let directory: Bool
        let nameBytes: Data
        let flags: UInt16
        let method: UInt16
        let crc: UInt32
        let compressed: UInt64
        let expanded: UInt64
        let localOffset: UInt64
        var dataOffset: UInt64 = 0
        var localEnd: UInt64 = 0
    }
    private struct Node {
        let path: String
        let directory: Bool
        var explicit: Bool
    }
    struct Summary {
        let files: Int
        let bytes: Int64
    }

    static func checkCancellation(_ progress: Progress?) throws {
        if progress?.isCancelled == true || Task<Never, Never>.isCancelled {
            throw ArchiveImportError.cancelled
        }
    }

    static func validName(_ part: String) -> Bool {
        guard !part.isEmpty, !part.hasPrefix("."), !part.hasSuffix("."),
              part.utf8.count <= 255, !part.contains("/"), !part.contains("\\"),
              !part.contains(":"), part == part.trimmingCharacters(in: .whitespacesAndNewlines),
              !part.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            return false
        }
        // Preserve normal import package restrictions; archive files are inert
        // (including ordinary desktop exe/dll siblings), never recursively opened.
        return (try? TransferEngine.safeName(part)) != nil
    }

    private static func byteCount(_ url: URL) throws -> Int64 {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              let size = (attrs[.size] as? NSNumber)?.int64Value, size >= 0 else {
            throw ArchiveImportError.unsafeEntry
        }
        return size
    }

    static func coordinatedSnapshot(_ source: URL, at destination: URL, storageRoot: URL,
                                    limits: ImportLimits, progress: Progress?) throws -> Int64 {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Int64, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: source, options: [], error: &coordinationError) { readable in
            result = Result {
                try snapshot(readable, at: destination, storageRoot: storageRoot,
                             limits: limits, progress: progress)
            }
        }
        if coordinationError != nil { throw ArchiveImportError.unreadable }
        guard let result else { throw ArchiveImportError.unreadable }
        return try result.get()
    }

    private static func snapshot(_ source: URL, at destination: URL, storageRoot: URL,
                                 limits: ImportLimits, progress: Progress?) throws -> Int64 {
        try checkCancellation(progress)
        guard source.isFileURL, try TransferEngine.fileType(source) == .typeRegular,
              !TransferEngine.isWithin(source, root: storageRoot),
              !TransferEngine.isWithin(storageRoot, root: source) else {
            throw ArchiveImportError.unsafeEntry
        }
        let expected = try byteCount(source)
        guard expected <= limits.maximumBytes else { throw ArchiveImportError.limit }
        guard expected >= 22 else { throw ArchiveImportError.malformed }
        let fm = FileManager.default
        guard fm.createFile(atPath: destination.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw ArchiveImportError.unreadable
        }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var total: Int64 = 0
        while let data = try input.read(upToCount: chunkSize), !data.isEmpty {
            try checkCancellation(progress)
            guard Int64(data.count) <= expected - total else { throw ArchiveImportError.limit }
            try output.write(contentsOf: data)
            total += Int64(data.count)
            progress?.completedUnitCount = 20 * total / expected
        }
        guard total == expected, try byteCount(source) == expected else { throw ArchiveImportError.integrity }
        try output.close()
        guard try byteCount(destination) == expected else { throw ArchiveImportError.integrity }
        return total
    }

    // All ZIP fields are little-endian. These readers are called only after
    // exact-length reads or on guarded slices of the fixed-size end record.
    private static func u16(_ data: Data, _ i: Int) -> UInt16 {
        UInt16(data[i]) | (UInt16(data[i + 1]) << 8)
    }
    private static func u32(_ data: Data, _ i: Int) -> UInt32 {
        UInt32(u16(data, i)) | (UInt32(u16(data, i + 2)) << 16)
    }
    private static func exact(_ handle: FileHandle, at offset: UInt64, count: Int,
                              end: UInt64) throws -> Data {
        guard count >= 0, offset <= end, UInt64(count) <= end - offset else {
            throw ArchiveImportError.malformed
        }
        try handle.seek(toOffset: offset)
        var data = Data()
        while data.count < count {
            guard let part = try handle.read(upToCount: count - data.count), !part.isEmpty else {
                throw ArchiveImportError.malformed
            }
            data.append(part)
        }
        return data
    }

    /// Parse extra fields for bounded structure only; do not use metadata or
    /// alternative path names. ZIP64/AES extensions are outside this subset.
    private static func checkExtras(_ data: Data) throws {
        var i = 0
        while i < data.count {
            guard data.count - i >= 4 else { throw ArchiveImportError.malformed }
            let tag = u16(data, i)
            let length = Int(u16(data, i + 2))
            guard length <= data.count - i - 4 else { throw ArchiveImportError.malformed }
            guard tag != 0x0001, tag != 0x9901 else { throw ArchiveImportError.unsupportedFormat }
            i += 4 + length
        }
    }

    private static func plan(_ handle: FileHandle, size: UInt64, limits: ImportLimits,
                             progress: Progress?) throws -> ([Row], Int64) {
        let tailLength = Int(min(size, 65_557))
        guard tailLength >= 22 else { throw ArchiveImportError.malformed }
        let tailOffset = size - UInt64(tailLength)
        let tail = try exact(handle, at: tailOffset, count: tailLength, end: size)
        var endIndex: Int?
        for i in stride(from: tailLength - 22, through: 0, by: -1) {
            if u32(tail, i) == endSignature, i + 22 + Int(u16(tail, i + 20)) == tailLength {
                // A second plausible end record would be ambiguous.
                guard endIndex == nil else { throw ArchiveImportError.malformed }
                endIndex = i
            }
        }
        guard let e = endIndex else { throw ArchiveImportError.malformed }
        let entries = Int(u16(tail, e + 10))
        guard u16(tail, e + 4) == 0, u16(tail, e + 6) == 0,
              Int(u16(tail, e + 8)) == entries, entries != 65_535 else {
            throw ArchiveImportError.unsupportedFormat
        }
        guard entries > 0, entries <= limits.maximumEntries else { throw ArchiveImportError.limit }
        let cdSize = UInt64(u32(tail, e + 12))
        let cdStart = UInt64(u32(tail, e + 16))
        let cdEnd = tailOffset + UInt64(e)
        guard cdSize != UInt64(UInt32.max), cdStart != UInt64(UInt32.max) else {
            throw ArchiveImportError.unsupportedFormat
        }
        guard cdSize <= maximumCentralBytes, cdStart <= cdEnd, cdSize == cdEnd - cdStart else {
            throw ArchiveImportError.malformed
        }
        var cursor = cdStart
        var rows: [Row] = []
        rows.reserveCapacity(entries)
        var nodes: [String: Node] = [:]
        var total: Int64 = 0
        var files = 0
        for _ in 0..<entries {
            try checkCancellation(progress)
            let h = try exact(handle, at: cursor, count: 46, end: cdEnd)
            guard u32(h, 0) == centralSignature else { throw ArchiveImportError.malformed }
            let flags = u16(h, 8), method = u16(h, 10)
            guard u16(h, 6) <= 20, flags & ~allowedFlags == 0,
                  method == 0 || method == 8, u16(h, 34) == 0 else {
                throw ArchiveImportError.unsupportedFormat
            }
            let packed = UInt64(u32(h, 20)), unpacked = UInt64(u32(h, 24))
            let local = UInt64(u32(h, 42))
            guard packed != UInt64(UInt32.max), unpacked != UInt64(UInt32.max),
                  local != UInt64(UInt32.max) else { throw ArchiveImportError.unsupportedFormat }
            let nameLength = Int(u16(h, 28)), extraLength = Int(u16(h, 30))
            let commentLength = Int(u16(h, 32))
            let variableLength = nameLength + extraLength + commentLength
            guard (1...4096).contains(nameLength) else { throw ArchiveImportError.unsafeEntry }
            let variable = try exact(handle, at: cursor + 46, count: variableLength, end: cdEnd)
            cursor += UInt64(46 + variableLength)
            let rawName = Data(variable.prefix(nameLength))
            try checkExtras(Data(variable.dropFirst(nameLength).prefix(extraLength)))
            guard flags & 0x0800 != 0 || rawName.allSatisfy({ $0 < 128 }),
                  let path = String(data: rawName, encoding: .utf8) else {
                throw ArchiveImportError.unsupportedFormat
            }
            let external = u32(h, 38)
            let mode = (external >> 16) & 0xf000
            let directory = path.hasSuffix("/")
            // Reject all recorded special node types, links and inconsistent
            // directory/file attributes. Restore no permissions or metadata.
            guard mode == 0 || mode == (directory ? 0x4000 : 0x8000),
                  external & 0x400 == 0, directory || external & 0x10 == 0 else {
                throw ArchiveImportError.unsafeEntry
            }
            let cleanPath = directory ? String(path.dropLast()) : path
            let parts = cleanPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard !parts.isEmpty, parts.allSatisfy(validName) else { throw ArchiveImportError.unsafeEntry }
            guard parts.count <= limits.maximumDepth else { throw ArchiveImportError.limit }
            let crc = u32(h, 16)
            if directory {
                guard packed == 0, unpacked == 0, crc == 0, method == 0 else {
                    throw ArchiveImportError.unsupportedFormat
                }
            } else {
                guard packed <= size, unpacked <= UInt64(max(0, limits.maximumBytes - total)) else {
                    throw ArchiveImportError.limit
                }
                guard method != 0 || packed == unpacked else { throw ArchiveImportError.malformed }
                // Reject exceptionally dense large entries as well as the
                // absolute bound; common game/media assets remain eligible.
                guard unpacked <= 4_194_304 || unpacked <= max(1, packed) * 200 else {
                    throw ArchiveImportError.limit
                }
                total += Int64(unpacked)
                files += 1
            }
            // Register every implicit parent directory, not only ZIP entries.
            // Paths are never collapsed, and case/Unicode-equivalent aliases
            // and file/directory conflicts are rejected before any extraction.
            for depth in 1...parts.count {
                let prefix = parts.prefix(depth).joined(separator: "/")
                let key = prefix.precomposedStringWithCanonicalMapping.folding(
                    options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                let last = depth == parts.count
                let dir = !last || directory
                if var old = nodes[key] {
                    guard old.path.utf8.elementsEqual(prefix.utf8), old.directory == dir,
                          !(last && old.explicit) else { throw ArchiveImportError.unsafeEntry }
                    if last { old.explicit = true; nodes[key] = old }
                } else {
                    guard nodes.count < limits.maximumEntries else { throw ArchiveImportError.limit }
                    nodes[key] = Node(path: prefix, directory: dir, explicit: last)
                }
            }
            rows.append(Row(components: parts, directory: directory, nameBytes: rawName,
                            flags: flags, method: method, crc: crc, compressed: packed,
                            expanded: unpacked, localOffset: local))
        }
        guard cursor == cdEnd, files > 0 else { throw ArchiveImportError.malformed }

        // Independently validate every local header and optional classic
        // descriptor. Sorted physical ranges must cover exactly the local
        // records, with no overlaps, prepended executable, or unexplained gap.
        rows.sort { $0.localOffset < $1.localOffset }
        cursor = 0
        for index in rows.indices {
            try checkCancellation(progress)
            var r = rows[index]
            guard r.localOffset == cursor else { throw ArchiveImportError.malformed }
            let h = try exact(handle, at: cursor, count: 30, end: cdStart)
            guard u32(h, 0) == localSignature, u16(h, 4) <= 20,
                  u16(h, 6) == r.flags, u16(h, 8) == r.method else {
                throw ArchiveImportError.malformed
            }
            let n = Int(u16(h, 26)), x = Int(u16(h, 28))
            guard n == r.nameBytes.count else { throw ArchiveImportError.malformed }
            let v = try exact(handle, at: cursor + 30, count: n + x, end: cdStart)
            guard Data(v.prefix(n)) == r.nameBytes else { throw ArchiveImportError.malformed }
            try checkExtras(Data(v.dropFirst(n)))
            let hasDescriptor = r.flags & 0x0008 != 0
            let localCRC = u32(h, 14), localPacked = UInt64(u32(h, 18))
            let localExpanded = UInt64(u32(h, 22))
            if hasDescriptor {
                guard (localCRC == 0 || localCRC == r.crc),
                      (localPacked == 0 || localPacked == r.compressed),
                      (localExpanded == 0 || localExpanded == r.expanded) else {
                    throw ArchiveImportError.malformed
                }
            } else {
                guard localCRC == r.crc, localPacked == r.compressed,
                      localExpanded == r.expanded else { throw ArchiveImportError.malformed }
            }
            r.dataOffset = cursor + UInt64(30 + n + x)
            guard r.dataOffset <= cdStart, r.compressed <= cdStart - r.dataOffset else {
                throw ArchiveImportError.malformed
            }
            r.localEnd = r.dataOffset + r.compressed
            let next = index + 1 < rows.count ? rows[index + 1].localOffset : cdStart
            guard r.localEnd <= next else { throw ArchiveImportError.malformed }
            if hasDescriptor {
                let length = next - r.localEnd
                guard length == 12 || length == 16 else { throw ArchiveImportError.malformed }
                let d = try exact(handle, at: r.localEnd, count: Int(length), end: cdStart)
                let start = length == 16 ? 4 : 0
                guard length == 12 || u32(d, 0) == descriptorSignature,
                      u32(d, start) == r.crc, UInt64(u32(d, start + 4)) == r.compressed,
                      UInt64(u32(d, start + 8)) == r.expanded else {
                    throw ArchiveImportError.malformed
                }
                r.localEnd = next
            }
            guard r.localEnd == next else { throw ArchiveImportError.malformed }
            rows[index] = r
            cursor = r.localEnd
        }
        guard cursor == cdStart else { throw ArchiveImportError.malformed }
        return (rows, total)
    }

    static func extractSnapshot(_ url: URL, compressedBytes: Int64, to root: URL,
                                limits: ImportLimits, progress: Progress?) throws -> Summary {
        guard compressedBytes > 0, compressedBytes <= limits.maximumBytes,
              try byteCount(url) == compressedBytes else { throw ArchiveImportError.limit }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let (rows, declaredTotal) = try plan(handle, size: UInt64(compressedBytes),
                                             limits: limits, progress: progress)
        let fm = FileManager.default
        var total: Int64 = 0
        var files = 0
        for row in rows {
            try checkCancellation(progress)
            let destination = row.components.reduce(root) { $0.appendingPathComponent($1) }
            guard TransferEngine.isWithin(destination, root: root) else {
                throw ArchiveImportError.unsafeEntry
            }
            if row.directory {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard !fm.fileExists(atPath: destination.path),
                  fm.createFile(atPath: destination.path, contents: nil,
                                attributes: [.posixPermissions: 0o600]) else {
                throw ArchiveImportError.unsafeEntry
            }
            let out = try FileHandle(forWritingTo: destination)
            defer { try? out.close() }
            var crc: UInt32 = 0xffffffff
            var written: UInt64 = 0
            func consume(_ data: Data) throws {
                try checkCancellation(progress)
                let n = UInt64(data.count)
                guard n <= row.expanded - written, Int64(data.count) <= limits.maximumBytes - total else {
                    throw ArchiveImportError.limit
                }
                crc = crcUpdate(crc, data)
                try out.write(contentsOf: data)
                written += n
                total += Int64(data.count)
                progress?.completedUnitCount = 20 + 79 * total / max(1, declaredTotal)
            }
            if row.method == 0 {
                var offset = row.dataOffset
                var left = row.compressed
                while left > 0 {
                    try checkCancellation(progress)
                    let n = Int(min(left, UInt64(chunkSize)))
                    let data = try exact(handle, at: offset, count: n, end: row.dataOffset + row.compressed)
                    try consume(data)
                    offset += UInt64(n)
                    left -= UInt64(n)
                }
            } else {
                try inflate(handle, row: row, progress: progress, consume: consume)
            }
            guard written == row.expanded, ~crc == row.crc else { throw ArchiveImportError.integrity }
            try out.close()
            guard try byteCount(destination) == Int64(written) else { throw ArchiveImportError.integrity }
            files += 1
        }
        guard total == declaredTotal, files > 0 else { throw ArchiveImportError.integrity }
        return Summary(files: files, bytes: total)
    }

    // Apple's public Compression API uses raw RFC 1951 DEFLATE for
    // COMPRESSION_ZLIB. Bound every emitted chunk and require exact end of
    // compressed input, output size and CRC. Never decode in one giant buffer.
    private static func inflate(_ handle: FileHandle, row: Row, progress: Progress?,
                                consume: (Data) throws -> Void) throws {
        let input = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        let output = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { input.deallocate(); output.deallocate() }
        var stream = compression_stream(dst_ptr: output, dst_size: chunkSize,
                                        src_ptr: UnsafePointer(input), src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
                == COMPRESSION_STATUS_OK else { throw ArchiveImportError.malformed }
        defer { compression_stream_destroy(&stream) }
        stream.src_ptr = UnsafePointer(input)
        stream.src_size = 0

        var left = row.compressed
        var offset = row.dataOffset
        while true {
            try checkCancellation(progress)
            if stream.src_size == 0, left > 0 {
                let n = Int(min(left, UInt64(chunkSize)))
                let bytes = try exact(handle, at: offset, count: n, end: row.dataOffset + row.compressed)
                bytes.copyBytes(to: input, count: n)
                stream.src_ptr = UnsafePointer(input)
                stream.src_size = n
                left -= UInt64(n)
                offset += UInt64(n)
            }
            let before = stream.src_size
            stream.dst_ptr = output
            stream.dst_size = chunkSize
            let flags: Int32 = left == 0 ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            let status = compression_stream_process(&stream, flags)
            let emitted = chunkSize - stream.dst_size
            guard emitted >= 0, emitted <= chunkSize else { throw ArchiveImportError.integrity }
            if emitted > 0 { try consume(Data(bytes: output, count: emitted)) }
            if status == COMPRESSION_STATUS_END {
                guard left == 0, stream.src_size == 0 else { throw ArchiveImportError.integrity }
                return
            }
            guard status == COMPRESSION_STATUS_OK, emitted > 0 || stream.src_size < before else {
                throw ArchiveImportError.integrity
            }
        }
    }

    private static let crcTable: [UInt32] = (0..<256).map { value in
        var c = UInt32(value)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (c >> 1) ^ 0xedb88320 : c >> 1
        }
        return c
    }
    private static func crcUpdate(_ prior: UInt32, _ data: Data) -> UInt32 {
        var c = prior
        for byte in data { c = (c >> 8) ^ crcTable[Int((c ^ UInt32(byte)) & 255)] }
        return c
    }
}
