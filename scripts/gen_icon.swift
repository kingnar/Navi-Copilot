// 生成 App 图标（1024×1024，不透明 PNG）。用法：swift scripts/gen_icon.swift <输出路径>
// 设计：深海军蓝科技底 + 发光罗盘刻度环 + 带挤出厚度的金属感船体（艏向上）+ 橙色靠泊线与距离标注。
// © 2026 jamieyeoh
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation

let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1)   // 原点左上
ctx.setAllowsAntialiasing(true); ctx.interpolationQuality = .high

func col(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [CGFloat(h >> 16 & 255) / 255, CGFloat(h >> 8 & 255) / 255, CGFloat(h & 255) / 255, a])!
}
func grad(_ s: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: s.map(\.1) as CFArray, locations: s.map(\.0))!
}
func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
let C = pt(512, 512)

// 1 背景：左上亮、四周沉入近黑
ctx.drawRadialGradient(grad([(0, col(0x14507F)), (0.5, col(0x082A47)), (1, col(0x01050C))]),
                       startCenter: pt(380, 300), startRadius: 0, endCenter: pt(512, 560), endRadius: 920, options: [.drawsAfterEndLocation])

// 2 海图等深线（极淡）
ctx.setLineWidth(3)
for i in 0..<9 {
    let r = 130 + CGFloat(i) * 62
    ctx.setStrokeColor(col(0x9FE8FF, 0.05 + (i % 2 == 0 ? 0.02 : 0)))
    ctx.strokeEllipse(in: CGRect(x: 512 - r + CGFloat(i) * 7, y: 560 - r * 0.92, width: r * 2, height: r * 1.84))
}

// 3 罗盘环
func polar(_ r: CGFloat, _ deg: CGFloat) -> CGPoint {
    let a = (deg - 90) * .pi / 180
    return pt(C.x + r * cos(a), C.y + r * sin(a))
}
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 34, color: col(0x4FD8FF, 0.9))
ctx.setStrokeColor(col(0x6FE6FF, 0.95)); ctx.setLineWidth(12)
ctx.strokeEllipse(in: CGRect(x: C.x - 404, y: C.y - 404, width: 808, height: 808))
ctx.restoreGState()
ctx.setStrokeColor(col(0x6FE6FF, 0.22)); ctx.setLineWidth(3)
ctx.strokeEllipse(in: CGRect(x: C.x - 300, y: C.y - 300, width: 600, height: 600))
for i in 0..<72 {
    let deg = CGFloat(i) * 5
    let major = i % 6 == 0, mid = i % 2 == 0
    let len: CGFloat = major ? 52 : (mid ? 30 : 16)
    ctx.setStrokeColor(col(0xD6F7FF, major ? 0.95 : (mid ? 0.6 : 0.35)))
    ctx.setLineWidth(major ? 7 : (mid ? 4.5 : 3))
    ctx.setLineCap(.round)
    ctx.move(to: polar(386, deg)); ctx.addLine(to: polar(386 - len, deg)); ctx.strokePath()
}
// 北标：橙色发光三角
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 26, color: col(0xFF7A1A, 0.95))
ctx.setFillColor(col(0xFF8A2A))
ctx.move(to: pt(512, 86)); ctx.addLine(to: pt(480, 140)); ctx.addLine(to: pt(544, 140)); ctx.closePath(); ctx.fillPath()
ctx.restoreGState()

// 4 艏向扇形（声呐弧）
ctx.setLineCap(.round)
for (i, r) in [CGFloat(70), 118].enumerated() {
    ctx.setStrokeColor(col(0x6FE6FF, 0.5 - CGFloat(i) * 0.2)); ctx.setLineWidth(5)
    ctx.addArc(center: pt(512, 292), radius: r, startAngle: -.pi * 0.80, endAngle: -.pi * 0.20, clockwise: false); ctx.strokePath()
}

// 5 靠泊线（右舷侧）：发光橙线 + 护舷短杠
let qx: CGFloat = 716
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 28, color: col(0xFF8A2A, 0.9))
ctx.setStrokeColor(col(0xFFA23A)); ctx.setLineWidth(13); ctx.setLineCap(.round)
ctx.move(to: pt(qx, 318)); ctx.addLine(to: pt(qx, 736)); ctx.strokePath()
ctx.restoreGState()
ctx.setStrokeColor(col(0xFFD9A8, 0.9)); ctx.setLineWidth(5)
for y in stride(from: CGFloat(350), through: 710, by: 40) { ctx.move(to: pt(qx + 18, y)); ctx.addLine(to: pt(qx + 46, y)); ctx.strokePath() }

// 6 船体（艏向上）
func hull(_ dx: CGFloat, _ dy: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: pt(512 + dx, 286 + dy))
    p.addCurve(to: pt(596 + dx, 446 + dy), control1: pt(550 + dx, 336 + dy), control2: pt(592 + dx, 392 + dy))
    p.addLine(to: pt(596 + dx, 690 + dy)); p.addLine(to: pt(580 + dx, 724 + dy))
    p.addLine(to: pt(444 + dx, 724 + dy)); p.addLine(to: pt(428 + dx, 690 + dy)); p.addLine(to: pt(428 + dx, 446 + dy))
    p.addCurve(to: pt(512 + dx, 286 + dy), control1: pt(432 + dx, 392 + dy), control2: pt(474 + dx, 336 + dy))
    p.closeSubpath(); return p
}
// 挤出厚度：由深到浅逐层叠
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 14, height: 30), blur: 46, color: col(0x000000, 0.7))
ctx.addPath(hull(22, 44)); ctx.setFillColor(col(0x03121C)); ctx.fillPath()
ctx.restoreGState()
for i in stride(from: 44, through: 2, by: -2) {
    let t = CGFloat(i) / 44
    ctx.addPath(hull(CGFloat(i) * 0.5, CGFloat(i)))
    ctx.setFillColor(col(0x0B3550, 1)); ctx.setAlpha(1)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.03 + 0.10 * (1 - t), 0.20 + 0.22 * (1 - t), 0.30 + 0.28 * (1 - t), 1])!)
    ctx.fillPath()
}
// 顶面：金属渐变
ctx.saveGState()
ctx.addPath(hull(0, 0)); ctx.clip()
ctx.drawLinearGradient(grad([(0, col(0xF4FEFF)), (0.45, col(0x9ADFF2)), (1, col(0x2F8FB4))]),
                       start: pt(428, 300), end: pt(596, 720), options: [])
// 左侧高光带
ctx.setFillColor(col(0xFFFFFF, 0.38))
ctx.fill(CGRect(x: 436, y: 300, width: 22, height: 430))
// 右侧暗部
ctx.drawLinearGradient(grad([(0, col(0x000000, 0)), (1, col(0x04283D, 0.55))]), start: pt(540, 0), end: pt(600, 0), options: [])
// 艏部高光
ctx.drawRadialGradient(grad([(0, col(0xFFFFFF, 0.55)), (1, col(0xFFFFFF, 0))]),
                       startCenter: pt(500, 340), startRadius: 0, endCenter: pt(500, 340), endRadius: 90, options: [])
// 中线与甲板分舱
ctx.setStrokeColor(col(0x0B3550, 0.45)); ctx.setLineWidth(3)
ctx.move(to: pt(512, 330)); ctx.addLine(to: pt(512, 560)); ctx.strokePath()
for y in [470, 540] as [CGFloat] { ctx.move(to: pt(440, y)); ctx.addLine(to: pt(584, y)); ctx.strokePath() }
ctx.restoreGState()
// 上层建筑（驾驶楼）：小挤出块
let bridgeTop = CGRect(x: 462, y: 596, width: 100, height: 88)
ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 6, height: 12), blur: 14, color: col(0x000000, 0.55))
ctx.setFillColor(col(0x1F6F94)); ctx.addPath(CGPath(roundedRect: bridgeTop.offsetBy(dx: 5, dy: 12), cornerWidth: 14, cornerHeight: 14, transform: nil)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: bridgeTop, cornerWidth: 14, cornerHeight: 14, transform: nil)); ctx.clip()
ctx.drawLinearGradient(grad([(0, col(0xFFFFFF)), (1, col(0x8FD3EA))]), start: pt(462, 596), end: pt(562, 684), options: [])
ctx.restoreGState()
ctx.setFillColor(col(0x0C3A55)); ctx.addPath(CGPath(roundedRect: CGRect(x: 474, y: 612, width: 76, height: 16), cornerWidth: 8, cornerHeight: 8, transform: nil)); ctx.fillPath()
// 船体描边
ctx.addPath(hull(0, 0)); ctx.setStrokeColor(col(0xFFFFFF, 0.7)); ctx.setLineWidth(3.5); ctx.strokePath()

// 7 距离标注：舷侧到靠泊线（琥珀色双向箭头）
func dim(_ y: CGFloat) {
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 14, color: col(0xFFB347, 0.9))
    ctx.setStrokeColor(col(0xFFC46B)); ctx.setLineWidth(6); ctx.setLineCap(.round)
    ctx.move(to: pt(606, y)); ctx.addLine(to: pt(qx - 12, y)); ctx.strokePath()
    for (x, d) in [(CGFloat(606), CGFloat(1)), (qx - 12, -1)] {
        ctx.move(to: pt(x + 15 * d, y - 12)); ctx.addLine(to: pt(x, y)); ctx.addLine(to: pt(x + 15 * d, y + 12)); ctx.strokePath()
    }
    ctx.restoreGState()
}
dim(430); dim(650)

// 8 顶部玻璃高光（径向渐变，无硬边）
ctx.drawRadialGradient(grad([(0, col(0xFFFFFF, 0.22)), (1, col(0xFFFFFF, 0))]),
                       startCenter: pt(420, -120), startRadius: 0, endCenter: pt(420, -120), endRadius: 760, options: [])
// 四角暗角
ctx.drawRadialGradient(grad([(0, col(0x000000, 0)), (1, col(0x000000, 0.45))]),
                       startCenter: C, startRadius: 560, endCenter: C, endRadius: 800, options: [.drawsAfterEndLocation])

// 输出
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png")
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
precondition(CGImageDestinationFinalize(dest))
print("已生成 \(out.path)")
