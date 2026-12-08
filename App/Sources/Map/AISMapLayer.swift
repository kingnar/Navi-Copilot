import UIKit
import NaviCore
@preconcurrency import MapLibre

/// AIS 与 AtoN 图层控制器：渲染 AIS 船标、Type 21 实体/虚拟航标（含偏位警示）、真/相对运动矢量与选中目标短期尾迹。
@MainActor
final class AISMapLayer {
    private var aisSource: MLNShapeSource?
    private var aisVecSource: MLNShapeSource?
    private var atonSource: MLNShapeSource?
    private var trailSource: MLNShapeSource?

    func install(in style: MLNStyle) {
        let ais = MLNShapeSource(identifier: "ais", shape: nil, options: nil)
        let vec = MLNShapeSource(identifier: "ais-vec", shape: nil, options: nil)
        let aton = MLNShapeSource(identifier: "ais-aton", shape: nil, options: nil)
        let trail = MLNShapeSource(identifier: "ais-trail", shape: nil, options: nil)
        [trail, vec, ais, aton].forEach { style.addSource($0) }
        trailSource = trail; aisVecSource = vec; aisSource = ais; atonSource = aton

        let tr = MLNLineStyleLayer(identifier: "ais-trail-line", source: trail)
        tr.lineWidth = NSExpression(forConstantValue: 1.4)
        tr.lineDashPattern = NSExpression(forConstantValue: [2, 2])
        style.addLayer(tr)

        for lvl in ["danger", "caution", "safe"] {
            let vl = MLNLineStyleLayer(identifier: "ais-vec-\(lvl)", source: vec)
            vl.predicate = NSPredicate(format: "level == %@", lvl)
            vl.lineWidth = NSExpression(forConstantValue: lvl == "danger" ? 2.4 : (lvl == "caution" ? 1.6 : 1.1))
            if lvl == "caution" { vl.lineDashPattern = NSExpression(forConstantValue: [3, 2]) }
            if lvl == "safe" { vl.lineOpacity = NSExpression(forConstantValue: 0.65) }
            style.addLayer(vl)
        }

        let sym = MLNSymbolStyleLayer(identifier: "ais", source: ais)
        sym.iconImageName = NSExpression(forKeyPath: "icon")
        sym.iconRotation = NSExpression(forKeyPath: "rot")
        sym.iconRotationAlignment = NSExpression(forConstantValue: "map")
        sym.iconAllowsOverlap = NSExpression(forConstantValue: true)
        sym.iconIgnoresPlacement = NSExpression(forConstantValue: true)
        style.addLayer(sym)

        let atonSym = MLNSymbolStyleLayer(identifier: "ais-aton-sym", source: aton)
        atonSym.iconImageName = NSExpression(forKeyPath: "icon")
        atonSym.iconAllowsOverlap = NSExpression(forConstantValue: true)
        atonSym.iconIgnoresPlacement = NSExpression(forConstantValue: true)
        atonSym.text = NSExpression(forKeyPath: "label")
        atonSym.textFontSize = NSExpression(forConstantValue: 10)
        atonSym.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 1.3)))
        style.addLayer(atonSym)
    }

    func applyTheme(in style: MLNStyle, palette p: Palette) {
        for l in [RiskLevel.danger, .caution, .safe, .receding] {
            style.setImage(Self.triangle(level: l, color: p.color(l), outline: p.water), forName: "tri-\(Self.name(l))")
        }
        style.setImage(Self.unknownTriangle(color: p.ownLine, outline: p.water), forName: "tri-unknown")
        style.setImage(Self.atonIcon(virtual: false, offPos: false, color: p.safe, outline: p.water), forName: "aton-real")
        style.setImage(Self.atonIcon(virtual: true, offPos: false, color: p.caution, outline: p.water), forName: "aton-virt")
        style.setImage(Self.atonIcon(virtual: false, offPos: true, color: p.danger, outline: p.water), forName: "aton-offpos")

        (style.layer(withIdentifier: "ais-trail-line") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.caution)
        (style.layer(withIdentifier: "ais-vec-danger") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.danger)
        (style.layer(withIdentifier: "ais-vec-caution") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.caution)
        (style.layer(withIdentifier: "ais-vec-safe") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.safe)
        if let asy = style.layer(withIdentifier: "ais-aton-sym") as? MLNSymbolStyleLayer {
            asy.textColor = NSExpression(forConstantValue: p.ownLine)
            asy.textHaloColor = NSExpression(forConstantValue: p.water)
            asy.textHaloWidth = NSExpression(forConstantValue: 1.2)
        }
    }

    func write(_ f: MapFrame, atonTargets: [AISTarget], vectorMinutes: Double, relativeVectors: Bool) {
        var pts: [MLNShape & MLNFeature] = []
        var vecs: [MLNShape & MLNFeature] = []
        var trails: [MLNShape & MLNFeature] = []
        let ownM = f.ownMotion

        for r in f.rows where r.ageSeconds < 600 {
            // 未评估（本船位置过期 / 目标运动未知 / 目标位置过期）用灰色虚边「未评估」图标，绝不画成「远离」（审核 N-55/N-62）
            guard let assessment = r.assessment else {
                let fu = MLNPointFeature()
                fu.coordinate = CLLocationCoordinate2D(latitude: r.lat, longitude: r.lon)
                let rotU = r.target.headingDeg ?? (((r.target.sogKnots ?? 0) >= 1) ? r.target.cogDeg : nil) ?? 0
                fu.attributes = ["icon": "tri-unknown", "rot": rotU, "mmsi": r.target.mmsi]
                pts.append(fu)
                continue
            }
            let lvl = assessment.level
            let f1 = MLNPointFeature()
            f1.coordinate = CLLocationCoordinate2D(latitude: r.lat, longitude: r.lon)
            let rot = r.target.headingDeg ?? (((r.target.sogKnots ?? 0) >= 1) ? r.target.cogDeg : nil) ?? 0
            f1.attributes = ["icon": "tri-\(Self.name(lvl))", "rot": rot, "mmsi": r.target.mmsi]
            pts.append(f1)

            if lvl >= .safe, let sog = r.target.sogKnots, sog >= 0.5, let cog = r.target.cogDeg {
                let horizon = max(60.0, vectorMinutes * 60)
                let fr = LocalFrame(lat0: r.lat, lon0: r.lon)
                var vE = sog * Units.mpsPerKnot * sin(cog * .pi / 180)
                var vN = sog * Units.mpsPerKnot * cos(cog * .pi / 180)
                if relativeVectors, let own = ownM {
                    let oE = own.sogKnots * Units.mpsPerKnot * sin(own.cogDeg * .pi / 180)
                    let oN = own.sogKnots * Units.mpsPerKnot * cos(own.cogDeg * .pi / 180)
                    vE -= oE; vN -= oN
                }
                let end = fr.toLatLon(Vec2(vE * horizon, vN * horizon))
                var c = [CLLocationCoordinate2D(latitude: r.lat, longitude: r.lon), CLLocationCoordinate2D(latitude: end.lat, longitude: end.lon)]
                let l = MLNPolylineFeature(coordinates: &c, count: 2)
                l.attributes = ["level": Self.name(lvl)]
                vecs.append(l)
            }
            if lvl >= .caution, r.target.trail.count >= 2 {
                var tc = r.target.trail.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                trails.append(MLNPolylineFeature(coordinates: &tc, count: UInt(tc.count)))
            }
        }

        var atonFeats: [MLNShape & MLNFeature] = []
        for a in atonTargets {
            guard let la = a.lat, let lo = a.lon else { continue }
            let pf = MLNPointFeature()
            pf.coordinate = CLLocationCoordinate2D(latitude: la, longitude: lo)
            let icon = a.offPosition ? "aton-offpos" : (a.virtualAton ? "aton-virt" : "aton-real")
            let prefix = a.virtualAton ? "[虚拟] " : ""
            pf.attributes = ["icon": icon, "label": prefix + (a.name ?? "\(a.mmsi)")]
            atonFeats.append(pf)
        }

        aisSource?.shape = MLNShapeCollectionFeature(shapes: pts)
        aisVecSource?.shape = MLNShapeCollectionFeature(shapes: vecs)
        trailSource?.shape = trails.isEmpty ? nil : MLNShapeCollectionFeature(shapes: trails)
        atonSource?.shape = atonFeats.isEmpty ? nil : MLNShapeCollectionFeature(shapes: atonFeats)
    }

    nonisolated static func name(_ l: RiskLevel) -> String {
        switch l { case .danger: "danger"; case .caution: "caution"; case .safe: "safe"; case .receding: "receding" }
    }

    static func atonIcon(virtual: Bool, offPos: Bool, color: UIColor, outline: UIColor) -> UIImage {
        let size = CGSize(width: 28, height: 28)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 14, y: 3))
            p.addLine(to: CGPoint(x: 24, y: 14))
            p.addLine(to: CGPoint(x: 14, y: 25))
            p.addLine(to: CGPoint(x: 4, y: 14))
            p.close()
            outline.setStroke(); p.lineWidth = 4; p.stroke()
            color.setStroke(); p.lineWidth = 2
            if virtual { p.setLineDash([3, 3], count: 2, phase: 0) }
            p.stroke()
            if offPos {
                let dot = UIBezierPath(ovalIn: CGRect(x: 11, y: 11, width: 6, height: 6))
                color.setFill(); dot.fill()
            }
        }
    }

    /// 「未评估」图标：虚线空心三角 + 问号点，灰色，与「远离」（实线空心）区分。
    static func unknownTriangle(color: UIColor, outline: UIColor) -> UIImage {
        let size = CGSize(width: 40, height: 40)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let c = CGPoint(x: 20, y: 20)
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + (x - 9) * 0.85, y: c.y + (y - 11) * 0.85) }
            let path = UIBezierPath()
            path.move(to: pt(9, 1)); path.addLine(to: pt(17, 21)); path.addLine(to: pt(9, 16.5)); path.addLine(to: pt(1, 21)); path.close()
            outline.setStroke(); path.lineWidth = 4; path.stroke()
            color.withAlphaComponent(0.7).setStroke(); path.lineWidth = 2; path.setLineDash([3, 3], count: 2, phase: 0); path.stroke()
            let dot = UIBezierPath(ovalIn: CGRect(x: c.x - 2, y: c.y - 1, width: 4, height: 4))
            color.withAlphaComponent(0.7).setFill(); dot.fill()
        }
    }

    /// AIS 目标图标：形状随风险级别变化，不单靠颜色（红光单色下仍可分辨）。
    static func triangle(level: RiskLevel, color: UIColor, outline: UIColor) -> UIImage {
        let size = CGSize(width: 40, height: 40)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let c = CGPoint(x: 20, y: 20)
            let k: CGFloat = level == .receding ? 0.85 : 1.0
            func tri() -> UIBezierPath {
                let path = UIBezierPath()
                func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + (x - 9) * k, y: c.y + (y - 11) * k) }
                path.move(to: pt(9, 1)); path.addLine(to: pt(17, 21)); path.addLine(to: pt(9, 16.5)); path.addLine(to: pt(1, 21)); path.close()
                return path
            }
            switch level {
            case .danger, .caution:
                let ring = UIBezierPath(arcCenter: c, radius: 17, startAngle: 0, endAngle: .pi * 2, clockwise: true)
                outline.setStroke(); ring.lineWidth = level == .danger ? 6 : 5; ring.stroke()
                color.setStroke(); ring.lineWidth = level == .danger ? 3.5 : 2.5
                if level == .caution { ring.setLineDash([5, 4], count: 2, phase: 0) }
                ring.stroke()
                let t = tri(); color.setFill(); t.fill(); outline.setStroke(); t.lineWidth = 1; t.stroke()
            case .safe:
                let t = tri(); color.setFill(); t.fill(); outline.setStroke(); t.lineWidth = 1; t.stroke()
            case .receding:
                let t = tri(); outline.setStroke(); t.lineWidth = 4; t.stroke(); color.setStroke(); t.lineWidth = 2; t.stroke()
            }
        }
    }
}
