import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ImportViewModel: ObservableObject {
    @Published private(set) var records: [ImportedSource] = []
    @Published private(set) var selectedImportID: UUID?
    @Published private(set) var isBusy = false
    @Published private(set) var feedback: String?
    @Published private(set) var inspection: GameDataInspection?
    @Published private(set) var inspectionFeedback: String?
    @Published private(set) var isImportingArchive = false
    @Published private(set) var archiveCancellationRequested = false

    private var archiveProgress: Progress?
    private let store: SourceImportStore
    let status: PortStatus

    // Intentionally nil in this scaffold. No dynamic loading or fake launch.
    // A future verified native engine must supply a real, supported adapter.
    private let launchAction: (@MainActor (ImportedSource) async throws -> Void)?

    init(store: SourceImportStore = SourceImportStore(),
         status: PortStatus = .scaffold,
         launchAction: (@MainActor (ImportedSource) async throws -> Void)? = nil) {
        self.store = store
        self.status = status
        self.launchAction = launchAction
    }

    var selectedRecord: ImportedSource? {
        records.first { $0.id == selectedImportID }
    }

    var launchGate: LauncherGate {
        LauncherGate(status: status, selectedImportID: selectedRecord?.id,
                     launchAdapterAvailable: launchAction != nil)
    }

    private func clearInspection() {
        inspection = nil
        inspectionFeedback = nil
    }

    func inspectSelectedData() async {
        guard !isBusy, let record = selectedRecord else { return }
        isBusy = true
        inspection = nil
        inspectionFeedback = "Đang kiểm tra bản sao cục bộ…"
        defer { isBusy = false }
        do {
            let report = try await store.inspectGameData(id: record.id)
            guard selectedRecord?.id == record.id else { clearInspection(); return }
            inspection = report
            inspectionFeedback = nil
        } catch {
            inspection = nil
            inspectionFeedback = (error as? GameDataValidationError)?.errorDescription ??
                (error as? SourceImportError)?.errorDescription ??
                "Không thể kiểm tra bản sao cục bộ."
        }
    }

    func reload() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            records = try await store.listImports()
            selectedImportID = try await store.selectedImportID()
            clearInspection()
        } catch {
            records = []
            selectedImportID = nil
            clearInspection()
            feedback = "Không thể đọc danh sách bản sao cục bộ."
        }
    }

    func importItems(_ urls: [URL]) async {
        guard !isBusy else { return }
        isBusy = true
        feedback = "Đang sao chép mục đã chọn…"
        defer { isBusy = false }
        do {
            let record = try await store.importItems(urls)
            records.insert(record, at: 0)
            do {
                try await store.selectImport(id: record.id)
                selectedImportID = record.id
                clearInspection()
                feedback = "Đã sao chép \(record.fileCount) tệp và chọn bản sao này. Chưa xác minh khả năng chơi."
            } catch {
                feedback = "Đã sao chép \(record.fileCount) tệp, nhưng chưa lưu được lựa chọn nguồn."
            }
        } catch {
            feedback = (error as? SourceImportError)?.errorDescription ??
                "Không thể sao chép. Kiểm tra quyền đọc và dung lượng trống."
        }
    }

    // Extraction is a separate, explicit Files-picker action. Never interpret
    // a normal file import as an instruction to unpack or execute an archive.
    func importArchive(_ urls: [URL]) async {
        guard !isBusy else { return }
        guard urls.count == 1, let source = urls.first,
              source.isFileURL, source.pathExtension.lowercased() == "zip" else {
            feedback = "Chọn đúng một tệp ZIP của anh trong Tệp."
            return
        }
        isBusy = true
        isImportingArchive = true
        archiveCancellationRequested = false
        let progress = Progress(totalUnitCount: 100)
        progress.isCancellable = true
        archiveProgress = progress
        feedback = "Đang đọc, kiểm tra và nhập dữ liệu ZIP…"
        defer {
            archiveProgress = nil
            archiveCancellationRequested = false
            isImportingArchive = false
            isBusy = false
        }
        do {
            let record = try await store.importZip(source, progress: progress)
            // Atomic import has committed. Cancellation no longer promises to
            // undo it; selecting that finished copy is a separate operation.
            archiveProgress = nil
            isImportingArchive = false
            records.insert(record, at: 0)
            do {
                try await store.selectImport(id: record.id)
                selectedImportID = record.id
                clearInspection()
                feedback = "Đã nhập \(record.fileCount) tệp từ ZIP và chọn bản sao này. Chưa xác minh khả năng chơi."
            } catch {
                feedback = "Đã nhập ZIP, nhưng chưa lưu được lựa chọn nguồn. Anh có thể chọn bản sao bên dưới."
            }
        } catch {
            if progress.isCancelled || error is CancellationError {
                feedback = "Đã hủy nhập ZIP. Nguồn đã chọn trước đó không thay đổi."
            } else {
                feedback = (error as? ArchiveImportError)?.errorDescription ??
                    (error as? SourceImportError)?.errorDescription ??
                    "Không thể nhập dữ liệu ZIP. Kiểm tra định dạng và dung lượng trống."
            }
        }
    }

    func cancelArchiveImport() {
        guard let progress = archiveProgress, isImportingArchive,
              !archiveCancellationRequested else { return }
        archiveCancellationRequested = true
        feedback = "Đang hủy nhập ZIP…"
        progress.cancel()
    }

    func select(_ record: ImportedSource) async {
        guard !isBusy, records.contains(where: { $0.id == record.id }) else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await store.selectImport(id: record.id)
            if selectedImportID != record.id { clearInspection() }
            selectedImportID = record.id
            feedback = "Đã lưu lựa chọn nguồn cục bộ."
        } catch {
            feedback = "Không thể lưu lựa chọn nguồn."
        }
    }

    func remove(_ record: ImportedSource) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await store.removeImport(id: record.id)
            records.removeAll { $0.id == record.id }
            if selectedImportID == record.id {
                selectedImportID = nil
                clearInspection()
            }
            feedback = "Đã xóa bản sao cục bộ. Tệp nguồn không thay đổi."
        } catch {
            feedback = "Không thể xóa bản sao cục bộ."
        }
    }

    func play() async {
        guard !isBusy else { return }
        guard launchGate.canPlay, let record = selectedRecord, let launchAction else {
            feedback = "Chưa đủ điều kiện chạy game. Không có game nào được mở."
            return
        }
        isBusy = true
        defer { isBusy = false }
        // Re-resolve the active UUID and committed record immediately before
        // a future real adapter. The separate preflight is not an ownership
        // or runtime gate and a passing result never changes PortStatus.
        let confirmed: ImportedSource
        do {
            let active = try await store.selectedImportID()
            let fresh = try await store.listImports()
            guard active == record.id,
                  let current = fresh.first(where: { $0.id == record.id }),
                  current == record else {
                records = fresh
                selectedImportID = nil
                clearInspection()
                feedback = "Bản sao đang chọn không còn hợp lệ."
                return
            }
            _ = try await store.inspectGameData(id: current.id)
            confirmed = current
        } catch {
            records = []
            selectedImportID = nil
            clearInspection()
            feedback = "Không thể kiểm tra lại bản sao trước khi khởi chạy."
            return
        }
        do { try await launchAction(confirmed) }
        catch { feedback = "Bộ chạy game báo lỗi. Không thể khởi chạy." }
    }

    func pickerFailed(_ error: Error) {
        if (error as NSError).code == NSUserCancelledError {
            feedback = "Đã hủy chọn tệp."
        } else {
            feedback = "Không thể mở mục đã chọn trong Tệp. Thử chọn tệp riêng lẻ."
        }
    }
}

private enum SourcePickerMode: Equatable {
    case folder, files, zip

    var contentTypes: [UTType] {
        switch self {
        case .folder: return [.folder]
        case .files: return [.data]
        case .zip: return [.zip]
        }
    }

    var allowsMultipleSelection: Bool { self == .files }
}

@MainActor
struct ContentView: View {
    @StateObject private var model = ImportViewModel()
    @State private var ownsFiles = false
    @State private var showPicker = false
    @State private var pickerMode: SourcePickerMode = .files
    @State private var selectedForDeletion: ImportedSource?
    @State private var confirmDeletion = false

    private var status: PortStatus { model.status }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("LAUNCHER THỬ NGHIỆM", systemImage: "gamecontroller")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("tModLoader iOS Lab")
                            .font(.title2.bold())
                        Text("Dự án port độc lập. Bản dựng này chưa chứa engine Terraria/tModLoader đang chạy.")
                        if let record = model.selectedRecord {
                            Label("Nguồn đang chọn", systemImage: "checkmark.circle")
                                .font(.subheadline.weight(.semibold))
                            Text(record.names.joined(separator: ", "))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text("\(record.fileCount) tệp · Chưa xác minh dữ liệu game")
                                .font(.caption)
                        } else {
                            Label("Chưa chọn nguồn cục bộ", systemImage: "folder")
                                .font(.subheadline)
                        }
                        Button {
                            Task { await model.play() }
                        } label: {
                            Label("Chơi Terraria", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isBusy || !model.launchGate.canPlay)
                        .accessibilityHint(model.launchGate.canPlay ?
                            "Mở bộ chạy game đã được xác minh" :
                            "Chưa thể chơi vì còn điều kiện bên dưới")
                        if !model.launchGate.canPlay {
                            Label("Chưa thể chơi", systemImage: "lock.circle")
                                .font(.headline)
                                .foregroundStyle(.orange)
                            Text("Cần hoàn thành \(model.launchGate.blockers.count) điều kiện đang thiếu.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 5)
                }

                Section("Phiên bản và điều kiện thực thi") {
                    statusRow("Terraria mục tiêu", value: PortStatus.targetTerrariaVersion + " · mốc ban đầu")
                    statusRow("tModLoader", value: "Chưa tích hợp")
                    Text("Phiên bản mục tiêu không phải phiên bản đã phát hiện trong tệp nhập.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    statusRow("JIT", value: status.authorizedJitVerified ? "Đã xác minh" : "Bắt buộc · chưa xác minh")
                    statusRow("Runtime quản lý", value: status.managedEngineLinked ? "Đã liên kết" : "Chưa liên kết")
                    statusRow("Tệp game", value: status.lawfulGameFilesVerified ? "Đã xác minh tương thích" : "Chưa xác minh")
                    statusRow("Đồ họa", value: status.graphicsBridgeReady ? "Sẵn sàng" : "Chưa tích hợp")
                    statusRow("Bộ chạy thật", value: model.launchGate.launchAdapterAvailable ? "Có bộ chạy" : "Chưa có")
                    Text("Việc biên dịch giao diện native hoặc nhập tệp thành công không chứng minh JIT, engine hay mod đã hoạt động. Không có cơ chế tự mở JIT hoặc tải mã thực thi.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Kiểm tra dữ liệu đang chọn") {
                    Text("Có thể kiểm tra thư mục Content đã nhập, hoặc thư mục gốc chứa Content trực tiếp và tml-data.json tùy chọn. Kiểm tra chỉ dữ liệu trong Content và danh mục, không chạy tệp khác.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await model.inspectSelectedData() }
                    } label: {
                        Label("Kiểm tra bản sao đang chọn", systemImage: "checkmark.shield")
                    }
                    .disabled(model.isBusy || model.selectedRecord == nil)
                    if let report = model.inspection {
                        statusRow("Cấu trúc", value: report.assessment == .layoutOnly ?
                                  "Có bố cục tối thiểu" : "Khớp danh mục SHA-256")
                        statusRow("Phiên bản khai báo", value: report.declaredVersion ?? "Chưa khai báo")
                        statusRow("Mốc yêu cầu", value: report.expectedVersion)
                        Text("\(report.fileCount) tệp dữ liệu · \(ByteCountFormatter.string(fromByteCount: report.byteCount, countStyle: .file))")
                            .font(.footnote)
                        Text("Chỉ kiểm tra bố cục và danh mục do người dùng cung cấp. Không xác minh phiên bản thực, quyền sử dụng, khả năng tương thích engine, JIT hay mở khóa Chơi.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else if let feedback = model.inspectionFeedback {
                        Text(feedback)
                            .font(.footnote)
                    }
                }

                Section("Nhập nguồn từ Drive hoặc Tệp") {
                    Toggle("Tôi có quyền sử dụng các tệp này", isOn: $ownsFiles)
                        .disabled(model.isBusy)
                    Button {
                        pickerMode = .folder
                        showPicker = true
                    } label: {
                        Label("Chọn thư mục trong Tệp", systemImage: "folder.badge.plus")
                    }
                    .disabled(!ownsFiles || model.isBusy)
                    Button {
                        pickerMode = .files
                        showPicker = true
                    } label: {
                        Label("Chọn một hoặc nhiều tệp", systemImage: "doc.badge.plus")
                    }
                    .disabled(!ownsFiles || model.isBusy)

                    Button {
                        pickerMode = .zip
                        showPicker = true
                    } label: {
                        Label("Chọn ZIP để nhập dữ liệu", systemImage: "doc.zipper")
                    }
                    .disabled(!ownsFiles || model.isBusy)
                    .accessibilityHint("Chỉ chọn một ZIP dữ liệu có quyền sử dụng; không khởi chạy mã")

                    Text("Nếu Drive xuất hiện trong Vị trí của ứng dụng Tệp, anh chọn thư mục cá nhân đã có quyền sử dụng. Nếu nhà cung cấp không cho chọn cả thư mục, chọn nhiều tệp riêng lẻ trong Tệp. Launcher không nhận hoặc lưu link Drive.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Chỉ nhập mục anh chủ động chọn vào vùng lưu trữ riêng của ứng dụng. Không truy cập tệp app khác, nhập IPA/gói app hay chạy mã. Tệp ẩn trong thư mục thường được bỏ qua. Chọn tệp thông thường chỉ sao chép, không giải nén.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Dùng nút ZIP riêng để nhập dữ liệu từ một ZIP cá nhân (tối đa 1 GB cả trước và sau khi giải nén, 20.000 mục). Không hỗ trợ RAR, 7z, ZIP64 hoặc ZIP có mật khẩu. Tệp ZIP gốc không thay đổi; dữ liệu nhập không mở khóa Chơi.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Sao chép thông thường: tối đa 20 mục chọn, 20.000 tệp/thư mục và 1 GB.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if model.isBusy {
                        ProgressView()
                            .accessibilityLabel(model.isImportingArchive ?
                                "Đang xử lý ZIP" : "Đang xử lý bản sao cục bộ")
                    }
                    if model.isImportingArchive {
                        Button(model.archiveCancellationRequested ? "Đang hủy…" : "Hủy nhập ZIP",
                               role: .cancel) {
                            model.cancelArchiveImport()
                        }
                        .disabled(model.archiveCancellationRequested)
                    }
                    if let feedback = model.feedback {
                        Text(feedback)
                            .font(.footnote)
                            .accessibilityLabel(feedback)
                    }
                }

                Section("Bản sao cục bộ") {
                    if model.records.isEmpty {
                        Text("Chưa có tệp nào được nhập.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.records) { record in
                        VStack(alignment: .leading, spacing: 5) {
                            Label(record.names.joined(separator: ", "),
                                  systemImage: model.selectedRecord?.id == record.id ?
                                      "checkmark.circle.fill" : "folder")
                                .font(.headline)
                                .lineLimit(3)
                            Text("\(record.fileCount) tệp · \(ByteCountFormatter.string(fromByteCount: record.byteCount, countStyle: .file))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(record.importedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if model.selectedRecord?.id == record.id {
                                Text("Đang dùng làm nguồn · lưu cục bộ")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Button("Dùng bản sao này") {
                                    Task { await model.select(record) }
                                }
                                .buttonStyle(.borderless)
                                .disabled(model.isBusy)
                            }
                            Button("Xóa bản sao", role: .destructive) {
                                selectedForDeletion = record
                                confirmDeletion = true
                            }
                            .buttonStyle(.borderless)
                            .disabled(model.isBusy)
                        }
                        .padding(.vertical, 3)
                    }
                }

                Section("Thông tin bản dựng") {
                    LabeledContent("Môi trường", value: PortStatus.executionEnvironment)
                    LabeledContent("Kiến trúc", value: PortStatus.architecture)
                    LabeledContent("Hệ thống", value: ProcessInfo.processInfo.operatingSystemVersionString)
                    LabeledContent("Phiên bản", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0")
                    Text("Ứng dụng không gửi dữ liệu hoặc tệp đã chọn đến máy chủ. Mã nguồn và tài nguyên chính thức của bên thứ ba không được đóng gói trong khung này.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Launcher")
            .navigationBarTitleDisplayMode(.inline)
            .task { await model.reload() }
            .fileImporter(
                isPresented: $showPicker,
                allowedContentTypes: pickerMode.contentTypes,
                allowsMultipleSelection: pickerMode.allowsMultipleSelection
            ) { result in
                let mode = pickerMode
                Task { @MainActor in
                    switch result {
                    case .success(let urls):
                        guard ownsFiles else { return }
                        if mode == .zip {
                            await model.importArchive(urls)
                        } else {
                            await model.importItems(urls)
                        }
                    case .failure(let error):
                        model.pickerFailed(error)
                    }
                }
            }
            .confirmationDialog("Xóa bản sao cục bộ?", isPresented: $confirmDeletion, titleVisibility: .visible) {
                Button("Xóa bản sao", role: .destructive) {
                    if let record = selectedForDeletion {
                        selectedForDeletion = nil
                        Task { await model.remove(record) }
                    }
                }
                Button("Hủy", role: .cancel) { selectedForDeletion = nil }
            } message: {
                Text("Chỉ xóa bản sao trong ứng dụng này. Tệp gốc trong Tệp sẽ không bị xóa.")
            }
        }
    }

    private func statusRow(_ label: String, value: String) -> some View {
        LabeledContent(label, value: value)
            .font(.subheadline)
            .accessibilityLabel(label + ": " + value)
    }
}
