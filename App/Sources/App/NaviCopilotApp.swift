import SwiftUI
@preconcurrency import MapLibre

enum NaviUserAgent {
    /// OSM 等要求稳定且可识别的 User-Agent（含版本号，不冒充浏览器）。
    static let value: String = {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return "NaviCopilot/\(v) (iOS; marine pilot aid)"
    }()
}

@main
struct NaviCopilotApp: App {
    init() {
        // 必须在创建第一个 MLNMapView 之前设置。
        let cfg = URLSessionConfiguration.default
        cfg.httpAdditionalHeaders = ["User-Agent": NaviUserAgent.value]
        cfg.protocolClasses = [TileInterceptor.self] + (cfg.protocolClasses ?? [])
        MLNNetworkConfiguration.sharedManager.sessionConfiguration = cfg
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
