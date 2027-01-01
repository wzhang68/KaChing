// 生成 App 图标：swift scripts/make_icon.swift Sources/Assets.xcassets/AppIcon.appiconset
import AppKit

func draw(_ px: Int, mac: Bool) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    // Mac 图标自带圆角和留白，iOS 由系统裁切。
    let box = mac ? NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
                  : NSRect(x: 0, y: 0, width: 1024 * s, height: 1024 * s)
    let radius = mac ? 185 * s : 0
    NSColor(srgbRed: 0.10, green: 0.10, blue: 0.11, alpha: 1).setFill()
    NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius).fill()
    func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: box.minX + x * box.width, y: box.minY + y * box.height)
    }
    let teal = NSColor(srgbRed: 0.17, green: 0.77, blue: 0.64, alpha: 1)
    let line = NSBezierPath()
    line.move(to: p(0.22, 0.36))
    line.line(to: p(0.41, 0.52)); line.line(to: p(0.54, 0.42)); line.line(to: p(0.76, 0.68))
    line.lineWidth = box.width * 0.075
    line.lineCapStyle = .round; line.lineJoinStyle = .round
    teal.setStroke(); line.stroke()
    let r = box.width * 0.075, end = p(0.76, 0.68)
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: end.x - r, y: end.y - r, width: 2 * r, height: 2 * r)).fill()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
var images = [["idiom": "universal", "platform": "ios", "size": "1024x1024", "filename": "ios.png"]]
try draw(1024, mac: false).write(to: out.appending(path: "ios.png"))
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "mac-\(size)@\(scale)x.png"
        try draw(size * scale, mac: true).write(to: out.appending(path: name))
        images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
    }
}
let json: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
    .write(to: out.appending(path: "Contents.json"))
