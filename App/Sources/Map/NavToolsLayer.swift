import UIKit
import NaviCore
@preconcurrency import MapLibre

/// 导航与靠泊辅助叠加图层：泊位线（SIDE/END/Centerline/STS）、航线与 WOL 转向线、EBL/VRM 测距线、锚泊圈。
@MainActor
final class NavToolsLayer {
    private var routeSource: MLNShapeSource?
    private var berthSource: MLNShapeSource?
    private var toolsSource: MLNShapeSource?
    private var routeRev = -1
    private var berthRev = -1

    func install(in style: MLNStyle) {
        routeRev = -1; berthRev = -1
        let route = MLNShapeSource(identifier: "route", shape: nil, options: nil)
        style.addSource(route); routeSource = route
        let rl = MLNLineStyleLayer(identifier: "route-line", source: route)
        rl.predicate = NSPredicate(format: "kind == 'line'")
        rl.lineWidth = NSExpression(forConstantValue: 2.5)
        rl.lineDashPattern = NSExpression(forConstantValue: [2, 1])
        style.addLayer(rl)
        let wol = MLNLineStyleLayer(identifier: "route-wol", source: route)
        wol.predicate = NSPredicate(format: "kind == 'wol'")
        wol.lineWidth = NSExpression(forConstantValue: 2.2)
        style.addLayer(wol)
        let wolLbl = MLNSymbolStyleLayer(identifier: "route-wol-lbl", source: route)
        wolLbl.predicate = NSPredicate(format: "kind == 'wolLbl'")
        wolLbl.text = NSExpression(forConstantValue: "WO")
        wolLbl.textFontSize = NSExpression(forConstantValue: 10)
        wolLbl.textAllowsOverlap = NSExpression(forConstantValue: true)
        style.addLayer(wolLbl)
        let rp = MLNCircleStyleLayer(identifier: "route-wp", source: route)
        rp.predicate = NSPredicate(format: "kind == 'wp'")
        rp.circleRadius = NSExpression(forConstantValue: 4)
        rp.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
        style.addLayer(rp)

        let berth = MLNShapeSource(identifier: "berth", shape: nil, options: nil)
        style.addSource(berth); berthSource = berth
        let bl = MLNLineStyleLayer(identifier: "berth-line", source: berth)
        bl.predicate = NSPredicate(format: "kind != 'draftpt' AND kind != 'sts'")
        bl.lineWidth = NSExpression(forConstantValue: 3)
        style.addLayer(bl)
        let sts = MLNLineStyleLayer(identifier: "berth-sts", source: berth)
        sts.predicate = NSPredicate(format: "kind == 'sts'")
        sts.lineWidth = NSExpression(forConstantValue: 2.8)
        sts.lineDashPattern = NSExpression(forConstantValue: [4, 2])
        style.addLayer(sts)
        let bp = MLNCircleStyleLayer(identifier: "berth-draft", source: berth)
        bp.predicate = NSPredicate(format: "kind == 'draftpt'")
        bp.circleRadius = NSExpression(forConstantValue: 6)
        bp.circleStrokeWidth = NSExpression(forConstantValue: 2)
        style.addLayer(bp)

        let tools = MLNShapeSource(identifier: "nav-tools", shape: nil, options: nil)
        style.addSource(tools); toolsSource = tools
        let ebl = MLNLineStyleLayer(identifier: "tools-ebl", source: tools)
        ebl.predicate = NSPredicate(format: "kind == 'ebl'")
        ebl.lineWidth = NSExpression(forConstantValue: 1.8)
        ebl.lineDashPattern = NSExpression(forConstantValue: [4, 3])
        style.addLayer(ebl)
        let ancScope = MLNLineStyleLayer(identifier: "tools-anchor-scope", source: tools)
        ancScope.predicate = NSPredicate(format: "kind == 'anchorScope'")
        ancScope.lineWidth = NSExpression(forConstantValue: 1.4)
        ancScope.lineDashPattern = NSExpression(forConstantValue: [2, 2])
        style.addLayer(ancScope)
        let ancAlarm = MLNLineStyleLayer(identifier: "tools-anchor-alarm", source: tools)
        ancAlarm.predicate = NSPredicate(format: "kind == 'anchorAlarm'")
        ancAlarm.lineWidth = NSExpression(forConstantValue: 2.0)
        ancAlarm.lineDashPattern = NSExpression(forConstantValue: [5, 3])
        style.addLayer(ancAlarm)
        let lbl = MLNSymbolStyleLayer(identifier: "tools-lbl", source: tools)
        lbl.predicate = NSPredicate(format: "kind == 'lbl'")
        lbl.text = NSExpression(forKeyPath: "text")
        lbl.textFontSize = NSExpression(forConstantValue: 11)
        lbl.textAllowsOverlap = NSExpression(forConstantValue: true)
        style.addLayer(lbl)
    }

    func applyTheme(in style: MLNStyle, palette p: Palette) {
        let routeColor = p.own
        (style.layer(withIdentifier: "route-line") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: routeColor)
        (style.layer(withIdentifier: "route-wol") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.caution)
        (style.layer(withIdentifier: "route-wol-lbl") as? MLNSymbolStyleLayer)?.textColor = NSExpression(forConstantValue: p.caution)
        (style.layer(withIdentifier: "route-wp") as? MLNCircleStyleLayer)?.circleColor = NSExpression(forConstantValue: routeColor)
        (style.layer(withIdentifier: "route-wp") as? MLNCircleStyleLayer)?.circleStrokeColor = NSExpression(forConstantValue: p.water)
        (style.layer(withIdentifier: "berth-line") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.caution)
        (style.layer(withIdentifier: "berth-sts") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.danger)
        (style.layer(withIdentifier: "berth-draft") as? MLNCircleStyleLayer)?.circleColor = NSExpression(forConstantValue: p.caution)
        (style.layer(withIdentifier: "berth-draft") as? MLNCircleStyleLayer)?.circleStrokeColor = NSExpression(forConstantValue: p.water)
        (style.layer(withIdentifier: "tools-ebl") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.ownLine)
        (style.layer(withIdentifier: "tools-anchor-scope") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.safe)
        (style.layer(withIdentifier: "tools-anchor-alarm") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.danger)
        if let l = style.layer(withIdentifier: "tools-lbl") as? MLNSymbolStyleLayer {
            l.textColor = NSExpression(forConstantValue: p.ownLine)
            l.textHaloColor = NSExpression(forConstantValue: p.water)
            l.textHaloWidth = NSExpression(forConstantValue: 1.5)
        }
    }

    func writeRoute(_ routeStore: RouteStore?, shipLengthMeters: Double) {
        let rev = routeStore?.revision ?? -1
        guard rev != routeRev else { return }
        routeRev = rev
        guard let r = routeStore?.active else { routeSource?.shape = nil; return }
        var feats: [MLNShape & MLNFeature] = []
        var c = r.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        let pl = MLNPolylineFeature(coordinates: &c, count: UInt(c.count)); pl.attributes = ["kind": "line"]; feats.append(pl)
        for p in c { let pt = MLNPointFeature(); pt.coordinate = p; pt.attributes = ["kind": "wp"]; feats.append(pt) }
        for wol in RouteNav.wheelOverLines(r, shipLengthMeters: shipLengthMeters) {
            var wc = [CLLocationCoordinate2D(latitude: wol.startLat, longitude: wol.startLon),
                      CLLocationCoordinate2D(latitude: wol.endLat, longitude: wol.endLon)]
            let wl = MLNPolylineFeature(coordinates: &wc, count: 2); wl.attributes = ["kind": "wol"]; feats.append(wl)
            let wpt = MLNPointFeature(); wpt.coordinate = CLLocationCoordinate2D(latitude: wol.endLat, longitude: wol.endLon)
            wpt.attributes = ["kind": "wolLbl"]; feats.append(wpt)
        }
        routeSource?.shape = MLNShapeCollectionFeature(shapes: feats)
    }

    func writeBerthLines(_ berthStore: BerthStore?, model: ConnectionModel?) {
        guard let st = berthStore else { return }
        // STS 模式时随着目标船移动需实时刷新
        let hasSTS = st.stsTargetMMSI != nil
        guard hasSTS || st.revision != berthRev else { return }
        berthRev = st.revision
        var feats: [MLNShape & MLNFeature] = []
        for l in st.lines {
            var c = l.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            let pl = MLNPolylineFeature(coordinates: &c, count: UInt(c.count)); pl.attributes = ["kind": l.kind.rawValue, "id": l.id]
            feats.append(pl)
        }
        if let mmsi = st.stsTargetMMSI, let p = model?.snapshot.position, p.fresh,
           case .line(let stsLine)? = model?.stsLine(mmsi: mmsi, ownLat: p.value.latitude, ownLon: p.value.longitude) {
            var c = stsLine.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            let pl = MLNPolylineFeature(coordinates: &c, count: UInt(c.count)); pl.attributes = ["kind": "sts", "id": stsLine.id]
            feats.append(pl)
        }
        if st.drawing, !st.draft.isEmpty {
            var c = st.draft.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            if c.count >= 2 { let pl = MLNPolylineFeature(coordinates: &c, count: UInt(c.count)); pl.attributes = ["kind": "draft"]; feats.append(pl) }
            for p in c { let pt = MLNPointFeature(); pt.coordinate = p; pt.attributes = ["kind": "draftpt"]; feats.append(pt) }
        }
        berthSource?.shape = MLNShapeCollectionFeature(shapes: feats)
    }

    func writeTools(model: ConnectionModel?) {
        guard let model else { toolsSource?.shape = nil; return }
        var feats: [MLNShape & MLNFeature] = []
        if let pr = model.snapshot.position, pr.fresh, case let pos = pr.value, let tgt = model.eblTarget {
            var c = [CLLocationCoordinate2D(latitude: pos.latitude, longitude: pos.longitude),
                     CLLocationCoordinate2D(latitude: tgt.lat, longitude: tgt.lon)]
            let l = MLNPolylineFeature(coordinates: &c, count: 2)
            l.attributes = ["kind": "ebl"]
            feats.append(l)
            let res = ManoeuvringAids.eblVrm(fromLat: pos.latitude, fromLon: pos.longitude, toLat: tgt.lat, toLon: tgt.lon)
            let mid = MLNPointFeature()
            mid.coordinate = CLLocationCoordinate2D(latitude: (pos.latitude + tgt.lat) / 2, longitude: (pos.longitude + tgt.lon) / 2)
            let distTxt = res.distanceMeters < 926 ? String(format: "%.0f m", res.distanceMeters) : String(format: "%.2f nm", res.distanceMeters / Units.metresPerNauticalMile)
            mid.attributes = ["kind": "lbl", "text": String(format: "%03.0f°T / %@", res.bearingDeg, distTxt)]
            feats.append(mid)
        }
        if model.anchorWatch.active {
            let aw = model.anchorWatch
            let fr = LocalFrame(lat0: aw.anchorLat, lon0: aw.anchorLon)
            for (kind, r) in [("anchorScope", aw.scopeMeters), ("anchorAlarm", aw.alarmRadiusMeters)] where r > 0 {
                var pts = (0...64).map { i -> CLLocationCoordinate2D in
                    let a = Double(i) * 2.0 * .pi / 64.0
                    let ll = fr.toLatLon(Vec2(r * sin(a), r * cos(a)))
                    return CLLocationCoordinate2D(latitude: ll.lat, longitude: ll.lon)
                }
                let pl = MLNPolylineFeature(coordinates: &pts, count: UInt(pts.count))
                pl.attributes = ["kind": kind]
                feats.append(pl)
            }
        }
        toolsSource?.shape = feats.isEmpty ? nil : MLNShapeCollectionFeature(shapes: feats)
    }
}
