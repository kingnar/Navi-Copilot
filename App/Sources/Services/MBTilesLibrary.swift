import Foundation
import NaviCore

/// 导入的 MBTiles 文件库（Application Support/MBTiles）。图层 URL 形如 `mbtiles://<文件名>`。
enum MBTilesLibrary {
    static let scheme = "mbtiles://"
    private static var dir: URL {
        let d = URL.applicationSupportDirectory.appending(path: "MBTiles", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func open(_ template: String) throws -> MBTiles {
        let name = String(template.dropFirst(scheme.count))
        guard !name.contains("/"), !name.contains("..") else { throw MBTilesError.cannotOpen }
        return try MBTiles(path: dir.appending(path: name).path)
    }

    static func deleteFile(_ template: String) {
        let name = String(template.dropFirst(scheme.count))
        guard !name.contains("/"), !name.contains("..") else { return }
        try? FileManager.default.removeItem(at: dir.appending(path: name))
    }

    /// 先复制再校验；校验失败就删除副本。
    static func importFile(_ src: URL) throws -> TileSourceSpec {
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        let file = UUID().uuidString + ".mbtiles"
        let dst = dir.appending(path: file)
        try FileManager.default.copyItem(at: src, to: dst)
        do {
            let mb = try MBTiles(path: dst.path)
            return TileSourceSpec(id: "mbt-" + file.prefix(8), name: mb.name ?? src.deletingPathExtension().lastPathComponent,
                                  urlTemplate: scheme + file, minZoom: mb.minZoom, maxZoom: mb.maxZoom,
                                  attribution: mb.attribution)
        } catch { try? FileManager.default.removeItem(at: dst); throw error }
    }
}
