import Foundation
import SQLite3

public enum MBTilesError: Error, Equatable, Sendable {
    case cannotOpen
    case notMBTiles            // 缺 tiles 表
    case vectorNotSupported    // format = pbf / mvt
}

/// 只读 MBTiles（栅格）。输入一律当不可信：只做参数化查询，缺表 / 矢量格式显式拒绝。
public final class MBTiles: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()
    public let metadata: [String: String]

    public var name: String? { metadata["name"] }
    public var format: String { (metadata["format"] ?? "png").lowercased() }
    public var attribution: String { metadata["attribution"] ?? "" }
    public var minZoom: Int { Int(metadata["minzoom"] ?? "") ?? 0 }
    public var maxZoom: Int { Int(metadata["maxzoom"] ?? "") ?? 19 }

    public init(path: String) throws {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db); throw MBTilesError.cannotOpen
        }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM tiles LIMIT 1", -1, &st, nil) == SQLITE_OK else {
            sqlite3_finalize(st); sqlite3_close(db); throw MBTilesError.notMBTiles
        }
        sqlite3_finalize(st)
        var md: [String: String] = [:]
        var ms: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT name, value FROM metadata", -1, &ms, nil) == SQLITE_OK {
            while sqlite3_step(ms) == SQLITE_ROW {
                if let k = sqlite3_column_text(ms, 0), let v = sqlite3_column_text(ms, 1) {
                    md[String(cString: k)] = String(cString: v)
                }
            }
        }
        sqlite3_finalize(ms)
        metadata = md
        if ["pbf", "mvt"].contains((md["format"] ?? "").lowercased()) { sqlite3_close(db); throw MBTilesError.vectorNotSupported }
    }

    deinit { sqlite3_close(db) }

    /// 取 XYZ 瓦片（内部换算为 MBTiles 的 TMS 行号）。
    public func tile(z: Int, x: Int, y: Int) -> Data? {
        guard z >= 0, z < 31, x >= 0, y >= 0, x < (1 << z), y < (1 << z) else { return nil }
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT tile_data FROM tiles WHERE zoom_level=?1 AND tile_column=?2 AND tile_row=?3",
                                 -1, &st, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int(st, 1, Int32(z)); sqlite3_bind_int(st, 2, Int32(x)); sqlite3_bind_int(st, 3, Int32((1 << z) - 1 - y))
        guard sqlite3_step(st) == SQLITE_ROW, let p = sqlite3_column_blob(st, 0) else { return nil }
        return Data(bytes: p, count: Int(sqlite3_column_bytes(st, 0)))
    }

    /// 按魔数判断图像类型，供 Content-Type 使用。
    public static func mimeType(of d: Data) -> String {
        if d.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if d.starts(with: [0xFF, 0xD8]) { return "image/jpeg" }
        if d.starts(with: [0x52, 0x49, 0x46, 0x46]) { return "image/webp" }
        return "application/octet-stream"
    }
}
