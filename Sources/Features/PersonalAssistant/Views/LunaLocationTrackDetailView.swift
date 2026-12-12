import CoreLocation
import MapKit
import SwiftUI

// MARK: - 地理位置高频行动轨迹地图详情页（MapKit Polyline + 停留点 + 日期切换 + iPad 左右分栏）

struct LunaLocationTrackDetailView: View {
    private var context = LunaContextManager.shared
    private var trackStore = LunaLocationTrackStore.shared
    @Environment(\.lunaLayoutClass) private var layoutClass
    private var assistant = PersonalAssistantStore.shared

    @State private var selectedDate: Date = Calendar.current.startOfDay(for: Date())
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var selectedStayId: String? = nil
    @State private var showAllPointsList = false
    @State private var showDatePickerSheet = false

    private var selectedDayKey: String { LunaContextManager.dayKey(for: selectedDate) }
    private var isToday: Bool { Calendar.current.isDateInToday(selectedDate) }
    private var dailyTrack: LunaDailyLocationTrack { trackStore.effectiveTrack(for: selectedDayKey, fallbackFootprints: isToday ? context.snapshot.todayFootprints : []) }
    private var stayPoints: [LunaTrackStayPoint] { dailyTrack.computeStayPoints() }
    private var coordinates: [CLLocationCoordinate2D] { dailyTrack.points.map(\.coordinate) }
    private var displayCoordinates: [CLLocationCoordinate2D] { LunaCoordinateTransform.mapDisplayCoordinates(coordinates) }
    private func mapCoordinate(_ raw: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        LunaCoordinateTransform.wgs84ToGcj02IfMainlandChina(raw)
    }
    private var selectedStay: LunaTrackStayPoint? { selectedStayId.flatMap { id in stayPoints.first { $0.id == id } } }
    private static let dateTitleFmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "M月d日 EEEE"; return f }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                dateSwitcherBar
                if layoutClass.isRegular {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 14) { mapCard; statsGrid }.frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 14) {
                            trackingStatusCard; stayPointsSection
                            if !dailyTrack.points.isEmpty { rawTrackPointsSection }
                        }.frame(width: 360)
                    }
                } else {
                    mapCard; statsGrid; trackingStatusCard; stayPointsSection
                    if !dailyTrack.points.isEmpty { rawTrackPointsSection }
                }
            }.lunaReadableWidth(1160).padding(16)
        }
        .background(LunaColors.background).navigationTitle("行动轨迹").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    LunaHaptics.selection()
                    if context.usesPhoneAsSingleSource {
                        Task {
                            await context.syncRemoteContextForCompanionDevice(force: true)
                            await trackStore.loadRemoteTrackIfNeeded(for: selectedDayKey, force: true)
                            fitCameraToTrack(animated: true)
                        }
                    } else {
                        context.requestLocationOnly()
                        fitCameraToTrack(animated: true)
                    }
                } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel(context.usesPhoneAsSingleSource ? "同步手机最新轨迹" : "刷新当前位置")
            }
        }
        .onAppear {
            trackStore.reloadAvailableDays()
            if context.usesPhoneAsSingleSource {
                Task {
                    await trackStore.loadRemoteTrackIfNeeded(for: selectedDayKey, force: isToday)
                    fitCameraToTrack(animated: false)
                }
            } else {
                if context.isLocationAuthorized { context.syncContinuousTrackingState() }
                fitCameraToTrack(animated: false)
            }
        }
        .onChange(of: selectedDayKey) { _, newKey in
            selectedStayId = nil; fitCameraToTrack(animated: true)
            if (context.usesPhoneAsSingleSource || !isToday) && trackStore.track(for: newKey).points.isEmpty {
                Task { await trackStore.loadRemoteTrackIfNeeded(for: newKey, force: context.usesPhoneAsSingleSource && isToday); fitCameraToTrack(animated: true) }
            }
        }
        .onChange(of: trackStore.todayPointCount) { _, _ in if isToday && selectedStayId == nil { fitCameraToTrack(animated: true) } }
        .sheet(isPresented: $showDatePickerSheet) {
            PADatePickerSheet(title: "选择日期", pickerLabel: "选择查看日期", hintText: "超过 60 天的历史日期将自动从已连接的服务端拉取展示。", selection: $selectedDate, isPresented: $showDatePickerSheet)
        }
    }

    private var dateSwitcherBar: some View {
        HStack(spacing: 10) {
            Button { LunaHaptics.selection(); shiftDay(by: -1) } label: {
                Image(systemName: "chevron.left").font(.subheadline.weight(.semibold)).frame(width: 34, height: 34).background(LunaColors.secondaryBackground, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("前一天")
            Spacer()
            Button { LunaHaptics.selection(); showDatePickerSheet = true } label: {
                VStack(spacing: 2) {
                    HStack(spacing: 4) {
                        Text(Calendar.current.isDateInToday(selectedDate) ? "今天" : (Calendar.current.isDateInYesterday(selectedDate) ? "昨天" : Self.dateTitleFmt.string(from: selectedDate)))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        Image(systemName: "calendar").font(.caption2).foregroundStyle(LunaColors.accent)
                    }
                    if trackStore.isLoadingRemoteDay && dailyTrack.points.isEmpty {
                        HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("正在从服务端拉取历史轨迹…").font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                    } else if dailyTrack.points.isEmpty {
                        Text("当天暂无轨迹记录").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                    } else {
                        Text("共 \(dailyTrack.points.count) 个轨迹点 · \(dailyTrack.activeSpanText)\(trackStore.isDayFromRemoteArchive(selectedDayKey) ? " · 服务端归档" : "")")
                            .font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                    }
                }
            }.buttonStyle(.plain)
            Spacer()
            if !isToday {
                Button("今天") { LunaHaptics.selection(); selectedDate = Calendar.current.startOfDay(for: Date()) }
                    .font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6).background(LunaColors.accentSoft, in: Capsule()).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
            }
            Button { LunaHaptics.selection(); shiftDay(by: 1) } label: {
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).frame(width: 34, height: 34).background(LunaColors.secondaryBackground, in: Circle())
            }.buttonStyle(.plain).disabled(isToday).opacity(isToday ? 0.35 : 1.0).accessibilityLabel("后一天")
        }.padding(.horizontal, 12).padding(.vertical, 10).background(LunaColors.secondaryBackground.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var mapCard: some View {
        ZStack(alignment: .topTrailing) {
            Map(position: $cameraPosition) {
                if !context.usesPhoneAsSingleSource && isToday {
                    UserAnnotation()
                }
                if displayCoordinates.count >= 2 {
                    MapPolyline(coordinates: displayCoordinates).stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: displayCoordinates).stroke(LunaColors.accent, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                }
                ForEach(stayPoints) { stay in
                    let f = selectedStayId == stay.id
                    Annotation(stay.placeName, coordinate: mapCoordinate(stay.coordinate), anchor: .center) {
                        Button {
                            LunaHaptics.selection(); withAnimation(.easeInOut(duration: 0.2)) { selectedStayId = f ? nil : stay.id }; focusCoordinate(stay.coordinate, spanMeters: 500)
                        } label: {
                            ZStack {
                                Circle().fill(Color.orange.opacity(f ? 0.28 : 0.16)).frame(width: f ? 34 : 24, height: f ? 34 : 24)
                                Circle().fill(.orange).frame(width: f ? 16 : 12, height: f ? 16 : 12).overlay(Circle().stroke(.white, lineWidth: 2))
                            }
                        }.buttonStyle(.plain)
                    }
                }
                if let first = dailyTrack.points.first {
                    Annotation("起点 \(LunaContextManager.timeOnly(first.timestamp))", coordinate: mapCoordinate(first.coordinate), anchor: .bottom) { routeEndpointPin("起", .green) }
                }
                if let last = dailyTrack.points.last, dailyTrack.points.count >= 2 {
                    Annotation("\(isToday ? "最新" : "终点") \(LunaContextManager.timeOnly(last.timestamp))", coordinate: mapCoordinate(last.coordinate), anchor: .bottom) { routeEndpointPin(isToday ? "今" : "终", LunaColors.accent) }
                } else if dailyTrack.points.isEmpty, isToday, let cur = context.snapshot.currentLocation {
                    Annotation("当前位置", coordinate: mapCoordinate(CLLocationCoordinate2D(latitude: cur.latitude, longitude: cur.longitude)), anchor: .bottom) { routeEndpointPin("今", LunaColors.accent) }
                }
            }
            .mapStyle(.standard(elevation: .realistic)).frame(height: 340)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.5))

            VStack(spacing: 8) {
                Button { LunaHaptics.selection(); selectedStayId = nil; fitCameraToTrack(animated: true) } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).frame(width: 34, height: 34).background(.ultraThinMaterial, in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("缩放查看完整路线")
                if let cur = context.snapshot.currentLocation {
                    Button { LunaHaptics.selection(); focusCoordinate(CLLocationCoordinate2D(latitude: cur.latitude, longitude: cur.longitude), spanMeters: 800) } label: {
                        Image(systemName: "location.fill").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent).frame(width: 34, height: 34).background(.ultraThinMaterial, in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel("定位到当前位置")
                }
            }.padding(12)

            if let stay = selectedStay {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.circle.fill").font(.title3).foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stay.placeName).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            Text("停留 \(stay.durationText) · \(LunaContextManager.timeOnly(stay.arrivalDate)) – \(LunaContextManager.timeOnly(stay.departureDate))").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer(minLength: 4)
                        Button { selectedStayId = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(LunaColors.secondaryText) }.buttonStyle(.plain)
                    }.padding(.horizontal, 12).padding(.vertical, 10).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(12)
                }
            }

            if dailyTrack.points.isEmpty && !(isToday && context.snapshot.currentLocation != nil) {
                VStack(spacing: 8) {
                    Image(systemName: "map").font(.title2).foregroundStyle(LunaColors.secondaryText)
                    Text(isToday ? "今天还没有记录到移动路线" : "这一天没有保存轨迹记录").font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                    Text(isToday ? "开启高精度定位后，带着手机外出就会自动画出行动路线。" : "可以点击左上角切换其他日期查看历史足迹。").font(.caption).foregroundStyle(LunaColors.secondaryText).multilineTextAlignment(.center)
                }.padding(16).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).frame(maxWidth: .infinity, maxHeight: .infinity).padding(24)
            }
        }
    }

    private func routeEndpointPin(_ label: String, _ color: Color) -> some View {
        VStack(spacing: 0) {
            Text(label).font(.caption.weight(.bold)).foregroundStyle(.white).frame(width: 26, height: 26)
                .background(color, in: Circle()).overlay(Circle().stroke(.white, lineWidth: 2)).shadow(color: .black.opacity(0.22), radius: 3, y: 1)
            TrianglePointer().fill(color).frame(width: 8, height: 5).offset(y: -1)
        }
    }

    private var statsGrid: some View {
        let km = dailyTrack.totalDistanceKm
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            PAStatTile(icon: "point.topleft.down.curvedto.point.bottomright.up", tint: LunaColors.accent, title: "当日总里程", value: km >= 0.05 ? String(format: "%.2f 公里", km) : (dailyTrack.points.isEmpty ? "--" : "< 0.1 公里"))
            PAStatTile(icon: "dot.radiowaves.left.and.right", tint: .green, title: "记录轨迹点", value: "\(dailyTrack.points.count) 个")
            PAStatTile(icon: "mappin.and.ellipse", tint: .orange, title: "识别停留点", value: "\(stayPoints.count) 处")
            PAStatTile(icon: "clock", tint: .purple, title: "记录时段", value: dailyTrack.activeSpanText)
        }
    }

    @ViewBuilder
    private var trackingStatusCard: some View {
        if context.usesPhoneAsSingleSource {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(LunaColors.accent).frame(width: 8, height: 8)
                    Text("位置与轨迹由你的 iPhone 同步").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Spacer()
                }
                Text("电脑端统一只读展示手机采集的位置与行动路线，无需在 Mac 上单独开启定位。")
                    .font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                Button {
                    Task {
                        await context.syncRemoteContextForCompanionDevice(force: true)
                        await trackStore.loadRemoteTrackIfNeeded(for: selectedDayKey, force: true)
                        fitCameraToTrack(animated: true)
                    }
                } label: {
                    Label("同步最新手机轨迹", systemImage: "arrow.triangle.2.circlepath").font(.caption.weight(.semibold)).frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.small)
            }.paSectionCard()
        } else {
            let reduced = context.isLocationAuthorized && context.isReducedLocationAccuracy
            let dot: Color = context.isLocationDenied ? LunaColors.danger : (!context.isLocationAuthorized || reduced ? LunaColors.warning : (!context.isHighFrequencyTrackingEnabled ? LunaColors.secondaryText : (context.isAlwaysLocationAuthorized ? LunaColors.success : LunaColors.accent)))
            let headline = context.isLocationDenied ? "定位权限已关闭" : (!context.isLocationAuthorized ? "尚未开启定位记录" : (reduced ? "未开启精确位置" : (!context.isHighFrequencyTrackingEnabled ? "高频轨迹记录已暂停" : (context.isAlwaysLocationAuthorized ? "全天高精度轨迹记录中" : "前台高精度轨迹记录中"))))
            let subtitle = context.isLocationDenied ? "请在系统设置中将定位改为「始终」，即可自动画出清晰的每日行动路线。"
                : (!context.isLocationAuthorized ? "开启后每移动 10 米自动记录一个高精度位置点，并过滤室内信号漂移，只保存在本机。"
                    : (reduced ? "系统当前只提供模糊位置，路线与地址会偏移几公里；点下方按钮前往系统设置打开「精确位置」即可恢复。"
                        : (!context.isHighFrequencyTrackingEnabled ? "打开右侧开关即可恢复每 10 米自动记录行动路线。"
                            : (context.isAlwaysLocationAuthorized ? "每移动约 10 米自动采点并过滤漂移，切到后台也能持续记录；所有轨迹仅保存在本机最近 60 天。" : "目前仅在打开应用时记录路线；升级为「始终允许」后，锁屏或切出应用也能画出完整全天轨迹。"))))
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(dot).frame(width: 8, height: 8)
                    Text(headline).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer()
                    if context.isLocationAuthorized {
                        Toggle("", isOn: Binding(get: { context.isHighFrequencyTrackingEnabled }, set: { context.setHighFrequencyTrackingEnabled($0) })).labelsHidden().tint(LunaColors.accent)
                    }
                }
                Text(subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                if context.isLocationDenied {
                    Button { assistant.openSystemSettings() } label: { Label("去系统设置开启定位", systemImage: "gearshape").font(.caption.weight(.semibold)).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.small)
                } else if !context.isLocationAuthorized {
                    Button { context.requestAlwaysLocationAuthorization() } label: { Label("开启高精度行动轨迹", systemImage: "location.fill").font(.caption.weight(.semibold)).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.small)
                } else if reduced {
                    Button { assistant.openSystemSettings() } label: { Label("开启精确位置", systemImage: "scope").font(.caption.weight(.semibold)).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(LunaColors.warning).controlSize(.small)
                } else if !context.isAlwaysLocationAuthorized {
                    Button { context.requestAlwaysLocationAuthorization() } label: { Label("升级为「始终允许」以支持后台连续画线", systemImage: "location.north.line.fill").font(.caption.weight(.semibold)).frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.small)
                }
            }.paSectionCard()
        }
    }

    private var stayPointsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("停留点与时段", systemImage: "mappin.and.ellipse").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer()
                Text("\(stayPoints.count) 处").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
            }
            if stayPoints.isEmpty {
                Text(dailyTrack.points.isEmpty ? "当天暂无停留点记录。" : "同一地点停留满 5 分钟会自动整理成停留点，点选可在地图上定位。").font(.caption).foregroundStyle(LunaColors.secondaryText)
            } else {
                ForEach(stayPoints.reversed()) { stay in
                    let f = selectedStayId == stay.id
                    Button { LunaHaptics.selection(); selectedStayId = stay.id; focusCoordinate(stay.coordinate, spanMeters: 500) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "mappin.circle.fill").font(.title3).foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stay.placeName).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                Text("\(LunaContextManager.timeOnly(stay.arrivalDate)) – \(LunaContextManager.timeOnly(stay.departureDate))").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                            }
                            Spacer(minLength: 6)
                            Text("停留 \(stay.durationText)").font(.caption2.weight(.semibold).monospacedDigit()).padding(.horizontal, 8).padding(.vertical, 4).background(Color.orange.opacity(0.14), in: Capsule()).foregroundStyle(.orange)
                        }.padding(10).background(f ? Color.orange.opacity(0.10) : LunaColors.background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(f ? Color.orange.opacity(0.55) : .clear, lineWidth: 1))
                    }.buttonStyle(.plain)
                }
            }
        }.paSectionCard()
    }

    private var rawTrackPointsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("轨迹点时间轴", systemImage: "list.bullet").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer()
                if dailyTrack.points.count > 10 { Button(showAllPointsList ? "收起" : "展开更多") { withAnimation(.easeInOut(duration: 0.2)) { showAllPointsList.toggle() } }.font(.caption.weight(.semibold)) }
            }
            ForEach(Array(dailyTrack.points.reversed().prefix(showAllPointsList ? 80 : 10))) { pt in
                Button { LunaHaptics.selection(); focusCoordinate(pt.coordinate, spanMeters: 350) } label: {
                    HStack(spacing: 10) {
                        Text(LunaContextManager.timeOnly(pt.timestamp)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(LunaColors.accent).frame(width: 44, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pt.placeName?.isEmpty == false ? pt.placeName! : String(format: "%.5f, %.5f", pt.latitude, pt.longitude)).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            Text("精度 ±\(Int(pt.horizontalAccuracy.rounded()))米\(pt.speed.map { $0 >= 0.5 ? String(format: " · %.1f km/h", $0 * 3.6) : "" } ?? "")").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer(minLength: 4); Image(systemName: "scope").font(.caption2).foregroundStyle(LunaColors.tertiaryText)
                    }.padding(.vertical, 4)
                }.buttonStyle(.plain)
            }
        }.paSectionCard()
    }

    private func shiftDay(by delta: Int) {
        let cal = Calendar.current
        if let next = cal.date(byAdding: .day, value: delta, to: selectedDate) { selectedDate = min(cal.startOfDay(for: next), cal.startOfDay(for: Date())) }
    }

    private func fitCameraToTrack(animated: Bool) {
        let coords: [CLLocationCoordinate2D] = !displayCoordinates.isEmpty
            ? displayCoordinates
            : (isToday ? context.snapshot.currentLocation.map { [mapCoordinate(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude))] } ?? [] : [])
        guard !coords.isEmpty else { return }
        let region: MKCoordinateRegion
        if coords.count == 1 {
            region = MKCoordinateRegion(center: coords[0], latitudinalMeters: 900, longitudinalMeters: 900)
        } else {
            let lats = coords.map(\.latitude), lons = coords.map(\.longitude)
            guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return }
            region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
                span: MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * 1.38, 0.006), longitudeDelta: max((maxLon - minLon) * 1.38, 0.006))
            )
        }
        if animated { withAnimation(.easeInOut(duration: 0.35)) { cameraPosition = .region(region) } } else { cameraPosition = .region(region) }
    }

    private func focusCoordinate(_ rawCoordinate: CLLocationCoordinate2D, spanMeters: CLLocationDistance) {
        let displayCoord = mapCoordinate(rawCoordinate)
        withAnimation(.easeInOut(duration: 0.3)) { cameraPosition = .region(MKCoordinateRegion(center: displayCoord, latitudinalMeters: spanMeters, longitudinalMeters: spanMeters)) }
    }
}

private struct TrianglePointer: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path(); p.move(to: CGPoint(x: rect.midX, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.minX, y: rect.minY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY)); p.closeSubpath(); return p
    }
}
