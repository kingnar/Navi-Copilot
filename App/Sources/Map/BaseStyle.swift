import Foundation

/// 底图样式：本地离线（默认，船上可用）或 OpenFreeMap 在线矢量样式（需联网，岸上用）。
enum BaseStyle: String, CaseIterable, Identifiable {
    case offline, liberty, bright, positron
    var id: String { rawValue }

    var title: String {
        switch self {
        case .offline: "离线（Natural Earth）"
        case .liberty: "OpenFreeMap Liberty"
        case .bright: "OpenFreeMap Bright"
        case .positron: "OpenFreeMap Positron"
        }
    }

    /// 在线样式地址；离线为 nil（用包内 style.json）。
    var url: URL? {
        switch self {
        case .offline: nil
        default: URL(string: "https://tiles.openfreemap.org/styles/\(rawValue)")
        }
    }

    /// 许可要求的署名，常显。
    var attribution: String? {
        self == .offline ? nil : "OpenFreeMap © OpenMapTiles Data from OpenStreetMap"
    }

    static var offlineURL: URL? { Bundle.main.url(forResource: "style", withExtension: "json", subdirectory: "style") }
}
