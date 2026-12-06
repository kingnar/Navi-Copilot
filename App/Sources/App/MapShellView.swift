import SwiftUI
@preconcurrency import MapLibre

/// M0 空壳：只证明 MapLibre 链接成功，并从本地 style.json 加载（不传 styleURL 会去拉在线默认样式）。
struct MapShellView: UIViewRepresentable {
    func makeUIView(context: Context) -> MLNMapView {
        let styleURL = Bundle.main.url(forResource: "style", withExtension: "json", subdirectory: "style")
        let map = MLNMapView(frame: .zero, styleURL: styleURL)
        map.setCenter(CLLocationCoordinate2D(latitude: 31.2, longitude: 121.5), zoomLevel: 5, animated: false)
        map.logoView.isHidden = false
        return map
    }

    func updateUIView(_ uiView: MLNMapView, context: Context) {}
}
