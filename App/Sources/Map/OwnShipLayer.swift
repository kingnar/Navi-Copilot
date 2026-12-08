import UIKit
import NaviCore
@preconcurrency import MapLibre

/// 本船图层的显示状态摘要（供界面图例使用；仅在变化时回调，不以 10 Hz 触发 SwiftUI）。
struct OwnShipDisplayInfo: Equatable {
    var curved: Bool
    var straightReason: StraightReason?
    var vectorSeconds: Double
    var hasBodyVectors: Bool
    var berth: Bool
}

/// 本船图层：注册 MapLibre 图层与配色，把 NaviCore 的 `OwnShipGraphics`（ENU 米）转换成地图要素。
/// 几何与规则全在 NaviCore（可单测）；这里只做坐标转换、着色与节流。
@MainActor
final class OwnShipLayer {
    private var source: MLNShapeSource?
    private var trend = TrendTracker()
    /// 首中尾弧线的冻结运动学：每 1 s 刷新一次，防 10 Hz 艏向抖动让弧线跳动；起点每帧跟随船体。
    private var frozen: ShipKinematics?
    private var lastInfo: OwnShipDisplayInfo?
    var onInfo: ((OwnShipDisplayInfo) -> Void)?

    // MARK: 图层注册

    func install(in style: MLNStyle) {
        let own = MLNShapeSource(identifier: "own", shape: nil, options: nil)
        style.addSource(own); source = own
        trend = TrendTracker(); frozen = nil; lastInfo = nil

        func line(_ id: String, _ kind: String, width: Double, extra: String = "", dash: [Double]? = nil, round: Bool = false) -> MLNLineStyleLayer {
            let l = MLNLineStyleLayer(identifier: id, source: own)
            l.predicate = NSPredicate(format: "kind == %@" + extra, kind)
            l.lineWidth = NSExpression(forConstantValue: width)
            if let d = dash { l.lineDashPattern = NSExpression(forConstantValue: d) }
            if round { l.lineCap = NSExpression(forConstantValue: "round") }
            return l
        }
        let hull = MLNFillStyleLayer(identifier: "own-hull", source: own)
        hull.predicate = NSPredicate(format: "kind == 'hull'")
        style.addLayer(hull)
        style.addLayer(line("own-hull-line", "hull", width: 1.5))
        // 侧艏向线与横线：细虚线，画在艏向 / 航迹线之下
        style.addLayer(line("own-side", "side", width: 1.0, dash: [6, 4]))
        style.addLayer(line("own-beam", "beam", width: 1.2, dash: [2, 2]))
        // 艏向线 / 航迹矢量按趋势（平稳 / 左 / 右）× 强弱分层着色；线型随趋势变化，红光单色下仍可分辨左右
        for kind in ["heading", "cog"] {
            for tr in ["steady", "port", "starboard"] {
                for st in [0, 1] {
                    let l = MLNLineStyleLayer(identifier: "own-\(kind)-\(tr)-\(st)", source: own)
                    l.predicate = NSPredicate(format: "kind == %@ AND tr == %@ AND st == %d", kind, tr, st)
                    l.lineWidth = NSExpression(forConstantValue: (kind == "heading" ? 2.0 : 1.8) * (st == 1 ? 1.7 : 1.0))
                    switch tr {
                    case "port": l.lineDashPattern = NSExpression(forConstantValue: [4, 2])
                    case "starboard": l.lineDashPattern = NSExpression(forConstantValue: [1, 2])
                    default: if kind == "cog" { l.lineDashPattern = NSExpression(forConstantValue: [2, 2]) }
                    }
                    style.addLayer(l)
                }
            }
        }
        // 弯曲矢量之后的淡点趋势、时间刻度（粗刻度 = 每 6 min）
        let trendL = line("own-trend", "trend", width: 2.4, dash: [0, 2.5], round: true)
        style.addLayer(trendL)
        style.addLayer(line("own-tick", "tick", width: 1.6))
        style.addLayer(line("own-tick-major", "tickMajor", width: 3.2))
        let ph = MLNLineStyleLayer(identifier: "own-predhull", source: own)
        ph.predicate = NSPredicate(format: "kind == 'predhull'")
        ph.lineWidth = NSExpression(forConstantValue: 1.5)
        ph.lineDashPattern = NSExpression(forConstantValue: [3, 2])
        style.addLayer(ph)
        // 助泊首 / 中 / 尾预测弧线（左红右绿；左 = 短划线，右 = 点线，无横移 = 实线）
        for side in ["steady", "port", "starboard"] {
            let l = MLNLineStyleLayer(identifier: "own-vec-\(side)", source: own)
            l.predicate = NSPredicate(format: "kind == 'vec' AND side == %@", side)
            l.lineWidth = NSExpression(forConstantValue: 3.0)
            if side == "port" { l.lineDashPattern = NSExpression(forConstantValue: [4, 2]) }
            if side == "starboard" { l.lineDashPattern = NSExpression(forConstantValue: [1, 2]) }
            style.addLayer(l)
        }
        style.addLayer(line("own-vtick", "vtick", width: 2.0))
        for (pt, r) in [("bow", 7.0), ("mid", 5.0), ("stern", 3.0)] {   // 首 > 中 > 尾，圆点由大到小
            let d = MLNCircleStyleLayer(identifier: "own-vdot-\(pt)", source: own)
            d.predicate = NSPredicate(format: "kind == 'vdot' AND pt == %@", pt)
            d.circleRadius = NSExpression(forConstantValue: r)
            d.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
            style.addLayer(d)
        }
        style.addLayer(line("own-pivot-x", "pivotCross", width: 2.0))
        let pv = MLNCircleStyleLayer(identifier: "own-pivot", source: own)
        pv.predicate = NSPredicate(format: "kind == 'pivot'")
        pv.circleRadius = NSExpression(forConstantValue: 8)
        pv.circleStrokeWidth = NSExpression(forConstantValue: 2)
        pv.circleOpacity = NSExpression(forConstantValue: 0)
        style.addLayer(pv)
        for a in ["ok", "caution", "danger"] {
            let k = MLNCircleStyleLayer(identifier: "own-kp-\(a)", source: own)
            k.predicate = NSPredicate(format: "kind == 'kp' AND alert == %@", a)
            k.circleRadius = NSExpression(forConstantValue: a == "danger" ? 9 : (a == "caution" ? 6.5 : 4))   // 大小也区分级别
            k.circleStrokeWidth = NSExpression(forConstantValue: a == "danger" ? 3 : 1.5)
            style.addLayer(k)
        }
        let dot = MLNCircleStyleLayer(identifier: "own-dot", source: own)
        dot.predicate = NSPredicate(format: "kind == 'pos'")
        dot.circleRadius = NSExpression(forConstantValue: 5)
        dot.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
        style.addLayer(dot)
    }

    func applyTheme(in style: MLNStyle, palette p: Palette) {
        func L(_ id: String) -> MLNLineStyleLayer? { style.layer(withIdentifier: id) as? MLNLineStyleLayer }
        func C(_ id: String) -> MLNCircleStyleLayer? { style.layer(withIdentifier: id) as? MLNCircleStyleLayer }
        let fill = style.layer(withIdentifier: "own-hull") as? MLNFillStyleLayer
        fill?.fillColor = NSExpression(forConstantValue: p.own); fill?.fillOpacity = NSExpression(forConstantValue: 0.35)
        L("own-hull-line")?.lineColor = NSExpression(forConstantValue: p.ownLine)
        for id in ["own-side", "own-beam", "own-tick", "own-tick-major", "own-vtick"] { L(id)?.lineColor = NSExpression(forConstantValue: p.ownLine) }
        L("own-trend")?.lineColor = NSExpression(forConstantValue: p.ownLine); L("own-trend")?.lineOpacity = NSExpression(forConstantValue: 0.6)
        for kind in ["heading", "cog"] {
            for (tr, col) in [("steady", p.ownLine), ("port", p.danger), ("starboard", p.safe)] {
                for st in [0, 1] { L("own-\(kind)-\(tr)-\(st)")?.lineColor = NSExpression(forConstantValue: col) }
            }
        }
        for (side, col) in [("steady", p.ownLine), ("port", p.danger), ("starboard", p.safe)] { L("own-vec-\(side)")?.lineColor = NSExpression(forConstantValue: col) }
        for pt in ["bow", "mid", "stern"] {
            C("own-vdot-\(pt)")?.circleColor = NSExpression(forConstantValue: p.ownLine); C("own-vdot-\(pt)")?.circleStrokeColor = NSExpression(forConstantValue: p.water)
        }
        L("own-pivot-x")?.lineColor = NSExpression(forConstantValue: p.caution)
        C("own-pivot")?.circleStrokeColor = NSExpression(forConstantValue: p.caution)
        L("own-predhull")?.lineColor = NSExpression(forConstantValue: p.prediction)
        for (a, col) in [("ok", p.safe), ("caution", p.caution), ("danger", p.danger)] {
            C("own-kp-\(a)")?.circleColor = NSExpression(forConstantValue: col); C("own-kp-\(a)")?.circleStrokeColor = NSExpression(forConstantValue: p.water)
        }
        let dot = C("own-dot")
        dot?.circleColor = NSExpression(forConstantValue: p.own); dot?.circleStrokeColor = NSExpression(forConstantValue: p.water)
    }

    func clear() { source?.shape = nil }

    // MARK: 写入

    /// 返回供「跟随」使用的位置与艏向（艏向过期 / 未知为 nil）。
    @discardableResult
    func write(_ f: MapFrame, model: ConnectionModel, berthStore: BerthStore?, prefs: OwnShipDisplayPrefs,
               tickCount: Int, map: MLNMapView) -> (lat: Double, lon: Double, heading: Double?)? {
        guard let o = f.ownMotion else {
            // 位置或速度过期：只画最后已知位置点，不画矢量
            if let pos = f.snapshot.position?.value {
                let pt = MLNPointFeature(); pt.coordinate = CLLocationCoordinate2D(latitude: pos.latitude, longitude: pos.longitude)
                pt.attributes = ["kind": "pos"]
                source?.shape = pt
                publish(nil)
                return (pos.latitude, pos.longitude, nil)
            }
            source?.shape = nil
            publish(nil)
            return nil
        }
        // 艏向只用新鲜值（FMEA #1）：mapFrame 已把过期艏向置 nil，这里不再回头取 snapshot.heading
        let hdg = o.headingDeg
        let berth = model.berthMode
        var rotOK: Double?, rotFast = false, rotAge: Double?
        if let r = f.snapshot.rot, r.fresh {
            switch r.value { case .degPerMin(let v): rotOK = v; rotAge = r.ageSeconds; case .fastTurn: rotFast = true }
        }
        let gated = OwnShipGraphics.usableROT(rotOK, ageSeconds: rotAge)
        let tr = trend.update(sogKnots: o.sogKnots, cogDeg: o.cogDeg, headingDeg: hdg, rotDegPerMin: gated)
        let refresh = frozen == nil || tickCount % 10 == 0
        let mpp = map.metersPerPoint(atLatitude: o.lat)
        let g = OwnShipGraphics.make(OwnShipGraphicsInput(
            sogKnots: o.sogKnots, cogDeg: o.cogDeg, headingDeg: hdg, rotDegPerMin: rotOK, rotAgeSeconds: rotAge, rotFastTurn: rotFast,
            dims: o.dims, mode: berth ? .berthing : .navigation, trend: tr, prefs: prefs, metersPerPoint: mpp,
            frozenVectorKinematics: refresh ? nil : frozen))
        if g.hasBodyVectors { if refresh { frozen = g.vectorKinematics } } else { frozen = nil }

        let frame = LocalFrame(lat0: o.lat, lon0: o.lon)
        func ll(_ v: Vec2) -> CLLocationCoordinate2D { let p = frame.toLatLon(v); return CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon) }
        var feats: [MLNShape & MLNFeature] = []
        let pt = MLNPointFeature(); pt.coordinate = CLLocationCoordinate2D(latitude: o.lat, longitude: o.lon); pt.attributes = ["kind": "pos"]
        feats.append(pt)
        for it in g.items {
            switch it.kind {
            case .hull:
                var ring = it.points.map(ll)
                let poly = MLNPolygonFeature(coordinates: &ring, count: UInt(ring.count)); poly.attributes = ["kind": "hull"]
                feats.append(poly)                              // 面要素同时被 line 图层描边（AGENTS §7）
            case .vdot, .pivot:
                let p = MLNPointFeature(); p.coordinate = ll(it.points[0])
                p.attributes = it.kind == .vdot ? ["kind": "vdot", "pt": it.tag ?? ""] : ["kind": "pivot"]
                feats.append(p)
            default:
                var c = it.points.map(ll)
                let l = MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
                switch it.kind {
                case .heading, .cog: l.attributes = ["kind": it.kind.rawValue, "tr": it.side.rawValue, "st": it.strong ? 1 : 0]
                case .vec: l.attributes = ["kind": "vec", "side": it.side.rawValue]
                default: l.attributes = ["kind": it.kind.rawValue]
                }
                feats.append(l)
            }
        }
        // 靠泊：关键点 + 60 s 预测轮廓
        if berth, let bi = model.berthInput().input, let ln = berthStore?.active(near: bi.lat, lon: bi.lon), let res = Berthing.evaluate(bi, line: ln) {
            for k in res.points {
                let kp = MLNPointFeature(); kp.coordinate = ll(k.position)
                let a = Berthing.pointAlert(k)
                kp.attributes = ["kind": "kp", "alert": a == .danger ? "danger" : (a == .caution ? "caution" : "ok")]
                feats.append(kp)
            }
            if res.degradation != .fastTurn, bi.sogKnots >= 0.05 || abs(gated ?? 0) >= 2 {
                var ring = Berthing.predictHull(bi, after: 60).map(ll); ring.append(ring[0])
                let pl = MLNPolylineFeature(coordinates: &ring, count: UInt(ring.count)); pl.attributes = ["kind": "predhull"]
                feats.append(pl)
            }
        }
        source?.shape = MLNShapeCollectionFeature(shapes: feats)
        publish(OwnShipDisplayInfo(curved: g.curved, straightReason: g.straightReason, vectorSeconds: g.vectorSeconds,
                                   hasBodyVectors: g.hasBodyVectors, berth: berth))
        return (o.lat, o.lon, hdg)
    }

    private func publish(_ info: OwnShipDisplayInfo?) {
        guard let info, info != lastInfo else { if info == nil { lastInfo = nil }; return }
        lastInfo = info
        onInfo?(info)
    }
}
