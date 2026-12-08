import UIKit
import S57Kit
@preconcurrency import MapLibre

/// S-52 点符号：图集 + 位置表 + 点要素查找表，均由 `scripts/gen_s52_tables.py --symbols` 从 OpenCPN `chartsymbols.xml` / `rastersymbols-*.png` 生成
/// （GPL，仅个人自用，分发前须替换，见 THIRD_PARTY_NOTICES.md）。三张图集（day / dusk / dark）布局相同，各自带对应调色板。
enum S52Symbols {
    struct Cell: Decodable { let x, y, w, h, px, py: Int }

    /// 点要素查找表；资源缺失时为 nil，App 退回圆点。
    static let lookup: S52PointLookup? = {
        guard let u = Bundle.main.url(forResource: "lookups-point", withExtension: "json", subdirectory: "S52"),
              let d = try? Data(contentsOf: u) else { return nil }
        return try? S52PointLookup(json: d)
    }()

    static let cells: [String: Cell] = {
        guard let u = Bundle.main.url(forResource: "symbols", withExtension: "json", subdirectory: "S52"),
              let d = try? Data(contentsOf: u), let m = try? JSONDecoder().decode([String: Cell].self, from: d) else { return [:] }
        return m
    }()

    private static func sheet(_ theme: ThemeMode) -> CGImage? {
        let n: String
        switch theme { case .day: n = "rastersymbols-day"; case .dusk: n = "rastersymbols-dusk"; case .night: n = "rastersymbols-dark" }
        guard let u = Bundle.main.url(forResource: n, withExtension: "png", subdirectory: "S52"),
              let img = UIImage(contentsOfFile: u.path) else { return nil }
        return img.cgImage
    }

    /// 图标显示倍率：图集按约 0.32 mm 像素制作，Retina 屏上取 2× 以接近 NOAA 在线图的相对大小。
    static let imageScale: CGFloat = 1.5

    /// 裁出一枚符号，并把画布补成「枢轴点在正中」，这样 MapLibre 默认的居中锚点就是 S-52 的枢轴点。
    static func images(for theme: ThemeMode) -> [String: UIImage] {
        guard let sheet = sheet(theme) else { return [:] }
        var out: [String: UIImage] = [:]
        out.reserveCapacity(cells.count)
        for (name, c) in cells {
            guard c.w > 0, c.h > 0, let crop = sheet.cropping(to: CGRect(x: c.x, y: c.y, width: c.w, height: c.h)) else { continue }
            let hw = max(c.px, c.w - c.px), hh = max(c.py, c.h - c.py)
            let size = CGSize(width: 2 * hw, height: 2 * hh)
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = imageScale; fmt.opaque = false; fmt.preferredRange = .standard
            let img = UIGraphicsImageRenderer(size: CGSize(width: size.width / imageScale, height: size.height / imageScale), format: fmt).image { _ in
                UIImage(cgImage: crop, scale: imageScale, orientation: .up)
                    .draw(at: CGPoint(x: CGFloat(hw - c.px) / imageScale, y: CGFloat(hh - c.py) / imageScale))
            }
            // 个别符号的枢轴超出位图（如 ARPSIX01）会渲染出 0×0 图，MapLibre 的 setImage 遇到会直接抛 C++ 异常
            guard img.size.width > 0, img.size.height > 0, img.cgImage != nil else { continue }
            out[name] = img
        }
        return out
    }

    /// 点要素的符号名与旋转角（写进 GeoJSON 的 `sym` / `symRot`）。查不到符号时返回空，调用方保留圆点兜底。
    /// 水下危险物（`CS(OBSTRN04 / WRECKS02)`）另写 `dv`（比较深度）、`iso`（孤立危险物候选）与 `hostD1`（所在水深面最大 DRVAL1），
    /// 最后与安全等深线的比较由图层谓词在渲染时完成（安全等深线可随时调整）。
    static func properties(for f: S57Feature, depthAreas: [S57Hazard.DepthArea]) -> [String: Any] {
        guard let lookup, let m = lookup.match(acronym: f.acronym, attrs: f.attrs) else { return [:] }
        var x: [String: Any] = [:]
        if let csp = m.csp, let r = S57Hazard.evaluate(acronym: f.acronym, csp: csp, attrs: f.attrs) {
            if let s = r.symbol, cells[s] != nil { x["sym"] = s }
            if let s = r.shallowSymbol, cells[s] != nil { x["symS"] = s }
            if let dv = r.depthValue { x["dv"] = dv }
            if r.isolatedCandidate, case .point(let c)? = f.geometry, let h = S57Hazard.hostDepth(at: c, in: depthAreas) {
                x["iso"] = 1; x["hostD1"] = h
            }
            return x
        }
        guard let s = m.symbol, cells[s] != nil else { return [:] }
        x["sym"] = s
        if let d = m.rotationDeg { x["symRot"] = d }
        else if let a = m.rotationAttr {
            switch f.attrs[a] { case .double(let d)?: x["symRot"] = d; case .int(let i)?: x["symRot"] = Double(i); default: break }
        }
        return x
    }
}
