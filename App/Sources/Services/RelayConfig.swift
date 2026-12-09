import Foundation

/// 中转服务默认地址的读取：来自 Info.plist，由构建配置注入；未注入（空串或残留的 `$(...)` 占位）一律视为未配置。
enum RelayConfig {
    static func value(_ key: String) -> String {
        let raw = (Bundle.main.object(forInfoDictionaryKey: key) as? String) ?? ""
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("$(") ? "" : t
    }
}
