import Foundation
import LunaCore

// MARK: - 录音「本地快转初筛 + Gemini 原生多说话人精修」混合调度服务

extension LunaWatchDiaryManager {
    func performHybridOrDirectTranscription(id: String, fileURL: URL) async {
        guard let idx = segments.firstIndex(where: { $0.id == id }) else { return }
        let localEngine = AppleLocalSpeechEngine(preferOnDevice: settings.preferOnDeviceSpeech)

        switch settings.transcriptionMode {
        case .local:
            await runSinglePassLocal(id: id, fileURL: fileURL, localEngine: localEngine)
        case .api:
            await runDirectCloudWithFallback(id: id, fileURL: fileURL, localEngine: localEngine)
        case .hybrid:
            await runHybridTwoStage(
                id: id,
                duration: segments[idx].duration,
                fileURL: fileURL,
                localEngine: localEngine
            )
        }
    }

    /// 手动一键精细整理并识别说话人（可对任意保留原录音的片段随时触发）
    func refineSegmentWithAPI(id: String, userInitiated: Bool = true) async {
        guard !activeTranscriptionIds.contains(id),
              let idx = segments.firstIndex(where: { $0.id == id })
        else { return }

        let fileURL = existingAudioURL(for: segments[idx])
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            if userInitiated {
                statusBanner = "这段原录音已按设置清理，无法再次云端精修"
            }
            return
        }

        let channel = resolvedSTTChannel()
        guard channel.isReady else {
            if userInitiated {
                statusBanner = "尚未配好云端整理密钥，已保留本地快速草稿"
            }
            return
        }

        activeTranscriptionIds.insert(id)
        defer { activeTranscriptionIds.remove(id) }

        if userInitiated {
            segments[idx].errorMessage = nil
            statusBanner = "正在精细整理并区分说话人…"
        }

        do {
            let (diarized, engineName) = try await executeCloudDiarizedPass(fileURL: fileURL, channel: channel)
            applyCloudResult(
                segmentId: id,
                result: diarized,
                engineName: engineName,
                userInitiated: userInitiated
            )
        } catch {
            if let i = segments.firstIndex(where: { $0.id == id }) {
                segments[i].updatedAt = Date()
                savePersistedState()
            }
            let msg = APIClient.friendlyErrorMessage(error, fallback: "云端暂时不可用")
            statusBanner = "文字草稿已保住，精细整理稍后再试（\(msg)）"
        }
    }

    /// 点击说话人标签改名，整段对话即时批量替换
    func renameSpeaker(segmentId: String, rawSpeaker: String, newName: String) {
        guard let idx = segments.firstIndex(where: { $0.id == segmentId }) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        var aliases = segments[idx].speakerAliases ?? [:]
        if trimmed.isEmpty {
            aliases.removeValue(forKey: rawSpeaker)
        } else {
            aliases[rawSpeaker] = trimmed
        }
        segments[idx].speakerAliases = aliases.isEmpty ? nil : aliases
        if let turns = segments[idx].speakerTurns, !turns.isEmpty {
            segments[idx].transcript = WatchDiaryDiarizationParser.formatTranscript(turns: turns, aliases: aliases)
        }
        let now = Date()
        segments[idx].updatedAt = now
        lastUpdatedAt = now
        savePersistedState()
    }

    // MARK: - 手表偏好双向同步

    func syncWatchPreferencesToWatch() {
        #if os(iOS)
            let payload: [String: Any] = [
                "watchPreferences": [
                    "autoRefineImportant": settings.transcriptionMode != .local,
                    "displayAsMood": settings.watchMoodDisplayEnabled,
                    "checkIntervalMinutes": settings.watchMoodCheckIntervalMinutes,
                    "updatedAt": Date().timeIntervalSince1970,
                ],
            ]
            sendToWatch(payload, alwaysTransferUserInfo: true)
        #endif
    }

    func applyWatchPreferencesFromWatch(_ prefs: [String: Any]) {
        var changed = false
        if let displayMood = prefs["displayAsMood"] as? Bool,
           settings.watchMoodDisplayEnabled != displayMood
        {
            settings.watchMoodDisplayEnabled = displayMood
            changed = true
        }
        if let interval = prefs["checkIntervalMinutes"] as? Int,
           WatchMoodCheckInterval(rawValue: interval) != nil,
           settings.watchMoodCheckIntervalMinutes != interval
        {
            settings.watchMoodCheckIntervalMinutes = interval
            changed = true
        }
        if let autoRefine = prefs["autoRefineImportant"] as? Bool {
            if autoRefine, settings.transcriptionMode == .local {
                settings.transcriptionMode = .hybrid
                changed = true
            } else if !autoRefine, settings.transcriptionMode == .hybrid {
                settings.transcriptionMode = .local
                changed = true
            }
        }
        if changed {
            saveSettings()
        }
    }

    // MARK: - 内部三路径执行

    private func runSinglePassLocal(id: String, fileURL: URL, localEngine: AppleLocalSpeechEngine) async {
        do {
            let text = try await localEngine.transcribe(audioURL: fileURL)
            commitLocalDraft(
                segmentId: id,
                text: text,
                engineName: localEngine.engineName,
                evaluation: nil,
                shouldRefine: false
            )
        } catch {
            markTranscriptionFailed(segmentId: id, error: error)
        }
    }

    private func runHybridTwoStage(
        id: String,
        duration: TimeInterval,
        fileURL: URL,
        localEngine: AppleLocalSpeechEngine
    ) async {
        do {
            let draft = try await localEngine.transcribe(audioURL: fileURL)
            let eval = WatchDiaryValueTriage.evaluate(
                transcript: draft,
                durationSeconds: duration,
                sensitivity: settings.hybridSensitivity
            )
            let channel = resolvedSTTChannel()
            let willRefineNow = eval.shouldRefineWithAPI && channel.isReady

            commitLocalDraft(
                segmentId: id,
                text: draft,
                engineName: localEngine.engineName,
                evaluation: eval,
                shouldRefine: eval.shouldRefineWithAPI
            )

            guard willRefineNow else {
                if eval.shouldRefineWithAPI, !channel.isReady {
                    statusBanner = "已识别为重要录音并保留草稿；配置云端密钥后可一键精细分人"
                }
                return
            }

            do {
                let (diarized, engineName) = try await executeCloudDiarizedPass(fileURL: fileURL, channel: channel)
                applyCloudResult(segmentId: id, result: diarized, engineName: engineName, userInitiated: false)
            } catch {
                LunaLog.audio
                    .notice("hybrid cloud refinement deferred: \(error.localizedDescription, privacy: .public)")
                statusBanner = "快速草稿已保住，精细整理暂未连通，可稍后点「精细整理」重试"
            }
        } catch {
            // 本地识别失败时若云端就绪直接兜底走云端，绝不白丢
            let channel = resolvedSTTChannel()
            if channel.isReady {
                do {
                    let (diarized, engineName) = try await executeCloudDiarizedPass(fileURL: fileURL, channel: channel)
                    applyCloudResult(segmentId: id, result: diarized, engineName: engineName, userInitiated: false)
                    return
                } catch {
                    markTranscriptionFailed(segmentId: id, error: error)
                    return
                }
            }
            markTranscriptionFailed(segmentId: id, error: error)
        }
    }

    private func runDirectCloudWithFallback(id: String, fileURL: URL, localEngine: AppleLocalSpeechEngine) async {
        let channel = resolvedSTTChannel()
        guard channel.isReady else {
            statusBanner = "云端整理尚未配置完整，已自动改用手机本地快速出字"
            await runSinglePassLocal(id: id, fileURL: fileURL, localEngine: localEngine)
            return
        }
        do {
            let (diarized, engineName) = try await executeCloudDiarizedPass(fileURL: fileURL, channel: channel)
            applyCloudResult(segmentId: id, result: diarized, engineName: engineName, userInitiated: false)
        } catch {
            LunaLog.audio
                .notice(
                    "cloud STT unavailable, falling back to local speech: \(error.localizedDescription, privacy: .public)"
                )
            do {
                let draft = try await localEngine.transcribe(audioURL: fileURL)
                commitLocalDraft(
                    segmentId: id,
                    text: draft,
                    engineName: localEngine.engineName,
                    evaluation: nil,
                    shouldRefine: true
                )
                statusBanner = "云端暂时不可用，已用手机本地快速保住草稿"
            } catch {
                markTranscriptionFailed(segmentId: id, error: error)
            }
        }
    }

    private func executeCloudDiarizedPass(
        fileURL: URL,
        channel: ResolvedSTTChannel
    ) async throws -> (WatchDiaryDiarizedResult, String) {
        switch settings.apiProvider {
        case .googleAIStudio:
            let engine = GeminiNativeSTTEngine(
                baseURL: channel.baseURL,
                model: settings.apiModel,
                apiKey: channel.apiKey
            )
            let result = try await engine.transcribeWithDiarization(
                audioURL: fileURL,
                enableDiarization: settings.enableSpeakerDiarization
            )
            return (result, engine.engineName)
        case .openAICompatible:
            let engine = OpenAICompatibleSTTEngine(
                baseURL: channel.baseURL,
                model: settings.apiModel,
                apiKey: channel.apiKey
            )
            let text = try await engine.transcribe(audioURL: fileURL)
            let result = WatchDiaryDiarizedResult(turns: [], formattedText: text, speakerCount: 1)
            return (result, engine.engineName)
        }
    }

    private func commitLocalDraft(
        segmentId: String,
        text: String,
        engineName: String,
        evaluation: WatchDiaryTriageEvaluation?,
        shouldRefine: Bool
    ) {
        guard let i = segments.firstIndex(where: { $0.id == segmentId }) else { return }
        let now = Date()
        segments[i].transcript = text
        segments[i].status = .completed
        segments[i].errorMessage = nil
        segments[i].engineUsed = engineName
        segments[i].transcriptTier = .localDraft
        segments[i].triageScore = evaluation?.score
        segments[i].triageReasons = evaluation?.reasons
        segments[i].needsAPIRefinement = shouldRefine
        segments[i].updatedAt = now
        lastUpdatedAt = now
        savePersistedState()
        autoExtractBehaviorTagsFromTranscript(text, dayKey: segments[i].dayKey)

        // 关键护栏：仅当无需后续 API 精修时，才允许按「转完不保留」清理原音频
        if settings.audioRetentionPolicy == .deleteAfterTranscription, !shouldRefine {
            _ = cleanAudioFileIfSafe(segmentId: segmentId, now: now, ignoreActiveCheck: true)
        }
    }

    private func applyCloudResult(
        segmentId: String,
        result: WatchDiaryDiarizedResult,
        engineName: String,
        userInitiated: Bool
    ) {
        guard let i = segments.firstIndex(where: { $0.id == segmentId }) else { return }
        let now = Date()
        let aliases = segments[i].speakerAliases ?? [:]
        segments[i].speakerTurns = result.turns.isEmpty ? nil : result.turns
        let finalTranscript = result.turns.isEmpty
            ? result.formattedText
            : WatchDiaryDiarizationParser.formatTranscript(turns: result.turns, aliases: aliases)
        segments[i].transcript = finalTranscript
        segments[i].status = .completed
        segments[i].errorMessage = nil
        segments[i].engineUsed = engineName
        segments[i].transcriptTier = .apiRefined
        segments[i].needsAPIRefinement = false
        segments[i].updatedAt = now
        lastUpdatedAt = now
        savePersistedState()
        autoExtractBehaviorTagsFromTranscript(finalTranscript, dayKey: segments[i].dayKey)

        if result.speakerCount > 1 {
            statusBanner = "已完成精细整理，识别出 \(result.speakerCount) 位说话人"
        } else if userInitiated {
            statusBanner = "已完成精细整理"
        }

        if settings.audioRetentionPolicy == .deleteAfterTranscription {
            _ = cleanAudioFileIfSafe(segmentId: segmentId, now: now, ignoreActiveCheck: true)
        }
    }

    private func markTranscriptionFailed(segmentId: String, error: Error) {
        guard let i = segments.firstIndex(where: { $0.id == segmentId }) else { return }
        segments[i].status = .failed
        segments[i].errorMessage = APIClient.friendlyErrorMessage(error, fallback: "语音整理暂时失败，点一下即可重试。")
        segments[i].updatedAt = Date()
        savePersistedState()
    }
}
