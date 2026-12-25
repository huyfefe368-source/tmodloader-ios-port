import Foundation

/// This app is a native import/diagnostic scaffold, not a Terraria runtime.
/// There is deliberately no executable-memory probe or launch mechanism.
struct PortStatus: Equatable {
    let jitRequired: Bool
    let authorizedJitVerified: Bool
    let managedEngineLinked: Bool
    let lawfulGameFilesVerified: Bool
    let graphicsBridgeReady: Bool

    var launchReady: Bool {
        jitRequired && authorizedJitVerified && managedEngineLinked &&
        lawfulGameFilesVerified && graphicsBridgeReady
    }

    // Initial compatibility target from the repository's upstream audit.
    // This is not the version of any imported file or a playable release.
    static let targetTerrariaVersion = "1.4.4.9"

    static let scaffold = PortStatus(
        jitRequired: true, authorizedJitVerified: false,
        managedEngineLinked: false, lawfulGameFilesVerified: false,
        graphicsBridgeReady: false
    )

    static var executionEnvironment: String {
#if targetEnvironment(simulator)
        return "iOS Simulator — không phải thiết bị thật"
#else
        return "Thiết bị iOS"
#endif
    }

    static var architecture: String {
#if arch(arm64)
        return "arm64"
#elseif arch(x86_64)
        return "x86_64"
#else
        return "Chưa xác định"
#endif
    }
}


enum LaunchBlocker: String, Hashable {
    case localData, jit, managedEngine, gameDataVerification, graphics, launchAdapter

    var message: String {
        switch self {
        case .localData: return "Chọn bản sao dữ liệu cục bộ."
        case .jit: return "Chưa xác minh JIT được hỗ trợ trên thiết bị thật."
        case .managedEngine: return "Chưa liên kết engine quản lý."
        case .gameDataVerification: return "Chưa xác minh quyền sử dụng và khả năng tương thích của dữ liệu game."
        case .graphics: return "Chưa tích hợp cầu nối đồ họa/vòng đời game."
        case .launchAdapter: return "Chưa có bộ khởi chạy engine thật."
        }
    }
}

/// Selecting a local copy is only one prerequisite. A receipt, manifest,
/// version label or successful native build never changes the engine gates.
struct LauncherGate: Equatable {
    let status: PortStatus
    let selectedImportID: UUID?
    let launchAdapterAvailable: Bool

    var blockers: [LaunchBlocker] {
        var result: [LaunchBlocker] = []
        if selectedImportID == nil { result.append(.localData) }
        if !status.jitRequired || !status.authorizedJitVerified { result.append(.jit) }
        if !status.managedEngineLinked { result.append(.managedEngine) }
        if !status.lawfulGameFilesVerified { result.append(.gameDataVerification) }
        if !status.graphicsBridgeReady { result.append(.graphics) }
        if !launchAdapterAvailable { result.append(.launchAdapter) }
        return result
    }

    var canPlay: Bool {
        blockers.isEmpty && status.launchReady
    }
}
