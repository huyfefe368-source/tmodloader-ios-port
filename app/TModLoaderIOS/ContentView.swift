import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ImportViewModel: ObservableObject {
    @Published private(set) var records: [ImportedSource] = []
    @Published private(set) var isBusy = false
    @Published private(set) var feedback: String?

    private let store = SourceImportStore()

    func reload() async {
        do { records = try await store.listImports() }
        catch { feedback = "Không thể đọc danh sách bản sao cục bộ." }
    }

    func importItems(_ urls: [URL]) async {
        guard !isBusy else { return }
        isBusy = true
        feedback = "Đang sao chép mục đã chọn…"
        defer { isBusy = false }
        do {
            let record = try await store.importItems(urls)
            records = try await store.listImports()
            feedback = "Đã sao chép \(record.fileCount) tệp. Không có tệp nào được thực thi."
        } catch {
            feedback = (error as? SourceImportError)?.errorDescription ??
                "Không thể sao chép. Kiểm tra quyền đọc và dung lượng trống."
        }
    }

    func remove(_ record: ImportedSource) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await store.removeImport(id: record.id)
            records = try await store.listImports()
            feedback = "Đã xóa bản sao cục bộ. Tệp nguồn không thay đổi."
        } catch {
            feedback = "Không thể xóa bản sao cục bộ."
        }
    }

    func pickerFailed(_ error: Error) {
        if (error as NSError).code == NSUserCancelledError {
            feedback = "Đã hủy chọn tệp."
        } else {
            feedback = "Không thể mở mục đã chọn trong Tệp."
        }
    }
}

@MainActor
struct ContentView: View {
    @StateObject private var model = ImportViewModel()
    @State private var ownsFiles = false
    @State private var showPicker = false
    @State private var selectFolder = false
    @State private var selectedForDeletion: ImportedSource?
    @State private var confirmDeletion = false

    private let status = PortStatus.scaffold

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("KHUNG PORT THỬ NGHIỆM", systemImage: "hammer")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("tModLoader iOS Lab")
                            .font(.title2.bold())
                        Text("Bản nghiên cứu cộng đồng, không phải Terraria hoặc tModLoader đang chạy.")
                        Label("Chưa thể chơi", systemImage: "lock.circle")
                            .font(.headline)
                            .foregroundStyle(.orange)
                    }
                    .padding(.vertical, 5)
                }

                Section("Điều kiện thực thi") {
                    statusRow("JIT", value: status.jitRequired ? "Bắt buộc · chưa xác minh" : "Tùy chọn")
                    statusRow("Runtime quản lý", value: status.managedEngineLinked ? "Đã liên kết" : "Chưa liên kết")
                    statusRow("Tệp game", value: status.lawfulGameFilesVerified ? "Đã xác minh tương thích" : "Chưa xác minh")
                    statusRow("Đồ họa", value: status.graphicsBridgeReady ? "Sẵn sàng" : "Chưa tích hợp")
                    Text("Việc biên dịch giao diện native hoặc nhập tệp thành công không chứng minh JIT, engine hay mod đã hoạt động. Không có cơ chế tự mở JIT hoặc tải mã thực thi.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Nhập nguồn từ Tệp") {
                    Toggle("Tôi có quyền sử dụng các tệp này", isOn: $ownsFiles)
                    Button {
                        selectFolder = true
                        showPicker = true
                    } label: {
                        Label("Chọn thư mục", systemImage: "folder.badge.plus")
                    }
                    .disabled(!ownsFiles || model.isBusy)
                    Button {
                        selectFolder = false
                        showPicker = true
                    } label: {
                        Label("Chọn một hoặc nhiều tệp", systemImage: "doc.badge.plus")
                    }
                    .disabled(!ownsFiles || model.isBusy)

                    Text("Chỉ sao chép mục anh chủ động chọn vào vùng lưu trữ riêng của ứng dụng. Không truy cập tệp của app khác, không nhập IPA/gói app, không giải nén hay chạy tệp nén. Tệp ẩn bên trong thư mục được bỏ qua.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Mỗi lượt tối đa 20 mục chọn, 20.000 tệp/thư mục và 1 GB.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if model.isBusy {
                        ProgressView()
                            .accessibilityLabel("Đang xử lý bản sao cục bộ")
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
                            Text(record.names.joined(separator: ", "))
                                .font(.headline)
                                .lineLimit(3)
                            Text("\(record.fileCount) tệp · \(ByteCountFormatter.string(fromByteCount: record.byteCount, countStyle: .file))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(record.importedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Xóa bản sao", role: .destructive) {
                                selectedForDeletion = record
                                confirmDeletion = true
                            }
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
            .navigationTitle("Phòng thử nghiệm port")
            .navigationBarTitleDisplayMode(.inline)
            .task { await model.reload() }
            .fileImporter(
                isPresented: $showPicker,
                allowedContentTypes: selectFolder ? [.folder] : [.data],
                allowsMultipleSelection: !selectFolder
            ) { result in
                Task { @MainActor in
                    switch result {
                    case .success(let urls):
                        guard ownsFiles else { return }
                        await model.importItems(urls)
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
