import SwiftUI
import NaviCore

/// 天气图层与沿线天气 / ETA。数据为模式预报，不可用于导航。
struct WeatherView: View {
    let weather: WeatherModel
    let routes: RouteStore
    let model: ConnectionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("预报 · 不可用于导航").font(.footnote).foregroundStyle(.secondary)
                    Toggle("显示天气图层", isOn: Binding(get: { weather.show }, set: { weather.show = $0 }))
                }
                Section("图层（地图视野内 4×5 格点读数）") {
                    layerToggle("风", "风向箭头 + 风速 kn（箭头指向风吹去的方向）", \.wind)
                    layerToggle("气压", "格点海平面气压 hPa（不画等压线）", \.pressure)
                    layerToggle("浪", "浪高 m + 浪向箭头", \.waves)
                    layerToggle("海流", "流向箭头 + 流速 kn（模式海流，含潮流成分【待核实】）", \.currents)
                    VStack(alignment: .leading) {
                        Text("预报时刻：现在 + \(weather.hourOffset) h").font(.callout.monospacedDigit())
                        Slider(value: Binding(get: { Double(weather.hourOffset) }, set: { weather.hourOffset = Int($0 / 3) * 3 }), in: 0...72, step: 3)
                    }
                }
                Section("数据来源") {
                    source("Open-Meteo 预报 · 风 / 气压", weather.forecastUpdated, weather.forecastError, used: weather.needsForecast)
                    source("Open-Meteo Marine · 浪 / 海流", weather.marineUpdated, weather.marineError, used: weather.needsMarine)
                    if weather.busy { ProgressView("获取中…") }
                    Text("原型使用 Open-Meteo 公共接口（非商业免费，条款与署名要求【待核实】）；只发送格点经纬度。船上无互联网时不可用。风向 / 浪向为来向。").font(.caption).foregroundStyle(.secondary)
                }
                routeSection
            }
            .navigationTitle("天气")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func layerToggle(_ title: String, _ sub: String, _ kp: ReferenceWritableKeyPath<WeatherModel, Bool>) -> some View {
        Toggle(isOn: Binding(get: { weather[keyPath: kp] }, set: { weather[keyPath: kp] = $0 })) {
            VStack(alignment: .leading) { Text(title); Text(sub).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func source(_ name: String, _ t: Date?, _ err: String?, used: Bool) -> some View {
        HStack {
            Circle().fill(err != nil ? .red : (t != nil ? .green : .gray)).frame(width: 9, height: 9)
            Text(name).font(.callout)
            Spacer()
            Text(err ?? (t.map { "更新于 " + $0.formatted(date: .omitted, time: .shortened) } ?? (used ? "待获取" : "未加载")))
                .font(.caption).foregroundStyle(err != nil ? .red : .secondary)
        }
    }

    @ViewBuilder private var routeSection: some View {
        Section("航线天气与 ETA") {
            if let r = routes.active {
                let sog = model.snapshot.velocity?.value.sogKnots
                let kn = (sog ?? 0) >= 1 ? sog! : routes.plannedKnots
                Text("\(r.name)｜按 \(String(format: "%.1f", kn)) kn \((sog ?? 0) >= 1 ? "（当前 SOG）" : "（计划航速）") 从现在出发推算").font(.caption).foregroundStyle(.secondary)
                Button(weather.routeBusy ? "获取中…" : "计算沿线天气") { Task { await weather.loadRoute(r, knots: kn) } }
                    .disabled(weather.routeBusy)
                ForEach(weather.routeRows) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(row.id == 0 ? "起点" : (row.id == weather.routeRows.count - 1 ? "终点" : "点 \(row.id)"))  ETA \(row.eta.formatted(.dateTime.month().day().hour().minute()))").font(.callout.weight(.semibold))
                        HStack(spacing: 12) {
                            wx("风", row.wx.windKn.map { String(format: "%.0f kn", $0) }, hot: (row.wx.windKn ?? 0) >= 25)
                            wx("浪", row.wx.waveM.map { String(format: "%.1f m", $0) }, hot: (row.wx.waveM ?? 0) >= 2.5)
                            wx("压", row.wx.pressure.map { String(format: "%.0f hPa", $0) }, hot: false)
                            wx("流", row.wx.curKn.map { String(format: "%.1f kn", $0) }, hot: false)
                        }.font(.caption.monospacedDigit())
                    }
                }
                if let n = weather.routeNote { Text(n).font(.caption).foregroundStyle(.orange) }
                Text("风 ≥ 25 kn、浪 ≥ 2.5 m 标橙色（默认提示阈值，非安全判据）。航速取当前 SOG（≥ 1 kn）否则用「航线」页的计划航速。").font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("先在「航线」页激活一条航线。").foregroundStyle(.secondary)
            }
        }
    }

    private func wx(_ k: String, _ v: String?, hot: Bool) -> some View {
        Text("\(k) \(v ?? "—")").foregroundStyle(hot ? Color.orange : .primary)
    }
}
