import SwiftUI
import NaviCore
import S57Kit

/// 关于 / 免责声明 / 第三方许可。
struct AboutView: View {
    let version: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("领航助手 \(version)") {
                    Text(NaviCoreInfo.disclaimer)
                    Text("非型式认可设备，不替代 ECDIS、雷达与正规瞭望，不得作为唯一导航依据。App 在后台不监视：切到后台一段时间后会断开数据源，回到前台自动重连。")
                        .font(.footnote)
                }
                Section("精度与适用边界") {
                    Label("靠泊精度取决于 ROT / 艏向来源。仅有 AIS 的艏向时标「AIS 级」；告警阈值与精度等级尚未经实船标定。", systemImage: "exclamationmark.triangle")
                    Label("泊位线若来自卫星影像，影像存在配准偏差，须用已知点或靠妥后的实测距离校核。", systemImage: "ruler")
                    Label("S-57 显示为简化 S-52 风格；\(S57KitInfo.supportedEdition)；不应用 .001+ 更新文件；未更新图幅不得用于净空计算。", systemImage: "map")
                    Label("潮汐为 37 港 10 分潮调和预报，不含气象增减水，拟合误差最大约 0.2 m。", systemImage: "water.waves")
                    Label("预测轨迹按当前运动恒定外推，不含水流与操纵。", systemImage: "location.north.line")
                }
                Section("数据与许可") {
                    Text("OpenCPN 的 S-52 数据（符号图集、查找表、颜色表，GPL v2 或更高版本）· MapLibre Native（BSD-2）· Natural Earth（公有领域）· Noto Sans 字形（SIL OFL 1.1）· GDAL S-57 码表（MIT）· NOAA ENC 样例（美国政府公有领域）· 天气数据：Open-Meteo.com（CC BY 4.0）、E.U. Copernicus Marine Service（浪 / 海流，经自建中转）· Open Waters 海图样式（Seamap CC BY 4.0 / Seascape ODbL，不得用于航行）· OpenStreetMap / OpenFreeMap 等在线源按各自条款署名并常显。完整清单见仓库 THIRD_PARTY_NOTICES.md。")
                        .font(.footnote)
                }
                Section("版权与开源许可") {
                    Text("© 2026 jamieyeoh。本软件是自由软件，按 GNU 通用公共许可证第 3 版（GPL v3）发布；不附带任何担保。")
                    Text("海图表达层使用 OpenCPN 项目的 S-52 数据（GPL v2 或更高版本），因此整个 App 以 GPL v3 分发。你有权获取对应的完整源码：https://github.com/kingnar/Navi-Copilot（也可向开发者索取）。第三方组件与数据版权归各自权利人所有。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let u = URL(string: "https://github.com/kingnar/Navi-Copilot") { Link("源码仓库（GitHub）", destination: u) }
                    NavigationLink("GPL v3 许可证全文") { LicenseTextView() }
                }
                Section("隐私") {
                    Text("不收集、不上传个人数据，无账号、无统计。位置与 MMSI 只存在本机；记录文件含船位与 MMSI，分享前请自行确认。密钥只存 Keychain。开启天气图层时，只会把地图视野内的格点经纬度与预报时刻发给 Open-Meteo 与（浪 / 海流）自建中转服务器；视野跟随本船时这些格点会靠近本船位置，但不发送船名或 MMSI。使用在线底图时，所看区域的瓦片坐标（跟随本船时即船位附近）与本机 IP / App 标识会发给对应瓦片服务；官方潮汐会把港口与日期发给自建中转及国家海洋信息中心。离线底图不联网。")
                        .font(.footnote)
                }
            }
            .navigationTitle("关于")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}

/// GPL v3 全文（随包 `LICENSE` 资源）。
struct LicenseTextView: View {
    private let text: String = {
        guard let url = Bundle.main.url(forResource: "LICENSE", withExtension: nil),
              let s = try? String(contentsOf: url, encoding: .utf8) else {
            return "许可证文件缺失。全文见 https://www.gnu.org/licenses/gpl-3.0.txt"
        }
        return s
    }()

    var body: some View {
        // 原文按 80 列硬折行：横向可滚、不再二次折行，保持排版。
        ScrollView([.vertical, .horizontal]) {
            Text(text)
                .font(.system(size: 10, design: .monospaced))
                .fixedSize(horizontal: true, vertical: false)
                .padding()
        }
        .navigationTitle("GPL v3")
        .navigationBarTitleDisplayMode(.inline)
    }
}
