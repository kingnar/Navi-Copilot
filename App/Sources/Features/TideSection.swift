import SwiftUI
import NaviCore

/// 「潮汐」段：三个数据来源（离线 37 港调和 / 官方 485 站在线查询 / 手动潮汐表余弦推演）共用一套日期、农历潮汛、手势曲线、乘潮窗口与 UKC。
struct TideSectionView: View {
    let model: ConnectionModel
    @AppStorage("tideSourceMode") private var mode = "harmonic"
    @AppStorage("tideStation") private var stationCode = ""
    @AppStorage("officialPortCode") private var officialCode = ""
    @AppStorage("officialPortName") private var officialName = ""
    @AppStorage("manualTideName") private var manualName = ""
    @AppStorage("manualTideJSON") private var manualJSON = ""
    /// 0 = 未录入：不再用占位值（12 m / 10 m）参与 UKC（审核 N-60）。
    @AppStorage("ukcChartDepth") private var chartDepth = 0.0
    @AppStorage("ukcDraft") private var draft = 0.0
    @AppStorage("ownDraughtMode") private var draughtMode = FieldMode.auto.rawValue
    /// 吃水有效值：自动模式且已取到 AIS（或其档案）时用 AIS 值，否则用手填备选值。
    private var aisDraught: Double? {
        let p = model.profile
        guard draughtMode == FieldMode.auto.rawValue, p.draughtSource == .ais || p.draughtSource == .cached else { return nil }
        return p.draught
    }
    private var effDraft: Double { aisDraught ?? draft }
    @AppStorage("ukcWave") private var wave = 0.0
    @AppStorage("ukcDatumSignature") private var confirmedSignature = ""
    @AppStorage("ukcConfined") private var confined = true
    @AppStorage("ukcMin") private var ukcMin = 0.5
    /// 当前视野主 S-57 图幅摘要（由上层传入，用于基准面签名与未更新图幅保护）。
    var activeChartDatumNote: (id: String, sdat: Int, hasUnappliedUpdates: Bool)? = nil

    @State private var stations: [TideStation] = []
    @State private var loadError: String?
    @State private var tideDate = Date()
    @State private var activeHour: Double?
    @State private var showLegend = false
    @State private var showPorts = false
    @State private var points: [ManualTidePoint] = []
    @State private var pointsLoaded = false
    // 官方在线
    @State private var officialDay: OfficialDayData?
    @State private var officialStale = false
    @State private var officialRoute = ""
    @AppStorage("tideRelayURL") private var relayURL = OfficialTideService.defaultRelay
    @State private var relayKey = Keychain.get(OfficialTideService.relayKeyAccount) ?? ""
    @State private var officialError: String?
    @State private var officialLoading = false
    @State private var refreshTick = 0

    private var ownPos: (Double, Double)? { model.snapshot.position.map { ($0.value.latitude, $0.value.longitude) } }
    private var harmonicStation: TideStation? {
        if let s = stations.first(where: { $0.portCode == stationCode }) { return s }
        if let p = ownPos { return TideDatabase.nearest(to: p.0, p.1, in: stations)?.0 }
        return nil
    }
    private static func normStationName(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["潮位站", "海洋站", "验潮站", "港", "站"] where t.hasSuffix(suffix) && t.count > suffix.count {
            t = String(t.dropLast(suffix.count))
        }
        return t
    }
    /// 官方站名与 37 港中某站归一化同名时，官方不可用可回退到离线调和。
    private var fallbackStation: TideStation? {
        let target = Self.normStationName(officialName)
        guard !target.isEmpty else { return nil }
        return stations.first { Self.normStationName($0.portName) == target }
    }
    private var isoDate: String {   // 官方平台按北京时间的日期
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 480 * 60)!
        let p = c.dateComponents([.year, .month, .day], from: tideDate)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }

    private var tz: TimeZone {
        switch mode {
        case "harmonic": return TimeZone(secondsFromGMT: (harmonicStation?.timezoneOffsetMin ?? 480) * 60) ?? .current
        case "official": return TimeZone(secondsFromGMT: (officialDay?.timezoneOffsetMin ?? 480) * 60) ?? .current
        default: return TimeZone(secondsFromGMT: 480 * 60) ?? .current
        }
    }
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c }
    private var day0: Double { cal.startOfDay(for: tideDate).timeIntervalSince1970 }

    private var curve: TideCurve? {
        switch mode {
        case "harmonic": return harmonicStation.map { TideCurve.harmonic($0, day0Unix: day0) }
        case "official":
            if let d = officialDay, let c = TideCurve.official(d) { return c }
            if officialError != nil, let s = fallbackStation { return TideCurve.harmonic(s, day0Unix: day0) }
            return nil
        default: return TideCurve.manual(points, label: manualName.isEmpty ? "手动潮汐表" : manualName)
        }
    }

    var body: some View {
        Section("潮汐") {
            Picker("数据来源", selection: $mode) {
                Text("离线 37 港").tag("harmonic"); Text("官方 485 站").tag("official"); Text("手动潮汐表").tag("manual")
            }.pickerStyle(.segmented)
                .task(id: "\(mode)|\(officialCode)|\(isoDate)|\(refreshTick)") { await loadOfficialIfNeeded() }
            if let e = loadError { Text(e).foregroundStyle(.red) }
            sourceControls
            dateRow
            if let c = curve { curveBody(c) } else { emptyHint }
        }
        if let c = curve { ukcSection(c) }
    }

    // MARK: 来源选择

    @ViewBuilder private var sourceControls: some View {
        switch mode {
        case "harmonic":
            Picker("测站", selection: $stationCode) {
                Text("自动（离本船最近，65 nm 内）").tag("")
                ForEach(stations) { Text($0.portName).tag($0.portCode) }
            }
            .task { if stations.isEmpty { do { stations = try TideDatabase.bundled() } catch { loadError = "潮汐数据加载失败：\(error)" } } }
        case "official":
            Button { showPorts = true } label: {
                HStack { Text("官方站点"); Spacer(); Text(officialName.isEmpty ? "选择（485 站）" : "\(officialName)（\(officialCode)）").foregroundStyle(.secondary) }
            }
            .sheet(isPresented: $showPorts) { OfficialPortPicker { p in officialCode = p.code; officialName = p.name; showPorts = false } }
            .task { if stations.isEmpty { stations = (try? TideDatabase.bundled()) ?? [] } }
            if officialLoading { ProgressView("向国家海洋信息中心查询中…") }
            if officialStale { Text("联网失败，显示本地缓存（可能不是最新）。").font(.caption).foregroundStyle(.orange) }
            if !officialRoute.isEmpty && officialDay != nil { Text("数据线路：\(officialRoute)").font(.caption).foregroundStyle(.secondary) }
            DisclosureGroup("取数线路") {
                TextField("中转服务地址（https）", text: $relayURL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                Text("官方站仅经你自己的新加坡中转服务器（只收到港口代码与日期）拉取并本地缓存；中转不可达时自动使用本地缓存或回退「离线 37 港调和」同名站（已停用客户端直连网页抓取）。")
                    .font(.caption2).foregroundStyle(.secondary)
                SecureField("访问口令（服务器启用鉴权时填）", text: $relayKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().font(.footnote.monospaced())
                    .onChange(of: relayKey) { Keychain.set(relayKey.trimmingCharacters(in: .whitespacesAndNewlines), for: OfficialTideService.relayKeyAccount); refreshTick += 1 }
                Text("口令只存本机钥匙串，随请求以 X-Relay-Key 发给中转；服务器没开鉴权时留空。").font(.caption2).foregroundStyle(.secondary)
                if relayURL.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("未配置中转：官方 485 站不可用，只能用「离线 37 港调和」。").font(.caption2).foregroundStyle(.orange)
                }
                Button("恢复默认") { relayURL = OfficialTideService.defaultRelay }.font(.caption)
            }
            .font(.caption)
            if let e = officialError {
                Text(e + (fallbackStation != nil ? "；已回退到离线调和 37 港同名站。" : "")).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("刷新") { refreshTick += 1 }.buttonStyle(.bordered).disabled(officialCode.isEmpty)
                if let u = URL(string: "\(OfficialTideParser.baseURL)/Tide/TideData?PortCode=\(officialCode)&TideType=0&SiteGroup=3&DataType=1"), !officialCode.isEmpty {
                    Link("打开官方网页", destination: u)
                }
            }
            Text("数据经自有中转服务获取并缓存（原始来源：国家海洋信息中心潮汐潮流信息服务平台），中转返回离线调和推算时会被拒收。仅作参考，以纸质《潮汐表》为准。")
                .font(.caption2).foregroundStyle(.secondary)
        default:
            manualEditor
        }
    }

    private var emptyHint: some View {
        Text(mode == "official" ? (officialCode.isEmpty ? "先选择一个官方站点。" : (officialLoading ? "—" : "暂无数据。"))
             : mode == "manual" ? "至少填 2 个有效的高低潮（时间 HH:mm、潮高 m）才能推演。"
             : (stations.isEmpty ? "—" : "本船附近 65 nm 内没有测站，请手动选择。"))
            .foregroundStyle(.secondary)
    }

    // MARK: 手动潮汐表

    @ViewBuilder private var manualEditor: some View {
        TextField("港口 / 测站名（自填）", text: $manualName)
        ForEach($points) { $p in
            HStack {
                TextField("HH:mm", text: $p.time).frame(width: 64).keyboardType(.numbersAndPunctuation).textFieldStyle(.roundedBorder)
                TextField("潮高 m", value: $p.heightM, format: .number.precision(.fractionLength(0...2))).keyboardType(.decimalPad)
                    .frame(width: 70).textFieldStyle(.roundedBorder)
                Picker("", selection: $p.isHigh) { Text("高").tag(true); Text("低").tag(false) }.pickerStyle(.segmented).frame(width: 90)
                Button(role: .destructive) { points.removeAll { $0.id == p.id } } label: { Image(systemName: "trash") }.buttonStyle(.plain)
            }
        }
        Button("添加高低潮") { points.append(ManualTidePoint(time: "", heightM: 0, isHigh: points.last.map { !$0.isHigh } ?? true)) }
        Text("按纸质《潮汐表》抄录当天的高低潮（时间为该港当地时间，潮高相对该表的基准面）。相邻高低潮之间做半周期余弦插值，两端按日周期外推；这是近似，不含气象增减水，不给不确定度。")
            .font(.caption2).foregroundStyle(.secondary)
            .onAppear {
                guard !pointsLoaded else { return }
                pointsLoaded = true
                if let d = manualJSON.data(using: .utf8), let p = try? JSONDecoder().decode([ManualTidePoint].self, from: d) { points = p }
            }
            .onChange(of: points) { if let d = try? JSONEncoder().encode(points) { manualJSON = String(decoding: d, as: UTF8.self) } }
    }

    // MARK: 日期与农历

    @ViewBuilder private var dateRow: some View {
        HStack {
            Button { tideDate = cal.date(byAdding: .day, value: -1, to: tideDate) ?? tideDate } label: { Image(systemName: "chevron.left") }.buttonStyle(.bordered)
            DatePicker("", selection: $tideDate, displayedComponents: .date).labelsHidden().environment(\.timeZone, tz)
            Button { tideDate = cal.date(byAdding: .day, value: 1, to: tideDate) ?? tideDate } label: { Image(systemName: "chevron.right") }.buttonStyle(.bordered)
            Spacer()
            Button("今天") { tideDate = Date() }.buttonStyle(.bordered)
        }
        let lunar = LunarTide.info(for: Date(timeIntervalSince1970: day0 + 43200))
        HStack(spacing: 10) {
            Image(systemName: lunar.moonPhaseSymbol).font(.title3).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(lunar.lunarText) · \(lunar.moonPhaseName)").font(.subheadline.bold())
                Text(lunar.strength.hint).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Text(lunar.strength.rawValue).font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                .background(strengthColor(lunar.strength).opacity(0.2), in: Capsule()).foregroundStyle(strengthColor(lunar.strength))
            Button { showLegend = true } label: { Image(systemName: "info.circle") }.buttonStyle(.plain)
        }
        .sheet(isPresented: $showLegend) { TideLegendSheet() }
    }

    private func strengthColor(_ t: TideStrength) -> Color {
        switch t { case .superSpring: .red; case .spring: .orange; case .moderate: .blue; case .neap: .green }
    }

    // MARK: 曲线与读数

    private var nowT: Double { Date().timeIntervalSince1970 }
    private var isToday: Bool { nowT >= day0 && nowT < day0 + 86400 }
    private var nowHour: Double? { isToday ? (nowT - day0) / 3600 : nil }

    private var currentDatumSignature: String {
        let chartKey = activeChartDatumNote.map { "\($0.id):\($0.sdat)" } ?? "nochart"
        if mode == "official" {
            if officialDay != nil { return "official|\(officialCode)|\(chartKey)" }
            if officialError != nil, let fb = fallbackStation { return "harmonic-fallback|\(fb.portCode)|\(chartKey)" }
            return "official|\(officialCode)|\(chartKey)"
        }
        let station = mode == "harmonic" ? (harmonicStation?.portCode ?? "none") : manualName
        return "\(mode)|\(station)|\(chartKey)"
    }
    private var datumOK: Bool {
        guard activeChartDatumNote?.hasUnappliedUpdates != true else { return false }
        return confirmedSignature == currentDatumSignature && !confirmedSignature.isEmpty
    }
    private var datumOKBinding: Binding<Bool> {
        Binding(
            get: { datumOK },
            set: { confirmedSignature = $0 ? currentDatumSignature : "" }
        )
    }

    /// 下沉量：优先对水航速（STW，逆流时 SOG 偏小），其次 SOG；两者都不新鲜时返回 nil——不得当作 0（审核 N-40）。
    private var squatSpeed: Double? {
        if let stw = model.stwKnots { return stw }
        if model.snapshot.velocity?.fresh == true { return model.snapshot.velocity?.value.sogKnots }
        return nil
    }
    private var squatNow: Double? { squatSpeed.map { UKC.squatM(speedKnots: $0, confined: confined) } }
    private func thresholdM(_ c: TideCurve) -> Double? {
        (datumOK && chartDepth > 0 && effDraft >= 0.5) ? squatNow.map { ukcMin + effDraft + $0 + wave + (c.uncertaintyM ?? 0) - chartDepth } : nil
    }

    @ViewBuilder private func curveBody(_ c: TideCurve) -> some View {
        let showH = activeHour ?? nowHour
        VStack(alignment: .leading, spacing: 4) {
            if let h = showH {
                let v = c.height(atHour: h)
                HStack(alignment: .firstTextBaseline) {
                    Text(String(format: "%@ %.2f m", activeHour == nil ? "现在" : TideScrubChart.hhmm(h), v)).font(.title2.bold().monospacedDigit())
                    Text(c.isRising(atHour: h) ? "涨潮 ↑" : "落潮 ↓").font(.caption.bold()).foregroundStyle(c.isRising(atHour: h) ? Color.green : Color.orange)
                }
            }
            Text("来源：\(c.source.rawValue)｜\(c.label)").font(.caption).foregroundStyle(.secondary)
            if let b = c.benchmark { Text("基准面：\(b)（预报潮高相对此面）").font(.caption).foregroundStyle(.secondary) }
            if let u = c.uncertaintyM {
                Text(String(format: "估算 ±%.0f cm（拟合 RMSE，最大约 20 cm）；纯天文潮，不含气象增减水。", u * 100)).font(.caption).foregroundStyle(.orange)
            } else {
                Text("该来源不提供不确定度；纯天文潮 / 表值，不含气象增减水。").font(.caption).foregroundStyle(.orange)
            }
        }
        TideScrubChart(curve: c, thresholdM: thresholdM(c), nowHour: nowHour, activeHour: $activeHour)
        Text("长按曲线约 0.1 秒后左右拖动，可读取任意时刻潮高（15 分钟吸附）。时间为测站当地时间 UTC\(String(format: "%+d", c.tzOffsetMin / 60))。")
            .font(.caption2).foregroundStyle(.secondary)
        if let th = thresholdM(c) {
            let iv = c.safeIntervals(thresholdM: th)
            Text(iv.isEmpty ? String(format: "当日无满足 UKC ≥ %.2f m 的乘潮时段（需潮高 ≥ %.2f m）。", ukcMin, th)
                 : String(format: "乘潮窗口（UKC ≥ %.2f m，需潮高 ≥ %.2f m）：", ukcMin, th) + iv.map { "\($0.isFlood ? "涨" : "落")\(TideScrubChart.hhmm($0.startHour))–\(TideScrubChart.hhmm($0.endHour))" }.joined(separator: "、"))
                .font(.caption).foregroundStyle(iv.isEmpty ? Color.orange : Color.green)
            Stepper(value: $ukcMin, in: 0...3, step: 0.05) { Text(String(format: "最小 UKC 要求 %.2f m（默认值无依据，按公司 / 港口规定改）", ukcMin)).font(.caption) }
        } else {
            Text("乘潮窗口需要先在下方「富余水深」里填海图水深、吃水并勾选水深基准已核对。").font(.caption).foregroundStyle(.secondary)
        }
        ForEach(Array(c.extremes.enumerated()), id: \.offset) { _, e in
            HStack {
                Text(e.isHigh ? "高潮" : "低潮"); Spacer()
                Text(TideScrubChart.hhmm(e.hour)).monospacedDigit()
                Text(String(format: "%.2f m", e.heightM)).monospacedDigit().frame(width: 70, alignment: .trailing)
            }
        }
        if let n = nextExtremum(c) { Text(n).font(.caption).foregroundStyle(.secondary) }
    }

    private func nextExtremum(_ c: TideCurve) -> String? {
        guard let h = nowHour, let e = c.extremes.first(where: { $0.hour > h + 0.05 }) else { return nil }
        let m = Int(((e.hour - h) * 60).rounded())
        return "距下个\(e.isHigh ? "高潮" : "低潮")：\(m / 60)h \(String(format: "%02d", m % 60))m（\(TideScrubChart.hhmm(e.hour))）"
    }

    // MARK: UKC

    @ViewBuilder private func ukcSection(_ c: TideCurve) -> some View {
        let lowH = c.extremes.filter { !$0.isHigh }.min(by: { $0.heightM < $1.heightM })?.hour ?? 12
        let hour = activeHour ?? nowHour ?? lowH
        let input = UKC.Input(chartDepthM: chartDepth, tideHeightM: c.height(atHour: hour), draftM: effDraft, squatM: squatNow ?? 0, waveAllowanceM: wave,
                              tideRmseM: c.uncertaintyM ?? 0, datumConfirmed: datumOK)
        Section("富余水深（UKC）估算（\(activeHour == nil && nowHour == nil ? "当日最低潮 " : "")\(TideScrubChart.hhmm(hour))）") {
            Stepper(value: $chartDepth, in: 0...60, step: 0.1) { Text(chartDepth <= 0 ? "海图水深 未录入" : String(format: "海图水深 %.1f m", chartDepth)) }
            if let a = aisDraught {
                LabeledContent("吃水（自动 · 本船 AIS）") { Text(String(format: "%.1f m", a)).monospacedDigit() }
                Text("来自船上 AIS 静态报告，由船员手录、可能过期，请与引航卡核对；要手填请在 设置 → 本船 切到「手动」。").font(.caption).foregroundStyle(.orange)
            } else {
                Stepper(value: $draft, in: 0...30, step: 0.1) { Text(draft < 0.5 ? "吃水 未录入（须 ≥ 0.5 m）" : String(format: "吃水 %.1f m（手填）", draft)) }
            }
            Stepper(value: $wave, in: 0...5, step: 0.1) { Text(String(format: "波浪等裕度 %.1f m（手动）", wave)) }
            Toggle("受限航道（下沉量分母 50）", isOn: $confined)
            if let ch = activeChartDatumNote, ch.hasUnappliedUpdates {
                Label("当前视野图幅 \(ch.id) 含未应用 .001+ 更新文件，禁止用该图水深算 UKC", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.red)
            } else {
                Toggle("已核对：海图水深基准 = 本站潮高基准面", isOn: datumOKBinding)
            }
            let sq = squatNow
            switch sq == nil ? UKC.Result.unavailable("航速（SOG / STW）过期，无法估算下沉量") : UKC.compute(input) {
            case .unavailable(let why):
                Text("UKC 不可用：\(why)。").font(.caption.bold()).foregroundStyle(.orange)
            case .datumUnconfirmed:
                Text("水深基准与潮高基准未核对：只显示潮高，不给 UKC。海图水深基准（S-57 的 SDAT）常与潮高基准不同，须确认后再勾选。").font(.caption).foregroundStyle(.orange)
            case .clearance(let m, let pct):
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "UKC ≈ %.2f m（%.0f%% 吃水）", m, pct)).font(.title3.bold().monospacedDigit()).foregroundStyle(m < 0 ? Color.red : .primary)
                    if let spd = squatSpeed, spd > UKC.squatAdvisorySpeedKnots {
                        Text(String(format: "⚠︎ 当前航速 %.1f kn > %.0f kn，超出 Barrass 简式常规适用范围，下沉量仅供参考。", spd, UKC.squatAdvisorySpeedKnots))
                            .font(.caption.bold()).foregroundStyle(.orange)
                    }
                    Text(String(format: "= 水深 %.1f + 潮高 %.2f − 吃水 %.1f − 下沉量 %.2f − 波浪 %.1f − 潮高不确定度 %.2f", chartDepth, input.tideHeightM, effDraft, sq ?? 0, wave, input.tideRmseM))
                        .font(.caption).foregroundStyle(.secondary)
                    Text("估算值，不含气象增减水与潮流；不替代正规富余水深核算。").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: 官方在线加载

    @MainActor private func loadOfficialIfNeeded() async {
        guard mode == "official", !officialCode.isEmpty else { return }
        officialLoading = true; officialError = nil; officialDay = nil; defer { officialLoading = false }
        do {
            let r = try await OfficialTideService.shared.day(code: officialCode, isoDate: isoDate, force: refreshTick > 0)
            officialDay = r.data; officialStale = r.stale; officialRoute = r.route
        } catch {
            officialDay = nil; officialStale = false; officialRoute = ""
            officialError = (error as? LocalizedError)?.errorDescription ?? "查询失败：\(error.localizedDescription)"
        }
    }
}

/// 官方 485 站选择（可搜索；清单 24 h 缓存，联网失败用本地缓存）。
struct OfficialPortPicker: View {
    let onPick: (OfficialPort) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var ports: [OfficialPort] = []
    @State private var query = ""
    @State private var note: String?
    @State private var loading = true

    private var shown: [OfficialPort] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? ports : ports.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.code.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let n = note { Text(n).font(.caption).foregroundStyle(.orange) }
                if loading { ProgressView() }
                ForEach(shown) { p in
                    Button { onPick(p) } label: { HStack { Text(p.name); Spacer(); Text(p.code).font(.caption.monospaced()).foregroundStyle(.secondary) } }
                }
            }
            .searchable(text: $query, prompt: "站名或代码")
            .navigationTitle("官方潮汐站（\(ports.count)）")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .task { await load(force: false) }
            .refreshable { await load(force: true) }
        }
    }

    @MainActor private func load(force: Bool) async {
        loading = true; defer { loading = false }
        do {
            let r = try await OfficialTideService.shared.ports(force: force)
            ports = r.ports; note = r.stale ? "联网失败，显示本地缓存的站点清单。" : nil
        } catch {
            note = (error as? LocalizedError)?.errorDescription ?? "站点清单加载失败：\(error.localizedDescription)"
        }
    }
}
