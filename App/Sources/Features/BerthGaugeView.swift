import SwiftUI
import NaviCore

/// 靠泊仪表显示档位：紧凑（2 行首尾核心）、半屏（完整 6 点表）、全屏大字。
enum BerthDrawerDetent: Int, CaseIterable {
    case compact = 0, standard = 1, expanded = 2
    var next: BerthDrawerDetent {
        BerthDrawerDetent(rawValue: (rawValue + 1) % 3) ?? .compact
    }
    var icon: String {
        switch self {
        case .compact: "chevron.up"
        case .standard: "rectangle.expand.vertical"
        case .expanded: "chevron.down"
        }
    }
}

/// 靠泊仪表。10 Hz 用 `TimelineView` 自取最新帧，不经 `@Observable` 观察（SPEC：10 Hz 不经 SwiftUI 观察）。
struct BerthGaugeView: View {
    let model: ConnectionModel
    let store: BerthStore
    let settings: AppSettings
    let alarm: BerthAlarm
    var display: DisplayPrefs? = nil
    var isCompactDevice: Bool = false
    var onOpenOwnShip: (() -> Void)? = nil

    @State private var detent: BerthDrawerDetent = .standard

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            content
        }
        // 告警状态更新放在 body 之外：View.body 内不得改 @Observable（审 P08）；与界面刷新同为 10 Hz
        .task {
            while !Task.isCancelled {
                alarm.update(worst: evaluate().worst)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private struct Eval {
        var input: BerthInput?, reason: String?
        var line: BerthLine?, result: BerthResult?
        var endLine: BerthLine?, endResult: BerthResult?
        var centerLine: BerthLine?, centerResult: BerthResult?
        var worst: BerthAlert
    }

    private func evaluate() -> Eval {
        let (input, inputReason) = model.berthInput()
        let kpMode = display?.keyPointMode ?? .shoulder15
        // 已绑定 STS 目标时只认 STS 线：目标不可用就明确报原因，不回退到普通泊位线（审核 S1-4）
        func pickLine() -> (line: BerthLine?, stsIssue: String?) {
            if let mmsi = store.stsTargetMMSI {
                guard let inp = input else { return (nil, nil) }
                switch model.stsLine(mmsi: mmsi, ownLat: inp.lat, ownLon: inp.lon) {
                case .line(let l): return (l, nil)
                case .issue(let i): return (nil, i.message)
                }
            }
            return (input.flatMap { store.active(near: $0.lat, lon: $0.lon, headingDeg: $0.headingDeg) }
                    ?? store.active(near: nil, lon: nil), nil)
        }
        let (line, stsIssue) = pickLine()
        let reason = inputReason ?? stsIssue
        let result = (input != nil && line != nil) ? Berthing.evaluate(input!, line: line!, keyPointMode: kpMode) : nil
        let endLine = input.flatMap { store.endLine(near: $0.lat, lon: $0.lon) }
        let endResult = (input != nil && endLine != nil) ? Berthing.evaluate(input!, line: endLine!, keyPointMode: kpMode) : nil
        let centerLine = input.flatMap { store.centerline(near: $0.lat, lon: $0.lon) }
        let centerResult = (input != nil && centerLine != nil) ? Berthing.evaluate(input!, line: centerLine!, keyPointMode: kpMode) : nil
        let worst = ((result?.points ?? []) + (endResult?.points ?? [])).map { Berthing.pointAlert($0) }.max() ?? .ok
        return Eval(input: input, reason: reason, line: line, result: result, endLine: endLine, endResult: endResult, centerLine: centerLine, centerResult: centerResult, worst: worst)
    }

    private static let names: [KeyPointID: String] = [
        .bow: "船首", .stern: "船尾", .bowPort: "首左肩", .bowStarboard: "首右肩", .sternPort: "尾左肩", .sternStarboard: "尾右肩"]
    private static let order: [KeyPointID] = [.bow, .bowPort, .bowStarboard, .stern, .sternPort, .sternStarboard]

    private var speedUnit: BerthSpeedUnit { display?.berthSpeedUnit ?? .cmps }

    @ViewBuilder private var content: some View {
        let pal = Palette.of(settings.theme)
        let ev = evaluate()
        let (reason, line, result, endLine, endResult, worst) = (ev.reason, ev.line, ev.result, ev.endLine, ev.endResult, ev.worst)
        let effectiveDetent: BerthDrawerDetent = isCompactDevice ? detent : .standard

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(line?.name ?? "未选泊位线").font(.headline).lineLimit(1)
                Spacer()
                if let d = display {
                    Button {
                        let all = BerthSpeedUnit.allCases
                        let idx = all.firstIndex(of: d.berthSpeedUnit) ?? 0
                        d.berthSpeedUnit = all[(idx + 1) % all.count]
                    } label: {
                        Text(speedUnit.title).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.thinMaterial, in: Capsule())
                    }.buttonStyle(.plain)
                }
                if let r = result { precisionChip(r.precision) }
                dimsChip
                if isCompactDevice {
                    Button { withAnimation(.easeInOut(duration: 0.2)) { detent = detent.next } } label: {
                        Image(systemName: detent.icon).frame(width: 32, height: 28)
                    }.buttonStyle(.bordered).controlSize(.mini)
                }
            }

            if let reason {
                HStack(spacing: 8) {
                    banner("数据不可用：\(reason)（不使用旧值）", .orange)
                    if reason.contains("尺寸"), let onOpenOwnShip {
                        Button("手填备选") { onOpenOwnShip() }
                            .buttonStyle(.bordered).controlSize(.mini)
                    }
                }
            } else if line == nil {
                banner("请先在「泊位线」里新建或选择泊位线", .orange)
            }

            if endResult?.crossed == true { banner("越过端线！关键点已越过端线", .red) }
            if worst == .danger {
                Button { alarm.acknowledge() } label: {
                    Label(alarm.acknowledged ? "已确认（降级后复位）" : "危险！点此确认静音", systemImage: alarm.acknowledged ? "speaker.slash" : "speaker.wave.3.fill")
                        .frame(maxWidth: .infinity, minHeight: 60)
                }.buttonStyle(.borderedProminent).tint(Color(pal.danger)).foregroundStyle(settings.theme == .day ? Color.white : Color.black).disabled(alarm.acknowledged)
            }

            if let r = result {
                if r.degradation == .noROT { banner("无有效 ROT：各点速度相同，仅为天线处横移速度", .orange) }
                if r.degradation == .fastTurn { banner("快速转向（ROT ±127）：无定量，已停用预测与首尾速度差", .red) }
                if r.crossed { banner("越线！关键点已越过泊位线", .red) }

                let visibleOrder: [KeyPointID] = effectiveDetent == .compact ? [.bow, .stern] : Self.order
                Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 4) {
                    GridRow {
                        Text("").gridColumnAlignment(.leading); Text("距离"); Text("速度")
                    }.font(.caption).foregroundStyle(.secondary)
                    ForEach(visibleOrder, id: \.self) { id in
                        if let k = r.points.first(where: { $0.id == id }) { row(k, pal, big: effectiveDetent == .expanded) }
                    }
                }

                if effectiveDetent != .compact {
                    if let e = endResult, let el = endLine, let k = e.points.min(by: { $0.distance < $1.distance }) {
                        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 4) {
                            GridRow { Text("端线 \(el.name)").frame(maxWidth: .infinity, alignment: .leading).font(.caption).foregroundStyle(.secondary); Text(""); Text("") }
                            row(k, pal, name: (Self.names[k.id] ?? "") + "→端线", big: false)
                        }
                    }
                    if let cr = ev.centerResult, let cl = ev.centerLine,
                       let bow = cr.points.first(where: { $0.id == .bow }),
                       let stern = cr.points.first(where: { $0.id == .stern }) {
                        Text(String(format: "中线 %@：首 %+.1f m｜尾 %+.1f m", cl.name, bow.distance, stern.distance))
                            .font(.caption.monospacedDigit()).foregroundStyle(Color(pal.caution))
                    }
                    HStack(spacing: 16) {
                        Text(String(format: "夹角 %.0f°", r.angleDeg))
                        Text(String(format: "纵向 %@%@", r.longitudinalSpeed >= 0 ? "+" : "-", speedUnit.format(r.longitudinalSpeed)))
                        Text("不含流").foregroundStyle(.secondary)
                    }.font(.callout.monospacedDigit())
                    if let st = model.stoppingEstimate, let tts = st.timeToStopSeconds, let dts = st.distanceToStopMeters {
                        Text(String(format: "停船估算（恒减速度）：%.0f s｜%.0f m（%.2f kn/min）", tts, dts, st.accelKnotsPerMin))
                            .font(.caption.monospacedDigit()).foregroundStyle(Color(pal.caution))
                    }
                    if let i = ev.input, let p = pivotLine(i) { Text(p).font(.caption.monospacedDigit()).foregroundStyle(Color(pal.caution)) }
                    Text(checkLine).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: effectiveDetent == .expanded ? .infinity : 430, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .opacity(reason == nil ? 1 : 0.6)
    }

    private func row(_ k: KeyPointResult, _ pal: Palette, name: String? = nil, big: Bool = false) -> some View {
        let a = Berthing.pointAlert(k)
        let col = Color(a == .danger ? pal.danger : (a == .caution ? pal.caution : pal.safe))
        let speed = k.approachSpeed
        return GridRow {
            Text(name ?? Self.names[k.id] ?? "").frame(maxWidth: .infinity, alignment: .leading)
            Text(String(format: "%.1f m", k.distance)).font(big ? .title2.bold().monospacedDigit() : .title3.bold().monospacedDigit())
                .foregroundStyle(k.distance < 0 ? Color(pal.danger) : .primary)
            HStack(spacing: 3) {
                if a != .ok { Label(a == .danger ? "危险" : "注意", systemImage: a == .danger ? "exclamationmark.triangle.fill" : "exclamationmark.triangle").font(.caption.weight(.bold)).labelStyle(.titleAndIcon) }
                Image(systemName: speed >= 0 ? "arrow.down.to.line" : "arrow.up.to.line")
                Text(speedUnit.format(speed)).font(big ? .title2.bold().monospacedDigit() : .title3.bold().monospacedDigit()).lineLimit(1).fixedSize()
                Text(abs(speed) < 0.005 ? "—" : (speed > 0 ? "靠拢" : "离开")).font(.caption)
                if let s = k.approachSigma { Text(String(format: "±%.0f", s * 100)).font(.caption2).foregroundStyle(.secondary) }
            }.foregroundStyle(col)
        }
    }

    private func pivotLine(_ i: BerthInput) -> String? {
        guard case .degPerMin(let d)? = i.rot, abs(d) >= TrendTracker.turnEnter, let h = i.headingDeg,
              OwnShipGraphics.usableROT(d, ageSeconds: model.snapshot.rot?.ageSeconds) != nil else { return nil }
        let k = ShipKinematics(sogKnots: i.sogKnots, cogDeg: i.cogDeg, headingDeg: h, rotDegPerMin: d)
        guard let x = k.pivotX, abs(x) <= OwnShipGraphics.pivotRangeFactor * max(i.dims.length, 60) else { return "支点：远在船体之外（近乎平移）" }
        let aft = i.dims.toBow - x
        if aft < 0 { return String(format: "支点：船首之前 %.0f m（船外）", -aft) }
        if aft > i.dims.length { return String(format: "支点：船尾之后 %.0f m（船外）", aft - i.dims.length) }
        return String(format: "支点：距船首 %.0f m（%.0f%% 船长）", aft, aft / i.dims.length * 100)
    }

    private var checkLine: String {
        guard let s = model.predictionSummary else { return "预测校核：采集中（需在移动或转向，约需 3 次预测到期）" }
        return String(format: "预测校核（%.0f 秒）：位置误差 %.1f m｜艏向误差 %.1f°（近 %d 次平均）", s.horizon, s.meanPositionError, s.meanHeadingError, s.count)
    }

    private var dimsChip: some View {
        let s = model.profile.dimsSource
        let t: String = switch s {
        case .ais: "尺寸：AIS"
        case .cached: "尺寸：MMSI档案"
        case .manual: "尺寸：手填备选"
        case .default: model.demoRunning ? "尺寸：演示" : "等待实船尺寸"
        }
        return Text(t).font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
            .background(s == .default ? AnyShapeStyle(Color.orange.opacity(0.35)) : AnyShapeStyle(.thinMaterial), in: Capsule())
    }

    private func precisionChip(_ p: BerthPrecision) -> some View {
        let t: String = switch p { case .aisLevel: "AIS 级"; case .terminalLevel: "终端级"; case .uncalibrated: "未校核" }
        return Text(t + "｜未经实测标定").font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
            .background(.thinMaterial, in: Capsule())
    }

    private func banner(_ t: String, _ c: Color) -> some View {
        Text(t).font(.caption.weight(.semibold)).foregroundStyle(c)
    }
}
