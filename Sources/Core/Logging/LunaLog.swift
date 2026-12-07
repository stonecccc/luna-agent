import Foundation
import OSLog

/// Luna Agent 统一原生日志入口（基于苹果原生 `os.Logger`，零第三方依赖、隐私安全、低开销）
enum LunaLog {
    private static let subsystem: String = Bundle.main.bundleIdentifier ?? "ai.luna.agent"

    static let network = Logger(subsystem: subsystem, category: "network")
    static let sse = Logger(subsystem: subsystem, category: "sse")
    static let cache = Logger(subsystem: subsystem, category: "cache")
    static let audio = Logger(subsystem: subsystem, category: "audio")
    static let ui = Logger(subsystem: subsystem, category: "ui")
    static let security = Logger(subsystem: subsystem, category: "security")
    static let workspace = Logger(subsystem: subsystem, category: "workspace")
    static let watch = Logger(subsystem: subsystem, category: "watch")
}
