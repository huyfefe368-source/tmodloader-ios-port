import Foundation
import CryptoKit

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

/// Copies only explicit Files-picker selections. No app-container search,
/// archive extraction, binary inspection or code execution. The original
/// files are never moved or deleted.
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
