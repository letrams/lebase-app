// Генерує Support/AppIcon.icns за макетом «Бренд Lebase → 3. Іконка аппки»:
// графітовий сквіркл з градієнтом, світлий знак «L», помаранчева крапка-агент.
// Запуск: swift scripts/make-icon.swift (потрібні лише CLT; iconutil — системний).
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Support/AppIcon.icns")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Сітка macOS: тіло іконки 824/1024, радіус ~185/1024.
    let inset = s * 100 / 1024
    let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = body.width * 0.2237
    let path = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Тінь під тілом.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: color(0x000000, 0.45))
    ctx.addPath(path); ctx.setFillColor(color(0x16181D)); ctx.fillPath()
    ctx.restoreGState()

    // Градієнт 160°: #2B2E36 → #16181D (60%) → #111215.
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    let g = CGGradient(colorsSpace: cs, colors: [color(0x2B2E36), color(0x16181D), color(0x111215)] as CFArray, locations: [0, 0.6, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: body.minX + body.width * 0.33, y: body.maxY),
                           end: CGPoint(x: body.maxX - body.width * 0.33, y: body.minY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Верхній блік 1 px.
    ctx.setStrokeColor(color(0xFFFFFF, 0.10)); ctx.setLineWidth(max(1, s / 512))
    ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.strokePath()
    ctx.restoreGState()

    // Знак: viewBox 24, займає 0.62 тіла, по центру. SVG y вниз — перевертаємо.
    let mark = body.width * 0.62
    let k = mark / 24
    let ox = body.midX - mark / 2, oy = body.midY + mark / 2
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * k, y: oy - y * k) }
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.setLineWidth(3.6 * k)
    ctx.setStrokeColor(color(0xECEDEF))
    ctx.move(to: p(7.2, 4.2)); ctx.addLine(to: p(7.2, 17.5)); ctx.addLine(to: p(14.6, 17.5))
    ctx.strokePath()
    ctx.setFillColor(color(0xFF7A45))
    let c = p(19.6, 17.5), r = 2.3 * k
    ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))

    let img = ctx.makeImage()!
    return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try render(base * scale).write(to: iconset.appendingPathComponent(name))
    }
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(p.terminationStatus == 0 ? out.path : "iconutil впав: \(p.terminationStatus)")
