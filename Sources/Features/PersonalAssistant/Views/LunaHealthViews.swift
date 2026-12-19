import Charts
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 健康与情境扁平化首屏视图

struct LunaHealthScoreSectionView: View {
    @Environment(\.lunaLayoutClass) private var layoutClass
    private var health = LunaHealthManager.shared
    private var context = LunaContextManager.shared
    @Bindable private var assistant = PersonalAssistantStore.shared
    private var medicalUploads = LunaMedicalUploadStore.shared
    private var tiersStore = LunaSystemModelTiersStore.shared

    @State private var showAllRawMetrics = false
    @State private var showMedicalUploadSheet = false
    @State private var completedFocusIndices: Set<Int> = []
    private let presetQuestions = ["今天适合运动吗？", "结合今天行程怎么安排休息？", "为什么昨晚没睡好？"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let alert = health.snapshot.dualMetricAlert {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "heart.text.square.fill").font(.title3).foregroundStyle(.orange).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(alert.title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        Text(alert.detail).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }.padding(12).background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.orange.opacity(0.32), lineWidth: 1))
            }
            todayHeroCard
            healthMetricsGridSection
            if !context.snapshot.travelItems.isEmpty { travelHighlightCard }
            moodAndBehaviorTagsCard
            causalLedgerCard
            contextSummaryCard
            rawMetricsExpandableSection
        }
        .sheet(isPresented: $showMedicalUploadSheet) { LunaMedicalUploadSheet() }
        .task {
            await health.refreshWithAuthorizationEnsure()
            if context.hasAnyAuthorizedSource || context.usesPhoneAsSingleSource { await context.refreshAll() }
        }
    }

    private var todayHeroCard: some View {
        let s = health.snapshot, ai = s.aiAnalysis, score = ai?.score ?? s.overallScore
        let period = ai?.periodLabel ?? LunaHealthManager.currentPeriodLabel()
        let recColor: Color = s.recoveryTone == "green" ? LunaColors.success : (s.recoveryTone == "yellow" ? LunaColors.warning : (s.recoveryTone == "red" ? LunaColors.danger : LunaColors.secondaryText))
        let recLabel = s.recoveryTone == "green" ? "恢复良好" : (s.recoveryTone == "yellow" ? "状态平稳" : (s.recoveryTone == "red" ? "建议减负" : "今日状态"))
        let lim = LunaUIConfigStore.shared.current.assistant.healthActionsLimit; let actions: [String] = (ai?.actions?.isEmpty == false ? Array(ai!.actions!.prefix(lim))
            : (ai?.signals.isEmpty == false ? Array(ai!.signals.prefix(lim)) : Array(context.crossDomainInsights(health: s).prefix(lim))))
        let exLoad: Int = s.exerciseMinutes.flatMap { $0 > 0 ? Int($0.rounded()) : nil }
            ?? s.activeEnergyKcal.flatMap { $0 > 0 ? Int(($0 / 8.0).rounded()) : nil }
            ?? s.steps.flatMap { $0 > 0 ? min(100, Int((Double($0) / 120.0).rounded())) : nil } ?? 0
        let todayBar = min(max(Double(exLoad) / 80.0, 0.22), 1.0)
        let todayKey = LunaContextManager.dayKey(for: Date())
        let histBars = health.dailyHistory.filter { $0.dayKey < todayKey }.suffix(6).map { min(max(($0.exerciseMinutes ?? (($0.activeEnergyKcal ?? 0) / 8.0)) / 80.0, 0.18), 0.96) }
        let bars = histBars.count == 6 ? histBars + [todayBar] : [0.451, 0.616, 0.396, 0.682, 0.517, 0.638, todayBar]
        let dayLabels = ["一", "二", "三", "四", "五", "六", "今"]

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 0) {
                    VStack(spacing: 8) {
                        ZStack {
                            Circle().trim(from: 0, to: 240.0 / 360.0).stroke(LunaColors.surfaceElevated, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(150))
                            Circle().trim(from: 0, to: (240.0 / 360.0) * (score.map { min(max(Double($0) / 100.0, 0.04), 1.0) } ?? 0))
                                .stroke(recColor, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(150))
                            VStack(spacing: 1) {
                                Text(score.map { "\($0)" } ?? "--").font(.system(.largeTitle, design: .rounded).weight(.semibold).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
                                Text(score != nil ? "分" : "待评估").font(.caption.weight(.medium)).foregroundStyle(recColor)
                            }.offset(y: 4)
                        }.frame(width: 112, height: 112)
                        HStack(spacing: 4) {
                            Text("恢复").font(.caption).foregroundStyle(LunaColors.secondaryText)
                            Text("·").font(.caption).foregroundStyle(LunaColors.tertiaryText)
                            Text(recLabel).font(.caption.weight(.medium)).foregroundStyle(recColor).lineLimit(1)
                        }
                    }.frame(maxWidth: .infinity)

                    Rectangle().fill(LunaColors.separator).frame(width: 0.5, height: 128).padding(.horizontal, 12)

                    NavigationLink { LunaHealthMetricDetailView(kind: .exerciseMinutes) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 4) {
                                Text("7 天运动负荷").font(.system(.caption, design: .monospaced).weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                                Spacer(minLength: 2)
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText)
                            }
                            HStack(alignment: .lastTextBaseline, spacing: 5) {
                                Text(exLoad > 0 ? "\(exLoad)" : "--").font(.system(.title, design: .rounded).weight(.semibold).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
                                Text(s.exerciseMinutes != nil ? "分钟" : "负荷").font(.caption).foregroundStyle(LunaColors.secondaryText)
                            }
                            Chart {
                                RuleMark(y: .value("基线", 0.55))
                                    .lineStyle(StrokeStyle(lineWidth: 0.75, dash: [3, 3]))
                                    .foregroundStyle(LunaColors.tertiaryText.opacity(0.45))
                                ForEach(0..<7, id: \.self) { i in
                                    BarMark(
                                        x: .value("星期", dayLabels[i]),
                                        y: .value("负荷", max(0.18, bars[i]))
                                    )
                                    .foregroundStyle(i == 6 ? LunaColors.accent : LunaColors.surfaceElevated)
                                    .cornerRadius(3)
                                }
                            }
                            .chartYScale(domain: 0...1.05)
                            .chartYAxis(.hidden)
                            .chartXAxis {
                                AxisMarks(values: .automatic) { val in
                                    AxisValueLabel {
                                        if let label = val.as(String.self) {
                                            Text(label)
                                                .font(.system(.caption2, design: .monospaced).weight(label == dayLabels.last ? .semibold : .regular))
                                                .foregroundStyle(label == dayLabels.last ? LunaColors.accent : LunaColors.tertiaryText)
                                        }
                                    }
                                }
                            }
                            .frame(height: 66)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                }

                Rectangle().fill(LunaColors.separator).frame(height: 0.5)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(period).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                            .padding(.horizontal, 8).padding(.vertical, 2.5).background(LunaColors.accentSoft, in: Capsule())
                        Spacer(minLength: 4)
                        Text(PersonalAssistantRefreshTimeFormatter.label(for: s.healthRefreshedAt)).font(.system(.caption, design: .monospaced)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    }
                    Text((ai?.headline.isEmpty == false ? ai?.headline : nil) ?? (!health.isAvailable && !s.hasAnyHealthData ? "等待来自你的 iPhone 的健康数据" : s.overallSummary)).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
                    let baseSuffix = s.baseline?.hasAnyBaseline == true ? " · 含 \(s.baseline?.windowDays ?? 21) 天基线" : ""
                    let sourceNote: String = {
                        if !health.isAvailable {
                            let src = health.syncedFromDeviceLabel ?? s.syncedSourceDeviceName ?? "你的 iPhone"
                            if let syncAt = health.lastCrossDeviceSyncAt ?? s.healthRefreshedAt {
                                return "来自\(src) · \(PersonalAssistantRefreshTimeFormatter.label(for: syncAt))同步"
                            }
                            return "来自\(src)"
                        }
                        return "来源：\(s.dataSourceNote)"
                    }()
                    let metaText = ai.map { "助理模型（\($0.modelUsed)）· \(PersonalAssistantRefreshTimeFormatter.label(for: $0.updatedAt)) · 融合 \($0.analyzedMetrics.count) 项指标" }
                        ?? tiersStore.resolvedAssistantModelOption.map { "助理模型（\($0.compactTitle)）· \(sourceNote)\(baseSuffix)" }
                        ?? "\(sourceNote)\(baseSuffix)"
                    Text(metaText).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                }

                if let deltas = s.baselineDeltas, !deltas.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(deltas) { item in
                                Text(item.deltaText).font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(item.isNightCoreDeviation ? LunaColors.warning.opacity(0.14) : LunaColors.surfaceElevated, in: Capsule())
                                    .foregroundStyle(item.isNightCoreDeviation ? LunaColors.warning : LunaColors.primaryText)
                            }
                        }
                    }
                }

                if !s.hasAnyHealthData {
                    if health.isAvailable {
                        HStack(spacing: 8) {
                            Button { Task { await health.requestAuthorizationAndRefresh() } } label: {
                                Label("授权并读取健康数据", systemImage: "heart.circle.fill").font(.caption.weight(.semibold)).frame(maxWidth: .infinity)
                            }.buttonStyle(.borderedProminent).controlSize(.small)
                            Button { assistant.openSystemSettings() } label: { Label("系统设置", systemImage: "gearshape").font(.caption.weight(.semibold)) }.buttonStyle(.bordered).controlSize(.small)
                        }
                    } else {
                        HStack(spacing: 10) {
                            Image(systemName: "iphone.and.arrow.forward").font(.subheadline).foregroundStyle(LunaColors.accent)
                            Text("在你的 iPhone 上打开一次 Luna Agent，今日健康打分与 7 天趋势就会自动同步到这里。")
                                .font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button("立即检查") {
                                Task { await health.syncRemoteHealthForCompanionDevice(force: true) }
                            }
                            .buttonStyle(.borderedProminent).controlSize(.small)
                        }
                        .padding(10)
                        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                if let err = health.lastError, !err.isEmpty { Text(err).font(.caption).foregroundStyle(LunaColors.danger).fixedSize(horizontal: false, vertical: true) }
                if let note = health.aiAnalysisNotice, !note.isEmpty { Text(note).font(.caption).foregroundStyle(LunaColors.warning).fixedSize(horizontal: false, vertical: true) }

                HStack(spacing: 10) {
                    Button {
                        Task {
                            await health.refreshWithAuthorizationEnsure()
                            if context.hasAnyAuthorizedSource || context.usesPhoneAsSingleSource { await context.refreshAll() }
                        }
                    } label: {
                        let btnTitle = health.isAvailable ? (health.hasRequestedAuthorization ? "刷新状态" : "授权健康") : "立即检查同步"
                        let btnIcon = health.isAvailable ? (health.hasRequestedAuthorization ? "arrow.clockwise" : "heart.text.square") : "arrow.triangle.2.circlepath"
                        HStack(spacing: 5) {
                            if health.isRefreshing { ProgressView().controlSize(.mini).tint(.white) }
                            else { Image(systemName: btnIcon).font(.caption.weight(.semibold)) }
                            Text(btnTitle).font(.caption.weight(.semibold))
                        }.frame(maxWidth: .infinity).padding(.vertical, 9).background(LunaColors.accent, in: Capsule()).foregroundStyle(.white)
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.97)).disabled(health.isRefreshing)

                    Button { Task { await assistant.triggerHealthReevaluation() } } label: {
                        let busy = health.isAnalyzingWithAI || assistant.isSendingUnifiedBrief
                        HStack(spacing: 5) {
                            if busy { ProgressView().controlSize(.mini) } else { Image(systemName: "sparkles").font(.caption.weight(.semibold)) }
                            Text(busy ? "重评中…" : "一键重评").font(.caption.weight(.semibold))
                        }.frame(maxWidth: .infinity).padding(.vertical, 9).background(LunaColors.surfaceElevated, in: Capsule())
                        .foregroundStyle(LunaColors.primaryText).overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.97)).disabled(health.isAnalyzingWithAI || health.isRefreshing || assistant.isSendingUnifiedBrief)
                }
            }.padding(18).lunaCardSurface(cornerRadius: 22)

            NavigationLink { LunaLocationTrackDetailView() } label: {
                HStack(spacing: 10) {
                    Image(systemName: context.isLocationDenied ? "location.slash.fill" : (context.snapshot.isAwayFromHome ? "airplane" : "map.fill"))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(context.isLocationDenied || context.snapshot.isAwayFromHome ? LunaColors.warning : LunaColors.accent)
                    Text(context.locationHighlightCapsuleText()).font(.footnote.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                    Spacer(minLength: 6)
                    if context.isLocationRequesting { ProgressView().controlSize(.mini) } else {
                        HStack(spacing: 3) {
                            Text(context.isLocationDenied ? "去开启" : "轨迹地图").font(.caption.weight(.semibold))
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                        }.foregroundStyle(context.isLocationDenied ? LunaColors.warning : LunaColors.accent)
                    }
                }.padding(.horizontal, 16).padding(.vertical, 12).background(LunaColors.surfaceSecondary, in: Capsule())
                .overlay(Capsule().strokeBorder(LunaColors.rimTop, lineWidth: 0.5))
            }.buttonStyle(LunaTactileButtonStyle(scale: 0.98))

            if !actions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("\(period)重点 3 件事").font(.body.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        Spacer()
                        Text("\(completedFocusIndices.intersection(Set(0..<actions.count)).count) / \(actions.count)")
                            .font(.system(.caption, design: .monospaced).weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                    }.padding(.bottom, 10)
                    Rectangle().fill(LunaColors.separator).frame(height: 0.5)
                    ForEach(Array(actions.enumerated()), id: \.offset) { idx, act in
                        let done = completedFocusIndices.contains(idx)
                        Button {
                            LunaHaptics.selection()
                            withAnimation(LunaMotion.snappy) { if done { completedFocusIndices.remove(idx) } else { completedFocusIndices.insert(idx) } }
                        } label: {
                            HStack(spacing: 14) {
                                Text(String(format: "%02d", idx + 1)).font(.system(.body, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(done ? LunaColors.tertiaryText : LunaColors.accent).frame(width: 24, alignment: .leading)
                                Text(act).font(.subheadline).strikethrough(done, color: LunaColors.secondaryText)
                                    .foregroundStyle(done ? LunaColors.secondaryText : LunaColors.primaryText).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title3.weight(.light)).foregroundStyle(done ? LunaColors.success : LunaColors.tertiaryText)
                            }.padding(.vertical, 14).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Rectangle().fill(LunaColors.separator).frame(height: 0.5)
                    }
                }.padding(.top, 4)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("一键带今日数据问「\(assistant.resolvedHealthBotName)」").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    Spacer()
                    if assistant.isSendingUnifiedBrief { ProgressView().controlSize(.mini) }
                    else if !LunaMausBotStore.shared.bots.isEmpty { PABotSwitchMenu(autoMatchLabel: "自动匹配（优先健康类）", overrideId: $assistant.healthBotIdOverride) }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(presetQuestions, id: \.self) { q in
                            Button { Task { await assistant.sendUnifiedBriefToPrimaryBot(customQuestion: q) } } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                                    Text(q).font(.footnote.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                                }.padding(.horizontal, 14).padding(.vertical, 9).background(LunaColors.surfaceSecondary, in: Capsule())
                                .overlay(Capsule().strokeBorder(LunaColors.rimTop, lineWidth: 0.5))
                            }.buttonStyle(LunaTactileButtonStyle(scale: 0.96)).disabled(assistant.isSendingUnifiedBrief)
                        }
                    }
                }
            }.padding(.top, 2)
        }
    }

    private var healthMetricsGridSection: some View {
        let s = health.snapshot
        let available = LunaHealthMetricKind.allCases.filter { $0.currentDisplayValue(from: s) != nil }
        let kinds = available.isEmpty ? [LunaHealthMetricKind.heartRate, .sleep, .steps, .hrv] : available
        let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: layoutClass.isRegular ? 4 : 2)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("健康数据明细", systemImage: "heart.text.square.fill").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                Spacer()
                Text("点卡片看历史趋势").font(.caption2).foregroundStyle(LunaColors.secondaryText)
            }
            LazyVGrid(columns: cols, spacing: 10) {
                ForEach(kinds) { kind in
                    NavigationLink { LunaHealthMetricDetailView(kind: kind) } label: {
                        PAStatTile(icon: kind.icon, tint: kind.tint, title: kind.shortTitle, value: kind.currentDisplayValue(from: s) ?? "暂无记录", showChevron: true, background: LunaColors.background)
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.98))
                }
            }
            let envPills: [(String, String, Color)] = [
                s.timeInDaylightMinutes.flatMap { $0 > 0 ? ("sun.max.fill", "日照 \(Int($0.rounded()))分", .orange) : nil },
                s.environmentalAudioDb.flatMap { $0 > 10 ? ("ear.and.waveform", "环境 \(Int($0.rounded()))dB", $0 >= 75 ? .red : .teal) : nil },
                s.flightsClimbed.flatMap { $0 > 0 ? ("figure.stairs", "爬楼 \($0)层", .green) : nil },
                (s.todayWorkouts ?? []).first.map { ("figure.run", $0.shortDisplay, LunaColors.accent) }
            ].compactMap { $0 }
            if !envPills.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(Array(envPills.enumerated()), id: \.offset) { _, pill in
                            HStack(spacing: 4) {
                                Image(systemName: pill.0).font(.caption2).foregroundStyle(pill.2)
                                Text(pill.1).font(.caption2.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                            }
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(LunaColors.background, in: Capsule())
                        }
                    }
                }
            }
        }.paSectionCard()
    }

    private var travelHighlightCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PACardHeader(title: "近期航班与出行", icon: "airplane.departure", updatedAt: context.snapshot.calendarUpdatedAt)
                LunaStatusBadge(text: "识别 \(context.snapshot.travelItems.count) 项", tone: .accent)
            }
            ForEach(context.snapshot.travelItems.prefix(LunaUIConfigStore.shared.current.assistant.travelLimit)) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.kind.icon).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 30, height: 30).background(item.kind == .flight ? Color.blue : Color.teal, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.code).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
                            Text(item.countdownText).font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2).background(LunaColors.accent.opacity(0.14), in: Capsule()).foregroundStyle(LunaColors.accent)
                        }
                        Text(item.routeHint).font(.caption).foregroundStyle(LunaColors.primaryText).lineLimit(2)
                        Text(LunaContextManager.shortDateTime(item.startDate) + (item.terminalOrStation.isEmpty ? "" : " · \(item.terminalOrStation)")).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.paInnerBox(padding: 10, radius: 11)
            }
        }.paSectionCard()
    }

    private var moodAndBehaviorTagsCard: some View {
        let activeTags = Set(health.snapshot.behaviorTags ?? [])
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("今日情绪与 1 秒行为标签").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                Spacer()
                Text(health.snapshot.moodLabel.map { "心情：\($0)" } ?? "未打卡").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
            }
            HStack(spacing: 7) {
                ForEach(LunaManualMoodOption.allCases) { opt in
                    let sel = health.snapshot.moodLabel == opt.rawValue
                    Button { health.recordManualMood(opt) } label: {
                        HStack(spacing: 4) { Image(systemName: opt.icon).font(.caption2); Text(opt.rawValue).font(.caption2.weight(.semibold)) }
                            .frame(maxWidth: .infinity).padding(.vertical, 7)
                            .background(sel ? LunaColors.accent.opacity(0.18) : LunaColors.background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .foregroundStyle(sel ? LunaColors.accent : LunaColors.primaryText)
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(sel ? LunaColors.accent : .clear, lineWidth: 1))
                    }.buttonStyle(.plain)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                ForEach(PersonalAssistantBehaviorTag.allCases) { tag in
                    let sel = activeTags.contains(tag.rawValue)
                    Button { health.toggleBehaviorTag(tag) } label: {
                        HStack(spacing: 4) { Image(systemName: tag.icon).font(.caption2); Text(tag.rawValue).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8) }
                            .frame(maxWidth: .infinity).padding(.vertical, 7).padding(.horizontal, 6)
                            .background(sel ? Color.orange.opacity(0.16) : LunaColors.background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .foregroundStyle(sel ? Color.orange : LunaColors.primaryText)
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(sel ? Color.orange.opacity(0.7) : .clear, lineWidth: 1))
                    }.buttonStyle(.plain)
                }
            }
            Text("点一下即记录；手表语音刚转写完或生成总结时，也会自动识别关键词并打上对应标签。").font(.caption2).foregroundStyle(LunaColors.secondaryText)
        }.paSectionCard()
    }

    private var causalLedgerCard: some View {
        let ledger = health.causalLedgerSummary()
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("身体因果小账单", systemImage: "chart.bar.doc.horizontal").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                Spacer()
                Text("\(ledger.loggedDaysCount)/\(ledger.targetDays) 天").font(.caption2.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(ledger.isReady ? LunaColors.success.opacity(0.14) : LunaColors.accent.opacity(0.12), in: Capsule())
                    .foregroundStyle(ledger.isReady ? LunaColors.success : LunaColors.accent)
            }
            if !ledger.isReady {
                ProgressView(value: Double(min(ledger.loggedDaysCount, ledger.targetDays)), total: Double(ledger.targetDays)).tint(LunaColors.accent)
                Text(ledger.statusHint).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
            } else if ledger.items.isEmpty {
                Text(ledger.statusHint).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(ledger.items) { item in
                    HStack(spacing: 8) {
                        Image(systemName: item.tag.icon).font(.caption).foregroundStyle(.orange).frame(width: 22, height: 22).background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.tag.rawValue).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            Text(item.summaryText).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }.paInnerBox(padding: 8, radius: 9)
                }
                Text(ledger.statusHint).font(.caption2).foregroundStyle(LunaColors.secondaryText)
            }
            Divider().opacity(0.45).padding(.vertical, 2)
            weeklyCausalReportSection
        }.paSectionCard()
    }

    private var weeklyCausalReportSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("每周精力与压力因果周报", systemImage: "sparkles.rectangle.stack").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                Spacer()
                Button {
                    Task { await health.generateWeeklyCausalReport(force: true) }
                } label: {
                    HStack(spacing: 4) {
                        if health.isGeneratingWeeklyReport { ProgressView().controlSize(.mini) }
                        else { Image(systemName: "sparkles").font(.caption2) }
                        Text(health.weeklyCausalReport == nil ? "生成周报" : "刷新周报").font(.caption2.weight(.semibold))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(LunaColors.accent.opacity(0.14), in: Capsule())
                    .foregroundStyle(LunaColors.accent)
                }.buttonStyle(.plain).disabled(health.isGeneratingWeeklyReport)
            }
            if let notice = health.weeklyReportNotice, !notice.isEmpty {
                Text(notice).font(.caption2).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            if let report = health.weeklyCausalReport {
                VStack(alignment: .leading, spacing: 7) {
                    Text(report.headline).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
                    if !report.energyDrains.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("最耗电规律").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                            ForEach(report.energyDrains, id: \.self) { line in
                                Text("• \(line)").font(.caption2).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if !report.energyBoosters.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("最回血规律").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.success)
                            ForEach(report.energyBoosters, id: \.self) { line in
                                Text("• \(line)").font(.caption2).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if !report.voiceAndMoodPattern.isEmpty {
                        Text("语音与情绪观察：\(report.voiceAndMoodPattern)").font(.caption2).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                    }
                    if !report.nextWeekActions.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("下周微调建议").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent)
                            ForEach(report.nextWeekActions, id: \.self) { line in
                                Text("• \(line)").font(.caption2).foregroundStyle(LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    Text("基于最近 \(report.sampleDaysCount) 天真实记录 · 更新于 \(PersonalAssistantRefreshTimeFormatter.label(for: report.updatedAt, prefix: ""))")
                        .font(.caption2).foregroundStyle(LunaColors.tertiaryText)
                }.paInnerBox(padding: 9, radius: 10)
            } else {
                Text("综合近 7–14 天 HRV、睡眠、日照、噪音、行为标签与语音日记，找出最耗电与最回血的个人规律。").font(.caption2).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var contextSummaryCard: some View {
        let ctx = context.snapshot
        let phoneSource = context.usesPhoneAsSingleSource
        let needsAuth = !phoneSource && (!context.hasAnyAuthorizedSource || context.locationAuthStatus == .notDetermined)
        let locVal = (ctx.currentLocation?.shortDisplay).flatMap { $0.isEmpty ? nil : $0 }
            ?? (phoneSource
                ? (context.isCrossDeviceSyncing ? "正在同步手机位置…" : "等待手机同步")
                : (context.isLocationDenied ? "已关闭 · 点此开启" : (context.locationAuthStatus == .notDetermined ? "未授权 · 点此开启" : (context.isLocationRequesting ? "正在定位…" : "查看行动轨迹"))))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                PACardHeader(title: phoneSource ? "位置、足迹与日程（来自 iPhone）" : "位置、足迹与日程情境", icon: "location.viewfinder", updatedAt: ctx.contextUpdatedAt)
                Button {
                    Task {
                        if phoneSource { await context.syncRemoteContextForCompanionDevice(force: true) }
                        else if needsAuth { await context.requestAllPermissionsAndRefresh() }
                        else { await context.refreshAll() }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if context.isRefreshing || context.isLocationRequesting || context.isCrossDeviceSyncing { ProgressView().controlSize(.mini) }
                        else { Image(systemName: phoneSource ? "arrow.triangle.2.circlepath" : (needsAuth ? "checkmark.shield" : "arrow.clockwise")).font(.caption2) }
                        Text(phoneSource ? "同步手机情境" : (needsAuth ? "授权位置与日历" : "刷新情境")).font(.caption2.weight(.semibold))
                    }.padding(.horizontal, 9).padding(.vertical, 5).background(LunaColors.accent.opacity(0.14), in: Capsule()).foregroundStyle(LunaColors.accent)
                }.buttonStyle(.plain).disabled(context.isRefreshing || context.isCrossDeviceSyncing)
            }
            HStack(spacing: 8) {
                NavigationLink { LunaLocationTrackDetailView() } label: {
                    PAStatTile(icon: context.isLocationDenied ? "location.slash.fill" : "mappin.and.ellipse", tint: context.isLocationDenied ? LunaColors.warning : .blue,
                               title: ctx.isAwayFromHome ? "当前位置 · 出差" : "当前位置 · 常驻", value: locVal, updatedAt: ctx.locationUpdatedAt, showChevron: true, background: LunaColors.background)
                }.buttonStyle(.plain)
                PAStatTile(icon: "figure.walk", tint: .green, title: "当前运动状态", value: ctx.motionActivityLabel, updatedAt: ctx.motionUpdatedAt, background: LunaColors.background)
            }
            HStack(spacing: 8) {
                PAStatTile(icon: "calendar", tint: .orange, title: "今日 / 未来日程", value: "\(ctx.todayEvents.count) 项今日 · \(ctx.upcomingEvents.count) 项未来", updatedAt: ctx.calendarUpdatedAt, background: LunaColors.background)
                NavigationLink { LunaLocationTrackDetailView() } label: {
                    let pts = max(LunaLocationTrackStore.shared.todayPointCount, ctx.todayFootprints.count)
                    PAStatTile(icon: "point.topleft.down.curvedto.point.bottomright.up", tint: .purple, title: "行动轨迹 / 提醒",
                               value: "\(pts) 个轨迹点 · \(ctx.pendingReminders.count) 项提醒", updatedAt: [ctx.locationUpdatedAt, ctx.remindersUpdatedAt].compactMap { $0 }.max(), showChevron: true, background: LunaColors.background)
                }.buttonStyle(.plain)
            }
            if let w = ctx.localWeather {
                HStack(spacing: 6) {
                    Image(systemName: "cloud.sun.fill").font(.caption).foregroundStyle(.cyan)
                    Text("\(w.city.isEmpty ? "当地天气" : w.city)：\(w.shortDisplay)\(w.pressureHint.map { " · \($0)" } ?? "")")
                        .font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    Spacer(minLength: 0)
                }.paInnerBox(padding: 8, radius: 9)
            }
            if let note = context.lastStatusNote, !note.isEmpty { Text(note).font(.caption2).foregroundStyle(LunaColors.warning) }
        }.paSectionCard()
    }

    private var rawMetricsExpandableSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { showAllRawMetrics.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet.rectangle.portrait").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(showAllRawMetrics ? "收起全部原始指标" : "查看全部原始指标与明细").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        Text("包含 Apple Health 指标与个人基线、采样时间轴、足迹、日历航班与病历归档").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer()
                    Image(systemName: showAllRawMetrics ? "chevron.up" : "chevron.down").font(.caption.weight(.bold)).foregroundStyle(LunaColors.secondaryText)
                }.paSectionCard()
            }.buttonStyle(.plain)

            if showAllRawMetrics {
                rawHealthMetricsCard
                rawHealthSamplesTimelineCard
                rawLocationFootprintsCard
                rawCalendarAndTravelCard
                rawMedicalUploadsCard
            }
        }
    }

    private var rawHealthMetricsCard: some View {
        let s = health.snapshot, b = s.baseline
        let rows: [(String, String?, LunaHealthMetricKind)] = [
            ("最新心率", s.latestHeartRateBpm.map { "\(Int($0.rounded())) 次/分" }, .heartRate),
            ("静息心率", s.restingHeartRateBpm.map { "\(Int($0.rounded())) 次/分\(b?.restingHeartRateAvg.map { "（基线 \(Int($0.rounded()))）" } ?? "")" }, .restingHeartRate),
            ("手表 HRV", s.latestHRVMs.map { "\(Int($0.rounded())) ms\((b?.hrvAvg ?? s.avg7dHRVMs).map { "（基线 \(Int($0.rounded()))ms）" } ?? "")" }, .hrv),
            ("步行平均心率", s.walkingHeartRateBpm.map { "\(Int($0.rounded())) 次/分" }, .walkingHeartRate),
            ("总睡眠时长", s.sleepTotalMinutes.map { "\(Int($0)/60)小时\(Int($0)%60)分\(b?.sleepTotalMinutesAvg.map { "（日均 \(Int($0)/60)h\(Int($0)%60)m）" } ?? "")" }, .sleep),
            ("深度睡眠", s.sleepDeepMinutes.map { "\(Int($0.rounded())) 分钟" }, .sleep),
            ("快速眼动（REM）", s.sleepRemMinutes.map { "\(Int($0.rounded())) 分钟" }, .sleep),
            ("核心睡眠", s.sleepCoreMinutes.map { "\(Int($0.rounded())) 分钟" }, .sleep),
            ("血氧饱和度（SpO₂）", s.bloodOxygenPct.map { "\(Int($0.rounded()))%" }, .bloodOxygen),
            ("呼吸频率", s.respiratoryRate.map { String(format: "%.1f 次/分", $0) }, .respiratoryRate),
            ("夜间手腕温度", s.wristTempDeltaC.map { String(format: "%.2f ℃", $0) }, .wristTemperature),
            ("今日步数", s.steps.map { "\($0) 步\(b?.dailyStepsAvg.map { "（日均 \(Int($0.rounded()))）" } ?? "")" }, .steps),
            ("步行与跑步距离", s.walkingRunningDistanceKm.map { String(format: "%.2f 公里", $0) }, .walkingRunningDistance),
            ("活动能量", s.activeEnergyKcal.map { "\(Int($0.rounded())) 千卡\(b?.dailyActiveEnergyAvg.map { "（日均 \(Int($0.rounded()))）" } ?? "")" }, .activeEnergy),
            ("锻炼时长", s.exerciseMinutes.map { "\(Int($0.rounded())) 分钟\(b?.dailyExerciseMinutesAvg.map { "（日均 \(Int($0.rounded()))分）" } ?? "")" }, .exerciseMinutes),
            ("站立时长", s.standMinutes.map { "\(Int($0.rounded())) 分钟" }, .standMinutes),
            ("最大摄氧量（VO₂Max）", s.vo2Max.map { String(format: "%.1f", $0) }, .vo2Max),
            ("正念时长", s.mindfulMinutes.map { "\(Int($0.rounded())) 分钟" }, .mindfulMinutes)
        ]
        return VStack(alignment: .leading, spacing: 6) {
            PACardHeader(title: "Apple Health 原始指标与个人基线", icon: "heart.text.square", updatedAt: s.healthRefreshedAt).padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                NavigationLink { LunaHealthMetricDetailView(kind: row.2) } label: {
                    HStack(spacing: 6) {
                        Text(row.0).font(.caption).foregroundStyle(LunaColors.secondaryText)
                        Spacer(minLength: 8)
                        Text(row.1 ?? "暂无").font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(row.1 != nil ? LunaColors.primaryText : LunaColors.secondaryText).multilineTextAlignment(.trailing)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText)
                    }.padding(.vertical, 3).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            metricRow("情绪状态", s.moodLabel)
        }.paSectionCard()
    }

    private var rawHealthSamplesTimelineCard: some View {
        let samples = health.snapshot.rawSamples ?? []
        return VStack(alignment: .leading, spacing: 8) {
            PACardHeader(title: "最近真实采样时间轴", icon: "waveform.path.ecg", updatedAt: health.snapshot.healthRefreshedAt, countPrefix: "\(samples.count) 条")
            if samples.isEmpty {
                Text("暂无采样明细，请先在上方点击刷新健康状态。").font(.caption).foregroundStyle(LunaColors.secondaryText)
            } else {
                ForEach(samples.prefix(LunaUIConfigStore.shared.current.assistant.healthSamplesLimit)) { s in
                    HStack(alignment: .top, spacing: 8) {
                        Text(s.category).font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(LunaColors.accent.opacity(0.14), in: Capsule()).foregroundStyle(LunaColors.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.valueText).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            Text("\(LunaContextManager.shortDateTime(s.startDate)) · \(s.sourceName)").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }.padding(.vertical, 3)
                }
            }
        }.paSectionCard()
    }

    private var rawLocationFootprintsCard: some View {
        let ctx = context.snapshot
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                PACardHeader(title: "位置与今日足迹原始记录", icon: "map", updatedAt: ctx.locationOrMotionUpdatedAt)
                NavigationLink { LunaLocationTrackDetailView() } label: { Text("轨迹地图").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent) }.buttonStyle(.plain)
                Button(context.usesPhoneAsSingleSource ? "同步手机" : (context.isLocationDenied ? "去设置" : "刷新")) {
                    if context.usesPhoneAsSingleSource { Task { await context.syncRemoteContextForCompanionDevice(force: true) } }
                    else if context.isLocationDenied { assistant.openSystemSettings() }
                    else if context.locationAuthStatus == .notDetermined { context.requestLocationOnly() }
                    else { Task { await context.refreshAll() } }
                }.font(.caption2.weight(.semibold))
            }
            if let cur = ctx.currentLocation {
                metricRow("当前城市", cur.city.isEmpty ? "暂无" : cur.city)
                metricRow("详细地址", cur.formattedAddress)
                metricRow("原始坐标", String(format: "%.5f, %.5f", cur.latitude, cur.longitude))
                metricRow("时区", cur.timeZoneId)
                metricRow("出差/异地判定", ctx.isAwayFromHome ? "异地（常驻：\(ctx.homeCity)）" : "常驻地（\(ctx.homeCity)）")
                metricRow("运动状态", ctx.motionActivityLabel)
            } else { Text(context.usesPhoneAsSingleSource ? "暂无手机同步位置，在你的 iPhone 上打开一次 Luna Agent 后会自动同步。" : "暂无位置记录，点击上方位置栏或「刷新」即可授权或重新定位。").font(.caption).foregroundStyle(LunaColors.secondaryText) }
            if !ctx.todayFootprints.isEmpty {
                Divider()
                Text("今日足迹时间点（共 \(ctx.todayFootprints.count) 个）").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                ForEach(ctx.todayFootprints.reversed()) { fp in
                    HStack(alignment: .top, spacing: 8) {
                        Text(LunaContextManager.timeOnly(fp.timestamp)).font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(LunaColors.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(fp.shortDisplay).font(.caption).foregroundStyle(LunaColors.primaryText)
                            Text(String(format: "%.4f, %.4f", fp.latitude, fp.longitude)).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }.paSectionCard()
    }

    private var rawCalendarAndTravelCard: some View {
        let ctx = context.snapshot, allEvents = ctx.todayEvents + ctx.upcomingEvents
        return VStack(alignment: .leading, spacing: 8) {
            PACardHeader(title: "日历、航班与提醒原始记录", icon: "calendar.badge.clock", updatedAt: ctx.calendarOrRemindersUpdatedAt, countPrefix: "\(allEvents.count) 条")
            if !ctx.travelItems.isEmpty {
                Text("识别出的航班/高铁字段").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                ForEach(ctx.travelItems) { t in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("[\(t.kind.rawValue)] \(t.code) · \(t.title)").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        Text("时间：\(LunaContextManager.fullDateTime(t.startDate)) → \(LunaContextManager.timeOnly(t.endDate))").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                        if !t.terminalOrStation.isEmpty { Text("地点/航站楼：\(t.terminalOrStation)").font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                    }.paInnerBox(padding: 8, radius: 9)
                }
            }
            if allEvents.isEmpty {
                Text(context.usesPhoneAsSingleSource ? "暂无同步到的手机日历日程，在你的 iPhone 上打开一次 Luna Agent 后会自动同步。" : "暂无日历日程记录（如未授权，请点击上方「授权位置与日历」）。").font(.caption).foregroundStyle(LunaColors.secondaryText)
            } else {
                ForEach(allEvents.prefix(LunaUIConfigStore.shared.current.assistant.eventsLimit)) { ev in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(ev.title.isEmpty ? "（无标题日程）" : ev.title).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            Spacer()
                            Text(ev.calendarName).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                        }
                        Text("\(LunaContextManager.shortDateTime(ev.startDate)) - \(LunaContextManager.timeOnly(ev.endDate))\(ev.location.isEmpty ? "" : " · \(ev.location)")").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                        if !ev.notes.isEmpty { Text(ev.notes).font(.caption2).foregroundStyle(LunaColors.secondaryText.opacity(0.9)).lineLimit(2) }
                    }.padding(.vertical, 3)
                }
            }
            if !ctx.pendingReminders.isEmpty {
                Divider()
                Text("未完成提醒事项（\(ctx.pendingReminders.count) 项）").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                ForEach(ctx.pendingReminders.prefix(LunaUIConfigStore.shared.current.assistant.remindersLimit)) { r in
                    HStack {
                        Text("• \(r.title)").font(.caption).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                        Spacer()
                        if let due = r.dueDate { Text(LunaContextManager.shortDateTime(due)).font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                    }
                }
            }
        }.paSectionCard()
    }

    private var rawMedicalUploadsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PACardHeader(title: "已上传病历/体检归档记录", icon: "externaldrive.fill.badge.checkmark", updatedAt: medicalUploads.lastUpdatedAt)
                Button("去上传") { showMedicalUploadSheet = true }.font(.caption2.weight(.semibold))
            }
            if medicalUploads.records.isEmpty {
                Text("暂无上传记录，切换到「病历记忆」即可编辑健康要点或一键上传病历。").font(.caption).foregroundStyle(LunaColors.secondaryText)
            } else {
                ForEach(medicalUploads.records.prefix(LunaUIConfigStore.shared.current.assistant.medicalRecordsLimit)) { rec in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            LunaStatusBadge(text: rec.category, tone: .accent)
                            Text(rec.recordDate).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                            Spacer()
                            if let id = rec.issueIdentifier { Text(id).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText) }
                        }
                        Text(rec.filenames.joined(separator: "、")).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                        if !rec.note.isEmpty { Text("备注：\(rec.note)").font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                        Text(rec.statusText).font(.caption2).foregroundStyle(LunaColors.success)
                    }.paInnerBox()
                }
            }
        }.paSectionCard()
    }

    private func metricRow(_ label: String, _ value: String?) -> some View {
        HStack(alignment: .top) {
            Text(label).font(.caption).foregroundStyle(LunaColors.secondaryText)
            Spacer(minLength: 8)
            Text(value ?? "暂无").font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(value != nil ? LunaColors.primaryText : LunaColors.secondaryText).multilineTextAlignment(.trailing)
        }.padding(.vertical, 2)
    }
}
