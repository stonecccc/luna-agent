import Foundation

/// Persisted state of the A/B runtime slots under Zone 2 (`runtime/slot-state.json`).
public struct LunaSlotState: Codable, Sendable, Equatable {
    public var activeVersion: String?
    public var previousStableVersion: String?
    public var lastGoodVersion: String?
    public var lastUpdatedAt: Date?
    public var lastRollbackReason: String?
    public var lastRollbackAt: Date?

    public init(
        activeVersion: String? = nil,
        previousStableVersion: String? = nil,
        lastGoodVersion: String? = nil,
        lastUpdatedAt: Date? = nil,
        lastRollbackReason: String? = nil,
        lastRollbackAt: Date? = nil
    ) {
        self.activeVersion = activeVersion
        self.previousStableVersion = previousStableVersion
        self.lastGoodVersion = lastGoodVersion
        self.lastUpdatedAt = lastUpdatedAt
        self.lastRollbackReason = lastRollbackReason
        self.lastRollbackAt = lastRollbackAt
    }

    enum CodingKeys: String, CodingKey {
        case activeVersion
        case previousStableVersion
        case lastGoodVersion
        case lastUpdatedAt
        case lastRollbackReason
        case lastRollbackAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.activeVersion = try container.decodeIfPresent(String.self, forKey: .activeVersion)
        self.previousStableVersion = try container.decodeIfPresent(String.self, forKey: .previousStableVersion)
        self.lastGoodVersion = try container.decodeIfPresent(String.self, forKey: .lastGoodVersion)
        self.lastUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .lastUpdatedAt)
        self.lastRollbackReason = try container.decodeIfPresent(String.self, forKey: .lastRollbackReason)
        self.lastRollbackAt = try container.decodeIfPresent(Date.self, forKey: .lastRollbackAt)
    }
}

public enum LunaSlotManagerError: Error, LocalizedError, Sendable, Equatable {
    case invalidVersion(String)
    case slotMissingEntrypoint(String)
    case sourceMissingEntrypoint(String)
    case noPreviousStableSlot
    case embeddedNpmUnavailable
    case npmInstallFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidVersion:
            return "安装包版本号无效，请重新检查更新。"
        case .slotMissingEntrypoint:
            return "本机助手程序文件不完整，请尝试恢复到上一版本。"
        case .sourceMissingEntrypoint:
            return "下载的更新包不完整，已自动取消本次更新。"
        case .noPreviousStableSlot:
            return "当前没有可退回的上一稳定版本。"
        case .embeddedNpmUnavailable:
            return "应用内置的更新组件缺失，请重新安装独立版应用。"
        case let .npmInstallFailed(detail):
            return detail.isEmpty ? "下载新版助手失败，请检查网络后重试。" : detail
        }
    }
}

/// Manages A/B runtime slots (Zone 2) and pre-upgrade safety snapshots (Zone 4)
/// without ever mutating or wiping sacred user data (Zone 3 / `~/.openmausbot`).
public final class LunaEngineSlotManager: @unchecked Sendable {
    public let layout: LunaStandaloneZoneLayout
    private let fileManager: FileManager
    private let maxBackupRetention: Int

    public init(
        layout: LunaStandaloneZoneLayout,
        fileManager: FileManager = .default,
        maxBackupRetention: Int = 5
    ) {
        self.layout = layout
        self.fileManager = fileManager
        self.maxBackupRetention = max(1, maxBackupRetention)
    }

    // MARK: - State Persistence

    public func loadState() -> LunaSlotState {
        guard let data = try? Data(contentsOf: layout.slotStateFile) else {
            return LunaSlotState()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(LunaSlotState.self, from: data)) ?? LunaSlotState()
    }

    public func saveState(_ state: LunaSlotState) throws {
        try layout.ensureSkeletonDirectories(fileManager: fileManager)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try data.write(to: layout.slotStateFile, options: [.atomic])
    }

    // MARK: - Slot Inspection

    public func listInstalledSlotVersions() -> [String] {
        guard let entries = try? fileManager.contentsOfDirectory(
            at: layout.slotsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return entries.compactMap { url in
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir, !url.lastPathComponent.hasPrefix(".staging-") else { return nil }
            guard layout.entrypointScript(in: url, fileManager: fileManager) != nil else { return nil }
            return url.lastPathComponent
        }.sorted()
    }

    public func resolvedCurrentSlotVersion() -> String? {
        if let target = try? fileManager.destinationOfSymbolicLink(atPath: layout.currentSlotSymlink.path) {
            let name = URL(fileURLWithPath: target).lastPathComponent
            let dir = layout.slotDirectory(forVersion: name)
            if layout.entrypointScript(in: dir, fileManager: fileManager) != nil {
                return name
            }
        }
        let state = loadState()
        if let active = state.activeVersion {
            let dir = layout.slotDirectory(forVersion: active)
            if layout.entrypointScript(in: dir, fileManager: fileManager) != nil {
                return active
            }
        }
        return nil
    }

    public func entrypointForSlot(version: String) -> URL? {
        let dir = layout.slotDirectory(forVersion: version)
        return layout.entrypointScript(in: dir, fileManager: fileManager)
    }

    // MARK: - Stage / Seed Slot (Atomic, Non-Destructive)

    /// Copies a verified OpenMausBot runtime directory (e.g. bundled seed or read-only external runtime)
    /// into a new isolated slot `slots/<version>` atomically. Never modifies `sourceDirectory`.
    @discardableResult
    public func stageSlot(from sourceDirectory: URL, version: String? = nil) throws -> String {
        try layout.ensureSkeletonDirectories(fileManager: fileManager)
        guard layout.entrypointScript(in: sourceDirectory, fileManager: fileManager) != nil else {
            throw LunaSlotManagerError.sourceMissingEntrypoint(sourceDirectory.path)
        }

        let resolvedVersion = LunaStandaloneZoneLayout.sanitizeVersionComponent(
            version
                ?? layout.packageVersion(in: sourceDirectory, fileManager: fileManager)
                ?? "local"
        )
        guard !resolvedVersion.isEmpty else {
            throw LunaSlotManagerError.invalidVersion(version ?? "")
        }

        let destination = layout.slotDirectory(forVersion: resolvedVersion)
        let stagingDir = layout.slotsDirectory.appendingPathComponent(".staging-\(resolvedVersion)-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: stagingDir) }

        try fileManager.copyItem(at: sourceDirectory, to: stagingDir)
        guard layout.entrypointScript(in: stagingDir, fileManager: fileManager) != nil else {
            throw LunaSlotManagerError.slotMissingEntrypoint(resolvedVersion)
        }

        if fileManager.fileExists(atPath: destination.path) {
            let backupOld = layout.slotsDirectory.appendingPathComponent(".replacing-\(resolvedVersion)-\(UUID().uuidString)", isDirectory: true)
            try fileManager.moveItem(at: destination, to: backupOld)
            do {
                try fileManager.moveItem(at: stagingDir, to: destination)
                try? fileManager.removeItem(at: backupOld)
            } catch {
                try? fileManager.moveItem(at: backupOld, to: destination)
                throw error
            }
        } else {
            try fileManager.moveItem(at: stagingDir, to: destination)
        }

        return resolvedVersion
    }

    /// Ensures at least one usable slot exists by seeding from:
    /// 1) Existing active slot
    /// 2) Any installed valid slot under Zone 2
    /// 3) Bundled engine seed inside app Resources (`Contents/Resources/runtime/openmausbot`)
    /// 4) Existing local external runtime (`~/.local/share/openmausbot/runtime`, read-only copy)
    public func ensureSeededActiveSlot() throws -> String? {
        if let active = resolvedCurrentSlotVersion() {
            return active
        }
        if let firstInstalled = listInstalledSlotVersions().last {
            try activateSlot(version: firstInstalled)
            return firstInstalled
        }
        if let bundledSeed = layout.bundledEngineSeedDirectory,
           layout.entrypointScript(in: bundledSeed, fileManager: fileManager) != nil {
            let staged = try stageSlot(from: bundledSeed)
            try activateSlot(version: staged)
            return staged
        }
        if layout.entrypointScript(in: layout.externalLocalRuntimeDirectory, fileManager: fileManager) != nil {
            let staged = try stageSlot(from: layout.externalLocalRuntimeDirectory)
            try activateSlot(version: staged)
            return staged
        }
        return nil
    }

    /// Installs a specific OpenMausBot npm version into an isolated staging slot using the embedded Node 24 npm CLI.
    /// Zero dependency on external Homebrew / NVM / 3009 / 3010 wrapper scripts.
    public func installSlotUsingEmbeddedNpm(version: String) async throws -> String {
        #if os(macOS)
        let cleanVersion = LunaStandaloneZoneLayout.sanitizeVersionComponent(version)
        guard !cleanVersion.isEmpty else {
            throw LunaSlotManagerError.invalidVersion(version)
        }
        guard let nodeURL = layout.embeddedNodeExecutable,
              let npmURL = layout.embeddedNpmExecutable,
              fileManager.isExecutableFile(atPath: nodeURL.path),
              fileManager.fileExists(atPath: npmURL.path)
        else {
            throw LunaSlotManagerError.embeddedNpmUnavailable
        }

        try layout.ensureSkeletonDirectories(fileManager: fileManager)
        let stagingDir = layout.slotsDirectory.appendingPathComponent(".staging-\(cleanVersion)-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        // Register cleanup immediately after creating stagingDir so failed installs never leak .staging-* directories.
        defer { try? fileManager.removeItem(at: stagingDir) }

        let stderrLogURL = stagingDir.appendingPathComponent(".npm-install-stderr.log", isDirectory: false)
        _ = fileManager.createFile(atPath: stderrLogURL.path, contents: nil, attributes: [.posixPermissions: 0o600])

        let nodeBinDir = nodeURL.deletingLastPathComponent().path
        let packageSpec = (cleanVersion == "latest") ? "openmausbot@latest" : "openmausbot@\(cleanVersion)"

        try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = nodeURL
            process.arguments = [
                npmURL.path,
                "install",
                "--prefix", stagingDir.path,
                "--no-audit",
                "--no-fund",
                "--omit=dev",
                packageSpec,
            ]
            process.currentDirectoryURL = stagingDir
            process.environment = [
                "PATH": "\(nodeBinDir):/usr/bin:/bin:/usr/sbin:/sbin",
                "NO_COLOR": "1",
                "npm_config_update_notifier": "false",
            ]

            // Redirect stdout to /dev/null and stderr to a temp file to eliminate 64KB Pipe buffer deadlocks.
            let stderrHandle = try FileHandle(forWritingTo: stderrLogURL)
            defer { try? stderrHandle.close() }
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = stderrHandle

            try process.run()
            process.waitUntilExit()

            guard process.terminationStatus == 0 else {
                try? stderrHandle.close()
                let errData = (try? Data(contentsOf: stderrLogURL)) ?? Data()
                let errText = String(data: errData.prefix(4096), encoding: .utf8) ?? ""
                throw LunaSlotManagerError.npmInstallFailed(
                    errText.isEmpty ? "下载新版助手失败，请检查网络后重试。" : "下载新版助手未完成，请检查网络后重试。"
                )
            }
        }.value

        try? fileManager.removeItem(at: stderrLogURL)
        let installedVersion = layout.packageVersion(in: stagingDir, fileManager: fileManager) ?? cleanVersion
        return try stageSlot(from: stagingDir, version: installedVersion)
        #else
        throw LunaSlotManagerError.embeddedNpmUnavailable
        #endif
    }

    // MARK: - Atomic A/B Slot Activation & Rollback

    /// Atomically points `runtime/current` to `slots/<version>` and records the previous active slot
    /// in `runtime/previous` and `slot-state.json` so 3-second rollback can restore it immediately.
    @discardableResult
    public func activateSlot(version: String) throws -> LunaSlotState {
        try layout.ensureSkeletonDirectories(fileManager: fileManager)
        let clean = LunaStandaloneZoneLayout.sanitizeVersionComponent(version)
        let targetDir = layout.slotDirectory(forVersion: clean)
        guard layout.entrypointScript(in: targetDir, fileManager: fileManager) != nil else {
            throw LunaSlotManagerError.slotMissingEntrypoint(clean)
        }

        var state = loadState()
        let priorActive = resolvedCurrentSlotVersion() ?? state.activeVersion

        if let priorActive, priorActive != clean {
            state.previousStableVersion = priorActive
            let priorDir = layout.slotDirectory(forVersion: priorActive)
            if fileManager.fileExists(atPath: priorDir.path) {
                try replaceSymlinkAtomically(at: layout.previousSlotSymlink, destination: "slots/\(priorActive)")
            }
        }

        try replaceSymlinkAtomically(at: layout.currentSlotSymlink, destination: "slots/\(clean)")
        state.activeVersion = clean
        state.lastUpdatedAt = Date()
        try saveState(state)
        return state
    }

    /// Marks the currently active slot as verified healthy (passed all 6 startup probes).
    public func markActiveSlotHealthy(version: String) throws {
        var state = loadState()
        state.activeVersion = version
        state.lastGoodVersion = version
        state.lastUpdatedAt = Date()
        try saveState(state)
    }

    /// Atomically rolls back `runtime/current` to `previousStableVersion` (or `lastGoodVersion`).
    @discardableResult
    public func rollbackToPreviousStable(reason: String) throws -> String {
        var state = loadState()
        let current = resolvedCurrentSlotVersion() ?? state.activeVersion
        let candidate = [state.previousStableVersion, state.lastGoodVersion]
            .compactMap { $0 }
            .first { ver in
                ver != current && layout.entrypointScript(in: layout.slotDirectory(forVersion: ver), fileManager: fileManager) != nil
            }

        guard let targetVersion = candidate else {
            throw LunaSlotManagerError.noPreviousStableSlot
        }

        try replaceSymlinkAtomically(at: layout.currentSlotSymlink, destination: "slots/\(targetVersion)")
        state.activeVersion = targetVersion
        state.lastRollbackReason = reason
        state.lastRollbackAt = Date()
        state.lastUpdatedAt = Date()
        try saveState(state)
        return targetVersion
    }

    // MARK: - Zone 4 Pre-Upgrade Safety Backup (Read-Only Copy of Critical Metadata)

    /// Creates a read-only metadata snapshot under `backups/pre-<targetVersion>` before switching slots.
    /// Never modifies or deletes anything in `dataDirectory`.
    @discardableResult
    public func createPreUpgradeBackup(targetVersion: String, dataDirectory: URL) throws -> URL {
        try layout.ensureSkeletonDirectories(fileManager: fileManager)
        let backupDir = layout.backupDirectory(preVersion: targetVersion)
        if fileManager.fileExists(atPath: backupDir.path) {
            try fileManager.removeItem(at: backupDir)
        }
        try fileManager.createDirectory(at: backupDir, withIntermediateDirectories: true)
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backupDir.path)

        let criticalFiles = ["config.json", "bots.json", "routines.json", "app-triggers.json", "data-format"]
        for fileName in criticalFiles {
            let src = dataDirectory.appendingPathComponent(fileName, isDirectory: false)
            guard fileManager.fileExists(atPath: src.path) else { continue }
            let dst = backupDir.appendingPathComponent(fileName, isDirectory: false)
            try fileManager.copyItem(at: src, to: dst)
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dst.path)
        }

        pruneOldBackups()
        return backupDir
    }

    // MARK: - Helpers

    private func replaceSymlinkAtomically(at linkURL: URL, destination relativeTarget: String) throws {
        let tmpLink = linkURL.deletingLastPathComponent()
            .appendingPathComponent(".tmp-link-\(UUID().uuidString)", isDirectory: false)
        try? fileManager.removeItem(at: tmpLink)
        try fileManager.createSymbolicLink(atPath: tmpLink.path, withDestinationPath: relativeTarget)
        if rename(tmpLink.path, linkURL.path) != 0 {
            let errCode = errno
            try? fileManager.removeItem(at: tmpLink)
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(errCode),
                userInfo: [NSLocalizedDescriptionKey: "Failed to switch symlink atomically (errno \(errCode))"]
            )
        }
    }

    private func pruneOldBackups() {
        guard let entries = try? fileManager.contentsOfDirectory(
            at: layout.backupsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let sorted = entries.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }
        if sorted.count > maxBackupRetention {
            for obsolete in sorted.dropFirst(maxBackupRetention) {
                try? fileManager.removeItem(at: obsolete)
            }
        }
    }
}
