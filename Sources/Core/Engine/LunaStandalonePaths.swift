import Foundation

/// Four-zone physical isolation layout for Luna Agent macOS Direct (non-sandboxed standalone app).
///
/// Zones:
/// 1. App Shell (read-only bundle): embedded static Node 24 LTS runtime under Contents/Resources/runtime/node
/// 2. Runtime Hot-Update Area (A/B slots): ~/Library/Application Support/LunaAgent/runtime/{slots,current}
/// 3. Sacred User Data Area (never wiped by upgrades): ~/Library/Application Support/LunaAgent/data
///    (plus read-only in-place detection of ~/.openmausbot without moving or modifying it)
/// 4. Upgrade Safety Vault (automatic snapshots): ~/Library/Application Support/LunaAgent/backups
public struct LunaStandaloneZoneLayout: Sendable, Equatable {
    public let appSupportRoot: URL
    public let homeDirectory: URL
    public let embeddedRuntimeRoot: URL?

    public init(
        appSupportRoot: URL,
        homeDirectory: URL,
        embeddedRuntimeRoot: URL?
    ) {
        self.appSupportRoot = appSupportRoot
        self.homeDirectory = homeDirectory
        self.embeddedRuntimeRoot = embeddedRuntimeRoot
    }

    public static func live(bundle: Bundle = .main, fileManager: FileManager = .default) -> LunaStandaloneZoneLayout {
        #if os(macOS)
        let home = fileManager.homeDirectoryForCurrentUser
        #else
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        #endif
        let baseSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let appSupportRoot = baseSupport.appendingPathComponent("LunaAgent", isDirectory: true)
        let embedded = bundle.resourceURL?
            .appendingPathComponent("runtime", isDirectory: true)
            .appendingPathComponent("node", isDirectory: true)
        return LunaStandaloneZoneLayout(
            appSupportRoot: appSupportRoot,
            homeDirectory: home,
            embeddedRuntimeRoot: embedded
        )
    }

    // MARK: - Zone 1: Read-only Embedded Node Runtime

    public var embeddedNodeExecutable: URL? {
        embeddedRuntimeRoot?
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("node", isDirectory: false)
    }

    public var embeddedNpmExecutable: URL? {
        embeddedRuntimeRoot?
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("npm", isDirectory: false)
    }

    public var embeddedNodeMetadataFile: URL? {
        embeddedRuntimeRoot?
            .appendingPathComponent("runtime-node.json", isDirectory: false)
    }

    // MARK: - Zone 2: A/B Engine Slots

    public var runtimeRoot: URL {
        appSupportRoot.appendingPathComponent("runtime", isDirectory: true)
    }

    public var slotsDirectory: URL {
        runtimeRoot.appendingPathComponent("slots", isDirectory: true)
    }

    public var currentSlotSymlink: URL {
        runtimeRoot.appendingPathComponent("current", isDirectory: false)
    }

    public func slotDirectory(forVersion version: String) -> URL {
        let sanitized = version.trimmingCharacters(in: .whitespacesAndNewlines)
        return slotsDirectory.appendingPathComponent(sanitized, isDirectory: true)
    }

    // MARK: - Zone 3: Sacred User Data (Isolated New Data + Read-only Legacy Probe)

    public var managedDataDirectory: URL {
        appSupportRoot.appendingPathComponent("data", isDirectory: true)
    }

    /// Existing OpenMausBot data directory (~/.openmausbot). Phase 1 ONLY probes this read-only.
    public var legacyOpenMausBotDirectory: URL {
        homeDirectory.appendingPathComponent(".openmausbot", isDirectory: true)
    }

    // MARK: - Zone 4: Upgrade Safety Backups

    public var backupsDirectory: URL {
        appSupportRoot.appendingPathComponent("backups", isDirectory: true)
    }

    public func backupDirectory(preVersion version: String) -> URL {
        let sanitized = version.trimmingCharacters(in: .whitespacesAndNewlines)
        return backupsDirectory.appendingPathComponent("pre-\(sanitized)", isDirectory: true)
    }

    // MARK: - Skeleton Initialization (Idempotent, Never Touches Legacy Data)

    public func ensureSkeletonDirectories(fileManager: FileManager = .default) throws {
        for dir in [appSupportRoot, runtimeRoot, slotsDirectory, managedDataDirectory, backupsDirectory] {
            if !fileManager.fileExists(atPath: dir.path) {
                try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            }
        }
    }

    public func hasLegacyOpenMausBotData(fileManager: FileManager = .default) -> Bool {
        let botsFile = legacyOpenMausBotDirectory.appendingPathComponent("bots.json")
        let configFile = legacyOpenMausBotDirectory.appendingPathComponent("config.json")
        let dataFormat = legacyOpenMausBotDirectory.appendingPathComponent("data-format")
        return fileManager.fileExists(atPath: botsFile.path)
            || fileManager.fileExists(atPath: configFile.path)
            || fileManager.fileExists(atPath: dataFormat.path)
    }

    public func hasEmbeddedNodeExecutable(fileManager: FileManager = .default) -> Bool {
        guard let nodeURL = embeddedNodeExecutable else { return false }
        return fileManager.isExecutableFile(atPath: nodeURL.path)
    }

    public static func isRunningInAppSandbox(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        #if os(macOS)
        if let container = environment["APP_SANDBOX_CONTAINER_ID"], !container.isEmpty {
            return true
        }
        return false
        #else
        return true
        #endif
    }

    public static func distributionChannel(bundle: Bundle = .main) -> String {
        (bundle.object(forInfoDictionaryKey: "LunaDistributionChannel") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? "appstore"
    }
}
