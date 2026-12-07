import Foundation

/// 底图样式：本地离线（默认，船上可用）或在线矢量样式（OpenFreeMap、Open Waters；需联网，岸上用）。
enum BaseStyle: String, CaseIterable, Identifiable {
    case offline, liberty, bright, positron, seamap, seascape
    var id: String { rawValue }

    var title: String {
        switch self {
        case .offline: "离线（Natural Earth）"
        case .liberty: "OpenFreeMap Liberty"
        case .bright: "OpenFreeMap Bright"
        case .positron: "OpenFreeMap Positron"
        case .seamap: "Open Waters Seamap（陆地 + 海标）"
        case .seascape: "Open Waters Seascape（水深）"
        }
    }

    /// 在线样式地址；离线为 nil（用包内 style.json）。
    var url: URL? {
        switch self {
        case .offline: nil
        case .seamap: URL(string: "https://tiles.openwaters.io/seamap/style.json")
        case .seascape: URL(string: "https://tiles.openwaters.io/seascape/style.json")
        default: URL(string: "https://tiles.openfreemap.org/styles/\(rawValue)")
        }
    }

    /// 许可要求的署名，常显。
    var attribution: String? {
        switch self {
        case .offline: nil
        case .seamap: "© Open Waters: Seamap（CC BY 4.0）｜© OpenStreetMap contributors｜不得用于航行"
        case .seascape: "© Open Waters: Seascape（ODbL）｜© OpenStreetMap contributors｜水深未归算基准面，不得用于航行"
        default: "OpenFreeMap © OpenMapTiles Data from OpenStreetMap"
        }
    }

    /// 来源明示「不得用于航行」的样式：设置页须同时提示。
    var notForNavigation: Bool { self == .seamap || self == .seascape }

    static var offlineURL: URL? { Bundle.main.url(forResource: "style", withExtension: "json", subdirectory: "style") }
}
