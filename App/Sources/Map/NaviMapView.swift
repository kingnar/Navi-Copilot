import SwiftUI
@preconcurrency import MapLibre

/// 海图视图：本地 style.json（不传 styleURL 会去拉在线默认样式）；所有动态图层由 `MapController` 维护。
struct NaviMapView: UIViewRepresentable {
    let controller: MapController

    func makeUIView(context: Context) -> MLNMapView {
        let styleURL = Bundle.main.url(forResource: "style", withExtension: "json", subdirectory: "style")
        let map = MLNMapView(frame: .zero, styleURL: styleURL)
        map.setCenter(CLLocationCoordinate2D(latitude: 31.2, longitude: 121.5), zoomLevel: 14, animated: false)
        map.logoView.isHidden = false
        map.automaticallyAdjustsContentInset = false
        controller.attach(map)
        return map
    }

    func updateUIView(_ uiView: MLNMapView, context: Context) {}

    func makeCoordinator() -> MapController { controller }

    static func dismantleUIView(_ uiView: MLNMapView, coordinator: MapController) {
        coordinator.detach(ifCurrent: uiView)
    }
}
