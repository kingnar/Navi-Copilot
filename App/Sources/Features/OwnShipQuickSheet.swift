import SwiftUI
import NaviCore

/// 一屏「本船动静态状态与分项手填备选面板」：
/// 海图左上本船胶囊点按即开，支持分项切换自动/手填备选、双天线实测校准与传感器隔离。
struct OwnShipQuickSheet: View {
    @Bindable var model: ConnectionModel
    @Environment(\.dismiss) private var dismiss

    @AppStorage("ownDimsMode") private var dimsModeRaw = FieldMode.auto.rawValue
    @AppStorage("ownDraughtMode") private var draughtModeRaw = FieldMode.auto.rawValue
    @AppStorage("ownAntennaMode") private var antennaModeRaw = AntennaMode.followPositionSource.rawValue
    @AppStorage("dimBow") private var dimBow = 120.0
    @AppStorage("dimStern") private var dimStern = 70.0
    @AppStorage("dimPort") private var dimPort = 16.0
    @AppStorage("dimStbd") private var dimStbd = 16.0
    @AppStorage("ukcDraft") private var ukcDraft = 10.0
    @AppStorage("ppuToBow") private var ppuToBow = 120.0
    @AppStorage("ppuToPort") private var ppuToPort = 16.0

    @AppStorage("fusionUseNMEAHeading") private var useNMEAHeading = true
    @AppStorage("fusionIgnoreOwnAISHeading") private var ignoreAISHeading = false
    @AppStorage("fusionIgnoreOwnAISROT") private var ignoreAISROT = false
    @AppStorage("fusionNMEAHeadingOffset") private var hdgOffset = 0.0
    @AppStorage("fusionPosSource") private var posSource = "auto"
    @AppStorage("fusionHdgSource") private var hdgSource = "auto"
    @AppStorage("fusionRotSource") private var rotSource = "auto"

    @State private var lengthInput = 190.0
    @State private var beamInput = 32.0
    @State private var inputByTotal = true
    @State private var showSensorAdvanced = false

    var body: some View {
        let p = model.profile
        let st = model.ownStaticInfo
        NavigationStack {
            Form {
                Section("本船档案（自动识别优先）") {
                    LabeledContent("船名") { Text(st?.name ?? "等待 AIS 静态").foregroundStyle(st?.name != nil ? .primary : .secondary) }
                    if let mmsi = model.currentOwnMMSI {
                        LabeledContent("MMSI / 呼号") {
                            Text([String(mmsi), st?.callsign].compactMap { $0 }.joined(separator: " · ")).monospacedDigit()
                        }
                    }
                    if let imo = st?.imo { LabeledContent("IMO") { Text("\(imo)").monospacedDigit() } }
                    if let q = model.snapshot.gnssQuality { LabeledContent("定位质量") { Text(q).foregroundStyle(.green) } }
                    if model.isLive && model.transportKind == .tcp && !model.demoRunning {
                        Button { model.queryAISStaticNow() } label: {
                            Label("立即发送 IEC 静态查询（$ECAIQ）", systemImage: "arrow.clockwise")
                        }
                    }
                }

                Section("① 船长 × 船宽") {
                    Picker("取值", selection: $dimsModeRaw) {
                        Text("自动（AIS → 备选）").tag(FieldMode.auto.rawValue)
                        Text("锁定手填").tag(FieldMode.manual.rawValue)
                    }.pickerStyle(.segmented)

                    if let eff = p.effectiveDims, dimsModeRaw == FieldMode.auto.rawValue {
                        LabeledContent("当前有效尺寸") {
                            Text(String(format: "%.0f × %.0f m（%@）", eff.length, eff.beam, sourceLabel(p.dimsSource))).monospacedDigit()
                        }
                    } else if dimsModeRaw == FieldMode.auto.rawValue {
                        Text("实船尚未收到 AIS 尺寸且未填写备选：已安全停用真比例船体与靠泊距离计算。")
                            .font(.caption).foregroundStyle(.orange)
                    }

                    DisclosureGroup("手填备选尺寸（自动到达时不被覆盖）") {
                        Toggle("按总长 × 型宽快速填写", isOn: $inputByTotal)
                        if inputByTotal {
                            Stepper(value: $lengthInput, in: 10...500, step: 1) {
                                HStack { Text("船长 LOA"); Spacer(); Text("\(Int(lengthInput)) m").monospacedDigit() }
                            }
                            Stepper(value: $beamInput, in: 4...100, step: 1) {
                                HStack { Text("船宽 Beam"); Spacer(); Text("\(Int(beamInput)) m").monospacedDigit() }
                            }
                            Button("保存为手填备选") {
                                OwnShipDims.saveManualLengthBeam(length: lengthInput, beam: beamInput)
                            }
                        } else {
                            Stepper(value: $dimBow, in: 0...400, step: 1) { HStack { Text("距船首"); Spacer(); Text("\(Int(dimBow)) m").monospacedDigit() } }
                            Stepper(value: $dimStern, in: 0...400, step: 1) { HStack { Text("距船尾"); Spacer(); Text("\(Int(dimStern)) m").monospacedDigit() } }
                            Stepper(value: $dimPort, in: 0...100, step: 1) { HStack { Text("距左舷"); Spacer(); Text("\(Int(dimPort)) m").monospacedDigit() } }
                            Stepper(value: $dimStbd, in: 0...100, step: 1) { HStack { Text("距右舷"); Spacer(); Text("\(Int(dimStbd)) m").monospacedDigit() } }
                        }
                    }
                }

                Section("② 吃水（联动潮汐富余水深 UKC）") {
                    Picker("取值", selection: $draughtModeRaw) {
                        Text("自动（AIS → 备选）").tag(FieldMode.auto.rawValue)
                        Text("锁定手填").tag(FieldMode.manual.rawValue)
                    }.pickerStyle(.segmented)
                    if let dr = p.draught {
                        LabeledContent("当前有效吃水") {
                            Text(String(format: "%.1f m（%@）", dr, sourceLabel(p.draughtSource))).monospacedDigit()
                        }
                    }
                    Stepper(value: $ukcDraft, in: 0.5...30, step: 0.1) {
                        HStack { Text("手填备选吃水"); Spacer(); Text(String(format: "%.1f m", ukcDraft)).monospacedDigit() }
                    }
                }

                Section("③ 天线参考点（AIS 主桅 vs PPU 摆放位）") {
                    Picker("天线模式", selection: $antennaModeRaw) {
                        Text("自动跟随位置源").tag(AntennaMode.followPositionSource.rawValue)
                        Text("仅改 PPU 摆放偏移").tag(AntennaMode.manualPPUOffset.rawValue)
                    }.pickerStyle(.segmented)

                    let d = p.dims
                    LabeledContent("距 首 / 尾 / 左 / 右") {
                        Text(String(format: "%.0f / %.0f / %.0f / %.0f m（%@）", d.toBow, d.toStern, d.toPort, d.toStarboard, sourceLabel(p.antennaSource)))
                            .font(.caption.monospacedDigit())
                    }

                    if let est = model.dualAntennaEstimate, est.horizontalDistanceMeters > 15 {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(String(format: "检测到 PPU GNSS 与船载 AIS 相差 %.0f m（前 %+.0f m，右 %+.0f m）",
                                        est.horizontalDistanceMeters, est.deltaForwardMeters, est.deltaStarboardMeters))
                                .font(.caption).foregroundStyle(.orange)
                            Button("一键采纳实测 PPU 天线位置") {
                                model.adoptEstimatedPPUOffset()
                            }.buttonStyle(.bordered)
                        }
                    }

                    if antennaModeRaw == AntennaMode.manualPPUOffset.rawValue {
                        Stepper(value: $ppuToBow, in: 0...max(d.length, 400), step: 1) {
                            HStack { Text("PPU 距船首"); Spacer(); Text("\(Int(ppuToBow)) m").monospacedDigit() }
                        }
                        Stepper(value: $ppuToPort, in: 0...max(d.beam, 100), step: 1) {
                            HStack { Text("PPU 距左舷"); Spacer(); Text("\(Int(ppuToPort)) m").monospacedDigit() }
                        }
                    }
                }

                Section {
                    DisclosureGroup("④ 动态传感器策略与坏源屏蔽", isExpanded: $showSensorAdvanced) {
                        Toggle("启用 PPU 高频 NMEA 真艏向（HDT/THS）", isOn: $useNMEAHeading)
                        Toggle("屏蔽船载 AIS 坏艏向（不回退 VDO 艏向）", isOn: $ignoreAISHeading)
                        Toggle("屏蔽船载 AIS 坏 ROT（改用终端/派生）", isOn: $ignoreAISROT)

                        Picker("位置源", selection: $posSource) {
                            Text("自动（GNSS优先）").tag("auto"); Text("仅 GNSS").tag("gnss"); Text("仅 VDO").tag("ais")
                        }
                        Picker("艏向源", selection: $hdgSource) {
                            Text("自动").tag("auto"); Text("仅 NMEA").tag("nmea"); Text("仅 VDO").tag("ais")
                        }
                        Picker("ROT 源", selection: $rotSource) {
                            Text("自动").tag("auto"); Text("仅终端 ROT").tag("terminal"); Text("仅 VDO").tag("ais"); Text("卡尔曼派生").tag("derived")
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("PPU 航向安装偏置")
                                Spacer()
                                Text(String(format: "%+.1f°", hdgOffset)).monospacedDigit()
                            }
                            HStack(spacing: 8) {
                                ForEach([0.0, 90.0, -90.0, 180.0], id: \.self) { deg in
                                    Button("\(Int(deg))°") { hdgOffset = deg }.buttonStyle(.bordered).controlSize(.small)
                                }
                            }
                            Stepper(value: $hdgOffset, in: -180...180, step: 0.5) {
                                Text("微调（±0.5°）").font(.caption)
                            }
                        }
                    }
                }
            }
            .navigationTitle("本船动静态与备选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .onAppear {
                lengthInput = dimBow + dimStern
                beamInput = dimPort + dimStbd
            }
        }
    }

    private func sourceLabel(_ s: ProfileSource) -> String {
        switch s {
        case .ais: "AIS 实时"
        case .cached: "MMSI 档案"
        case .manual: "手填备选"
        case .default: "演示默认"
        }
    }
}
