import SwiftUI
import NaviCore
import S57Kit

struct ContentView: View {
    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "v\(v) (\(b))"
    }

    var body: some View {
        TabView {
            mapTab.tabItem { Label("海图", systemImage: "map") }
            SourcesView().tabItem { Label("数据源", systemImage: "antenna.radiowaves.left.and.right") }
        }
    }

    private var mapTab: some View {
        ZStack(alignment: .bottom) {
            MapShellView()
                .ignoresSafeArea()
            VStack(spacing: 6) {
                Text("领航助手 \(version)")
                    .font(.headline)
                Text(NaviCoreInfo.disclaimer)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                Text("v0.2 数据链路｜\(S57KitInfo.supportedEdition)｜MapLibre 已链接")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: 520)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
            .padding(.bottom, 56) // 避开 MapLibre 的 logo 与归属按钮（许可要求保持可见）
        }
    }
}
