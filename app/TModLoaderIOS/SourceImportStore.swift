import Foundation

struct ImportedSource: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let importedAt: Date
    let names: [String]
    let fileCount: Int
    let byteCount: Int64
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

    func listImports() throws -> [ImportedSource] {
        let directory = try root()
        let fm = FileManager.default
        let children = try fm.contentsOfDirectory(at: directory,
                                                   includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles])
        return children.compactMap { child -> ImportedSource? in
            guard let id = UUID(uuidString: child.lastPathComponent),
                  (try? TransferEngine.fileType(child)) == .typeDirectory,
                  let data = try? Data(contentsOf: child.appendingPathComponent("manifest.json")),
                  let record = try? JSONDecoder().decode(ImportedSource.self, from: data),
                  record.id == id else { return nil }
            return record
        }.sorted { $0.importedAt > $1.importedAt }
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
              let data = try? Data(contentsOf: destination.appendingPathComponent("manifest.json")),
              let record = try? JSONDecoder().decode(ImportedSource.self, from: data),
              record.id == id else { throw SourceImportError.invalidManifest }
        try FileManager.default.removeItem(at: destination)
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
