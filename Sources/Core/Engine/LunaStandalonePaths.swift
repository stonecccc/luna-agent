import Foundation

/// How the standalone macOS app owns OpenMausBot user data (Zone 3).
public enum LunaDataOwnershipMode: String, Codable, Sendable, Equatable {
    /// Detected existing ~/.openmausbot data on this Mac; attach in-place without moving or mutating existing bots/history.
    case inPlaceLegacy
    /// Fresh install with no ~/.openmausbot data; use isolated ~/Library/Application Support/LunaAgent/data.
    case managedFresh

    public var humanLabel: String {
        switch self {
        case .inPlaceLegacy:
            return "原位接管本机原有助手与记录"
        case .managedFresh:
            return "独立全新数据空间"
        }
    }
}

/// Read-only inspection summary of existing ~/.openmausbot data.
public struct LunaLegacyDataSummary: Sendable, Equatable {
    public let exists: Bool
    public let botCount: Int
    public let hasConfigFile: Bool
    public let hasWorkspaces: Bool

    public init(exists: Bool, botCount: Int, hasConfigFile: Bool, hasWorkspaces: Bool) {
        self.exists = exists
        self.botCount = botCount
        self.hasConfigFile = hasConfigFile
        self.hasWorkspaces = hasWorkspaces
    }
}

/// Four-zone physical isolation layout for Luna Agent macOS Direct (non-sandboxed standalone app).
///
/// Zones:
/// 1. App Shell (read-only bundle): embedded static Node 24 LTS runtime under Contents/Resources/runtime/node
/// 2. Runtime Hot-Update Area (A/B slots): ~/Library/Application Support/LunaAgent/runtime/{slots,current,previous}
/// 3. Sacred User Data Area (never wiped by upgrades): ~/Library/Application Support/LunaAgent/data
///    (plus in-place non-destructive takeover of ~/.openmausbot when present)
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

    // MARK: - Zone 1: Read-only Embedded Node Runtime & Optional Bundled Engine Seed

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

    /// Optional pre-bundled OpenMausBot engine seed packaged alongside runtime/node in .dmg builds.
    public var bundledEngineSeedDirectory: URL? {
        embeddedRuntimeRoot?
            .deletingLastPathComponent()
            .appendingPathComponent("openmausbot", isDirectory: true)
    }

    /// Standard external OpenMausBot runtime directory installed on macOS (~/.local/share/openmausbot/runtime).
    /// Accessed read-only as an optional seed source when bootstrapping A/B slots; never mutated.
    public var externalLocalRuntimeDirectory: URL {
        homeDirectory
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("share", isDirectory: true)
            .appendingPathComponent("openmausbot", isDirectory: true)
            .appendingPathComponent("runtime", isDirectory: true)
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

    public var previousSlotSymlink: URL {
        runtimeRoot.appendingPathComponent("previous", isDirectory: false)
    }

    public var slotStateFile: URL {
        runtimeRoot.appendingPathComponent("slot-state.json", isDirectory: false)
    }

    public func slotDirectory(forVersion version: String) -> URL {
        let sanitized = Self.sanitizeVersionComponent(version)
        return slotsDirectory.appendingPathComponent(sanitized, isDirectory: true)
    }

    public static func sanitizeVersionComponent(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        let filtered = trimmed.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let joined = String(filtered).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return joined.isEmpty ? "default" : joined
    }

    public func entrypointScript(in slotDirectory: URL, fileManager: FileManager = .default) -> URL? {
        let candidates = [
            slotDirectory.appendingPathComponent("node_modules/openmausbot/cli.js", isDirectory: false),
            slotDirectory.appendingPathComponent("node_modules/openmausbot/dist-server/openmausbot.js", isDirectory: false),
            slotDirectory.appendingPathComponent("cli.js", isDirectory: false),
            slotDirectory.appendingPathComponent("dist-server/openmausbot.js", isDirectory: false),
        ]
        return candidates.first { fileManager.fileExists(atPath: $0.path) }
    }

    public func packageVersion(in slotDirectory: URL, fileManager: FileManager = .default) -> String? {
        let candidates = [
            slotDirectory.appendingPathComponent("node_modules/openmausbot/package.json", isDirectory: false),
            slotDirectory.appendingPathComponent("package.json", isDirectory: false),
        ]
        for candidate in candidates where fileManager.fileExists(atPath: candidate.path) {
            guard let data = try? Data(contentsOf: candidate),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let version = json["version"] as? String
            else { continue }
            let clean = version.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return clean }
        }
        return nil
    }

    // MARK: - Zone 3: Sacred User Data (Isolated New Data + In-Place Legacy Takeover)

    public var managedDataDirectory: URL {
        appSupportRoot.appendingPathComponent("data", isDirectory: true)
    }

    /// Existing OpenMausBot data directory (~/.openmausbot).
    /// When present, Phase 2 attaches to it in-place (OMB_DATA_DIR=~/.openmausbot) without moving or wiping files.
    public var legacyOpenMausBotDirectory: URL {
        homeDirectory.appendingPathComponent(".openmausbot", isDirectory: true)
    }

    public func resolveActiveDataDirectory(fileManager: FileManager = .default) -> (url: URL, mode: LunaDataOwnershipMode) {
        if hasLegacyOpenMausBotData(fileManager: fileManager) {
            return (legacyOpenMausBotDirectory, .inPlaceLegacy)
        }
        return (managedDataDirectory, .managedFresh)
    }

    public func inspectLegacyDataSummary(fileManager: FileManager = .default) -> LunaLegacyDataSummary {
        let exists = hasLegacyOpenMausBotData(fileManager: fileManager)
        guard exists else {
            return LunaLegacyDataSummary(exists: false, botCount: 0, hasConfigFile: false, hasWorkspaces: false)
        }
        let botsFile = legacyOpenMausBotDirectory.appendingPathComponent("bots.json", isDirectory: false)
        let configFile = legacyOpenMausBotDirectory.appendingPathComponent("config.json", isDirectory: false)
        let workspacesDir = legacyOpenMausBotDirectory.appendingPathComponent("workspaces", isDirectory: true)

        var botCount = 0
        if let data = try? Data(contentsOf: botsFile),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            let rawBots: [Any]?
            if let dict = obj as? [String: Any], let arr = dict["bots"] as? [Any] {
                rawBots = arr
            } else if let arr = obj as? [Any] {
                rawBots = arr
            } else {
                rawBots = nil
            }
            if let rawBots {
                // Count non-archived bots so legacy takeover matches /api/bots active list accurately.
                botCount = rawBots.filter { entry in
                    guard let dict = entry as? [String: Any] else { return true }
                    return (dict["archived"] as? Bool) != true
                }.count
            }
        }

        var isDir: ObjCBool = false
        let hasWorkspaces = fileManager.fileExists(atPath: workspacesDir.path, isDirectory: &isDir) && isDir.boolValue

        return LunaLegacyDataSummary(
            exists: true,
            botCount: botCount,
            hasConfigFile: fileManager.fileExists(atPath: configFile.path),
            hasWorkspaces: hasWorkspaces
        )
    }

    // MARK: - Zone 4: Upgrade Safety Backups

    public var backupsDirectory: URL {
        appSupportRoot.appendingPathComponent("backups", isDirectory: true)
    }

    public func backupDirectory(preVersion version: String) -> URL {
        let sanitized = Self.sanitizeVersionComponent(version)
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
