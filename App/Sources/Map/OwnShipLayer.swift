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

/// 本船图层：带双层反差底衬（Casing）的 MapLibre 数据驱动图层。
/// 几何与规则全在 NaviCore（`OwnShipGraphics` + `RotSmoother` + `DisplayExtrapolator`）；这里只做坐标转换、着色与节流。
@MainActor
final class OwnShipLayer {
    private var source: MLNShapeSource?
    private var trend = TrendTracker()
    private var rotSmoother = RotSmoother()
    private var frozen: ShipKinematics?
    private var lastInfo: OwnShipDisplayInfo?
    var onInfo: ((OwnShipDisplayInfo) -> Void)?

    // MARK: 图层注册

    func install(in style: MLNStyle) {
        let own = MLNShapeSource(identifier: "own", shape: nil, options: nil)
        style.addSource(own); source = own
        trend = TrendTracker(); rotSmoother.reset(); frozen = nil; lastInfo = nil

        func line(_ id: String, predicate: String, args: [Any] = [], width: Double, dash: [Double]? = nil, round: Bool = false) -> MLNLineStyleLayer {
            let l = MLNLineStyleLayer(identifier: id, source: own)
            l.predicate = args.isEmpty ? NSPredicate(format: predicate) : NSPredicate(format: predicate, argumentArray: args)
            l.lineWidth = NSExpression(forConstantValue: width)
            if let d = dash { l.lineDashPattern = NSExpression(forConstantValue: d) }
            if round {
                l.lineCap = NSExpression(forConstantValue: "round")
                l.lineJoin = NSExpression(forConstantValue: "round")
            }
            return l
        }

        // 1. 船体与预测船体轮廓
        let hull = MLNFillStyleLayer(identifier: "own-hull", source: own)
        hull.predicate = NSPredicate(format: "kind == 'hull'")
        style.addLayer(hull)
        style.addLayer(line("own-hull-line", predicate: "kind == 'hullLine'", width: 1.6, round: true))

        let ph = line("own-predhull", predicate: "kind == 'predHull'", width: 1.5, dash: [3, 2], round: true)
        ph.lineOpacity = NSExpression(forKeyPath: "alpha")
        style.addLayer(ph)

        // 2. 泊位垂足测距虚线 + 辅助线（侧艏向线、正横线）
        style.addLayer(line("own-berth-callout", predicate: "kind == 'berthCallout'", width: 1.4, dash: [4, 3]))
        style.addLayer(line("own-side", predicate: "kind == 'side'", width: 1.0, dash: [6, 4]))
        style.addLayer(line("own-beam", predicate: "kind == 'beam'", width: 1.2, dash: [2, 2]))

        // 3. 统一底衬（Casing）：保证所有主矢量在复杂海图/卫星图上清晰可见
        style.addLayer(line("own-casing", predicate: "kind IN %@", args: [["heading", "cog", "vec", "vecLon"]], width: 4.4, round: true))

        // 4. 艏向线（恒定实线，与 COG 矢量彻底解耦）
        style.addLayer(line("own-heading", predicate: "kind == 'heading'", width: 1.8, round: true))

        // 5. 对地航迹预测矢量（按趋势区分线型，红光模式下仍可分辨左右）
        style.addLayer(line("own-cog-steady", predicate: "kind == 'cog' AND tr == 'steady'", width: 2.2, dash: [2, 2], round: true))
        style.addLayer(line("own-cog-port", predicate: "kind == 'cog' AND tr == 'port'", width: 2.4, dash: [4, 2], round: true))
        style.addLayer(line("own-cog-starboard", predicate: "kind == 'cog' AND tr == 'starboard'", width: 2.4, dash: [1.5, 2], round: true))

        // 6. 淡点趋势与刻度
        style.addLayer(line("own-trend", predicate: "kind == 'trend'", width: 2.4, dash: [0, 2.5], round: true))
        style.addLayer(line("own-tick", predicate: "kind IN %@", args: [["tick", "vtick", "pivotCross"]], width: 1.6))
        style.addLayer(line("own-tick-major", predicate: "kind == 'tickMajor'", width: 3.0))

        // 7. 助泊首/中/尾正交分量矢量 & 弯曲弧
        style.addLayer(line("own-vec-steady", predicate: "kind == 'vec' AND side == 'steady'", width: 2.6, round: true))
        style.addLayer(line("own-vec-port", predicate: "kind == 'vec' AND side == 'port'", width: 2.6, dash: [4, 2], round: true))
        style.addLayer(line("own-vec-starboard", predicate: "kind == 'vec' AND side == 'starboard'", width: 2.6, dash: [1.5, 2], round: true))
        style.addLayer(line("own-vec-lon", predicate: "kind == 'vecLon'", width: 2.6, round: true))

        // 7b. 扫海宽度（Swept Path）、试验 ROT（Trial ROT）与本船等距圈（Range Rings）
        style.addLayer(line("own-swept-port", predicate: "kind == 'sweptPort'", width: 1.8, dash: [3, 2], round: true))
        style.addLayer(line("own-swept-stbd", predicate: "kind == 'sweptStbd'", width: 1.8, dash: [3, 2], round: true))
        style.addLayer(line("own-trial-rot", predicate: "kind == 'trialRot'", width: 2.6, dash: [5, 2], round: true))
        style.addLayer(line("own-range-ring", predicate: "kind == 'rangeRing'", width: 1.1, dash: [4, 4]))

        // 8. 实心三角箭头（带底衬描边）
        style.addLayer(line("own-arrow-stroke", predicate: "kind == 'arrow'", width: 1.4, round: true))
        let arrowFill = MLNFillStyleLayer(identifier: "own-arrow-fill", source: own)
        arrowFill.predicate = NSPredicate(format: "kind == 'arrow'")
        style.addLayer(arrowFill)

        // 9. 起点圆点、旋转支点、靠泊关键点、GPS 天线点
        for (pt, r) in [("bow", 6.5), ("mid", 4.5), ("stern", 3.5)] {
            let d = MLNCircleStyleLayer(identifier: "own-vdot-\(pt)", source: own)
            d.predicate = NSPredicate(format: "kind == 'vdot' AND pt == %@", pt)
            d.circleRadius = NSExpression(forConstantValue: r)
            d.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
            style.addLayer(d)
        }
        let pv = MLNCircleStyleLayer(identifier: "own-pivot", source: own)
        pv.predicate = NSPredicate(format: "kind == 'pivot'")
        pv.circleRadius = NSExpression(forConstantValue: 8)
        pv.circleStrokeWidth = NSExpression(forConstantValue: 2)
        pv.circleOpacity = NSExpression(forConstantValue: 0)
        style.addLayer(pv)

        for a in ["ok", "caution", "danger"] {
            let k = MLNCircleStyleLayer(identifier: "own-kp-\(a)", source: own)
            k.predicate = NSPredicate(format: "kind == 'kp' AND alert == %@", a)
            k.circleRadius = NSExpression(forConstantValue: a == "danger" ? 9 : (a == "caution" ? 6.5 : 4))
            k.circleStrokeWidth = NSExpression(forConstantValue: a == "danger" ? 3 : 1.5)
            style.addLayer(k)
        }
        let dot = MLNCircleStyleLayer(identifier: "own-dot", source: own)
        dot.predicate = NSPredicate(format: "kind == 'pos'")
        dot.circleRadius = NSExpression(forConstantValue: 4.5)
        dot.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
        style.addLayer(dot)
    }

    func applyTheme(in style: MLNStyle, palette p: Palette, mode: ThemeMode = .day) {
        func L(_ id: String) -> MLNLineStyleLayer? { style.layer(withIdentifier: id) as? MLNLineStyleLayer }
        func C(_ id: String) -> MLNCircleStyleLayer? { style.layer(withIdentifier: id) as? MLNCircleStyleLayer }

        let staleGrey = mode == .night ? p.receding : UIColor(red: 0.45, green: 0.52, blue: 0.58, alpha: 1)
        let lonColor: UIColor = {
            switch mode {
            case .day: return UIColor(red: 0.12, green: 0.53, blue: 0.90, alpha: 1)
            case .dusk: return UIColor(red: 0.31, green: 0.76, blue: 0.97, alpha: 1)
            case .night: return p.ownLine
            }
        }()

        let fill = style.layer(withIdentifier: "own-hull") as? MLNFillStyleLayer
        fill?.fillColor = NSExpression(format: "TERNARY(stale == 1, %@, %@)", staleGrey, p.own)
        fill?.fillOpacity = NSExpression(forConstantValue: 0.35)
        L("own-hull-line")?.lineColor = NSExpression(format: "TERNARY(stale == 1, %@, %@)", staleGrey, p.ownLine)

        L("own-predhull")?.lineColor = NSExpression(forConstantValue: p.prediction)
        L("own-berth-callout")?.lineColor = NSExpression(forConstantValue: p.caution)
        L("own-casing")?.lineColor = NSExpression(forConstantValue: p.water.withAlphaComponent(0.9))
        L("own-arrow-stroke")?.lineColor = NSExpression(forConstantValue: p.water)

        for id in ["own-heading", "own-side", "own-beam", "own-tick", "own-tick-major", "own-cog-steady", "own-vec-steady"] {
            L(id)?.lineColor = NSExpression(forConstantValue: p.ownLine)
        }
        L("own-trend")?.lineColor = NSExpression(forConstantValue: p.ownLine)
        L("own-trend")?.lineOpacity = NSExpression(forConstantValue: 0.6)

        L("own-cog-port")?.lineColor = NSExpression(forConstantValue: p.danger)
        L("own-cog-starboard")?.lineColor = NSExpression(forConstantValue: p.safe)
        L("own-vec-port")?.lineColor = NSExpression(forConstantValue: p.danger)
        L("own-vec-starboard")?.lineColor = NSExpression(forConstantValue: p.safe)
        L("own-vec-lon")?.lineColor = NSExpression(forConstantValue: lonColor)
        L("own-swept-port")?.lineColor = NSExpression(forConstantValue: p.danger.withAlphaComponent(0.85))
        L("own-swept-stbd")?.lineColor = NSExpression(forConstantValue: p.safe.withAlphaComponent(0.85))
        L("own-trial-rot")?.lineColor = NSExpression(forConstantValue: p.caution)
        L("own-range-ring")?.lineColor = NSExpression(forConstantValue: p.ownLine.withAlphaComponent(0.45))

        if let af = style.layer(withIdentifier: "own-arrow-fill") as? MLNFillStyleLayer {
            af.fillColor = NSExpression(format: "TERNARY(side == 'port', %@, TERNARY(side == 'starboard', %@, TERNARY(tag == 'midLon', %@, %@)))",
                                        p.danger, p.safe, lonColor, p.ownLine)
        }

        for pt in ["bow", "mid", "stern"] {
            C("own-vdot-\(pt)")?.circleColor = NSExpression(forConstantValue: p.ownLine)
            C("own-vdot-\(pt)")?.circleStrokeColor = NSExpression(forConstantValue: p.water)
        }
        C("own-pivot")?.circleStrokeColor = NSExpression(forConstantValue: p.caution)
        for (a, col) in [("ok", p.safe), ("caution", p.caution), ("danger", p.danger)] {
            C("own-kp-\(a)")?.circleColor = NSExpression(forConstantValue: col)
            C("own-kp-\(a)")?.circleStrokeColor = NSExpression(forConstantValue: p.water)
        }
        let dot = C("own-dot")
        let dotStaleGrey = mode == .night ? p.receding : UIColor(red: 0.45, green: 0.52, blue: 0.58, alpha: 1)
        dot?.circleColor = NSExpression(format: "TERNARY(stale == 1, %@, %@)", dotStaleGrey, p.caution)
        dot?.circleStrokeColor = NSExpression(forConstantValue: p.water)
    }

    func clear() { source?.shape = nil }

    // MARK: 写入

    @discardableResult
    func write(_ f: MapFrame, model: ConnectionModel, berthStore: BerthStore?, prefs: OwnShipDisplayPrefs,
               tickCount: Int, map: MLNMapView) -> (lat: Double, lon: Double, heading: Double?)? {
        guard let o = f.ownMotion else {
            if let pr = f.snapshot.position {
                let pos = pr.value
                let pt = MLNPointFeature(); pt.coordinate = CLLocationCoordinate2D(latitude: pos.latitude, longitude: pos.longitude)
                // 位置过期：船点变灰并不再驱动地图跟随（审核 N-56）；仅速度过期时位置仍可信，照常跟随
                pt.attributes = ["kind": "pos", "stale": pr.fresh ? 0 : 1]
                source?.shape = pt
                publish(nil)
                return pr.fresh ? (pos.latitude, pos.longitude, nil) : nil
            }
            source?.shape = nil
            publish(nil)
            return nil
        }

        let berth = model.berthMode
        var rotOK: Double?, rotFast = false, rotAge: Double?
        if let r = f.snapshot.rot, r.fresh {
            switch r.value { case .degPerMin(let v): rotOK = v; rotAge = r.ageSeconds; case .fastTurn: rotFast = true }
        }
        let nowSec = model.now
        let rawUsableROT = OwnShipGraphics.usableROT(rotOK, ageSeconds: rotAge)
        let smoothedROT: Double? = rawUsableROT.map { rotSmoother.update(rawRotDegPerMin: $0, ageSeconds: rotAge, at: nowSec) }
        if rawUsableROT == nil { _ = rotSmoother.update(rawRotDegPerMin: nil, ageSeconds: nil, at: nowSec) }

        // 仅海图层有界平滑外推（≤ 2.5 s）
        let posAge = f.snapshot.position?.ageSeconds ?? 0
        let drawPose: (lat: Double, lon: Double, headingDeg: Double?)
        if prefs.smoothExtrapolate {
            drawPose = DisplayExtrapolator.extrapolate(lat: o.lat, lon: o.lon, sogKnots: o.sogKnots, cogDeg: o.cogDeg,
                                                       headingDeg: o.headingDeg, rotDegPerMin: smoothedROT, ageSeconds: posAge)
        } else {
            drawPose = (o.lat, o.lon, o.headingDeg)
        }

        let tr = trend.update(sogKnots: o.sogKnots, cogDeg: o.cogDeg, headingDeg: drawPose.headingDeg, rotDegPerMin: smoothedROT)
        let refresh = frozen == nil || tickCount % 10 == 0
        let mpp = map.metersPerPoint(atLatitude: drawPose.lat)
        let bounds = map.visibleCoordinateBounds
        let viewSpan = Geo.distanceMeters(bounds.sw.latitude, bounds.sw.longitude, bounds.ne.latitude, bounds.ne.longitude) * 0.5

        let g = OwnShipGraphics.make(OwnShipGraphicsInput(
            sogKnots: o.sogKnots, cogDeg: o.cogDeg, headingDeg: drawPose.headingDeg,
            rotDegPerMin: smoothedROT, rotAgeSeconds: rotAge, rotFastTurn: rotFast,
            dims: o.dims, mode: berth ? .berthing : .navigation, trend: tr, prefs: prefs,
            metersPerPoint: mpp, viewportSpanMeters: viewSpan, positionAgeSeconds: posAge,
            frozenVectorKinematics: refresh ? nil : frozen))
        if prefs.bodyVectorStyle == .curvedPaths && g.hasBodyVectors {
            if refresh { frozen = g.vectorKinematics }
        } else {
            frozen = nil
        }

        let frame = LocalFrame(lat0: drawPose.lat, lon0: drawPose.lon)
        func ll(_ v: Vec2) -> CLLocationCoordinate2D { let p = frame.toLatLon(v); return CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon) }
        var feats: [MLNShape & MLNFeature] = []
        let pt = MLNPointFeature(); pt.coordinate = CLLocationCoordinate2D(latitude: drawPose.lat, longitude: drawPose.lon); pt.attributes = ["kind": "pos"]
        feats.append(pt)

        let staleFlag = g.staleVisual ? 1 : 0
        for it in g.items {
            switch it.kind {
            case .hull, .arrow:
                var ring = it.points.map(ll)
                let poly = MLNPolygonFeature(coordinates: &ring, count: UInt(ring.count))
                if it.kind == .hull {
                    poly.attributes = ["kind": "hull", "stale": staleFlag]
                } else {
                    poly.attributes = ["kind": "arrow", "side": it.side.rawValue, "tag": it.tag ?? ""]
                }
                feats.append(poly)
            case .vdot, .pivot:
                let p = MLNPointFeature(); p.coordinate = ll(it.points[0])
                p.attributes = it.kind == .vdot ? ["kind": "vdot", "pt": it.tag ?? ""] : ["kind": "pivot"]
                feats.append(p)
            default:
                var c = it.points.map(ll)
                let l = MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
                switch it.kind {
                case .hullLine: l.attributes = ["kind": "hullLine", "stale": staleFlag]
                case .predHull: l.attributes = ["kind": "predHull", "alpha": it.alpha]
                case .cog: l.attributes = ["kind": "cog", "tr": it.side.rawValue]
                case .vec: l.attributes = ["kind": "vec", "side": it.side.rawValue]
                case .vecLon: l.attributes = ["kind": "vecLon"]
                default: l.attributes = ["kind": it.kind.rawValue]
                }
                feats.append(l)
            }
        }

        // 靠泊：关键点 + 首/尾至激活泊位线垂足测距虚线（严格使用未外推的实测融合帧）
        if berth, let bi = model.berthInput().input {
            let activeLine: BerthLine? = {
                if let mmsi = berthStore?.stsTargetMMSI {
                    // 已绑定 STS：目标过期 / 无可靠艏向时不回退到其它泊位线（审核 S1-4）
                    if case .line(let sts) = model.stsLine(mmsi: mmsi, ownLat: bi.lat, ownLon: bi.lon) { return sts }
                    return nil
                }
                return berthStore?.active(near: bi.lat, lon: bi.lon, headingDeg: bi.headingDeg)
            }()
            if let ln = activeLine, let res = Berthing.evaluate(bi, line: ln, keyPointMode: prefs.keyPointMode) {
                let berthFrame = LocalFrame(lat0: bi.lat, lon0: bi.lon)
                func bll(_ v: Vec2) -> CLLocationCoordinate2D { let p = berthFrame.toLatLon(v); return CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon) }
                for k in res.points {
                    let kp = MLNPointFeature(); kp.coordinate = bll(k.position)
                    let a = Berthing.pointAlert(k)
                    kp.attributes = ["kind": "kp", "alert": a == .danger ? "danger" : (a == .caution ? "caution" : "ok")]
                    feats.append(kp)
                    if (k.id == .bow || k.id == .stern), let foot = k.footPoint {
                        var seg = [bll(k.position), bll(foot)]
                        let cl = MLNPolylineFeature(coordinates: &seg, count: 2)
                        cl.attributes = ["kind": "berthCallout"]
                        feats.append(cl)
                    }
                }
            }
        }
        source?.shape = MLNShapeCollectionFeature(shapes: feats)
        publish(OwnShipDisplayInfo(curved: g.curved, straightReason: g.straightReason, vectorSeconds: g.vectorSeconds,
                                   hasBodyVectors: g.hasBodyVectors, berth: berth))
        return (drawPose.lat, drawPose.lon, drawPose.headingDeg)
    }

    private func publish(_ info: OwnShipDisplayInfo?) {
        guard let info, info != lastInfo else { if info == nil { lastInfo = nil }; return }
        lastInfo = info
        onInfo?(info)
    }
}
