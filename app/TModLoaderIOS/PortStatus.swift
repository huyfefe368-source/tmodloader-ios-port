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
