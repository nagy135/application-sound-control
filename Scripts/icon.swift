import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func tile(_ rect: CGRect, _ radius: CGFloat, _ top: Int, _ bottom: Int) {
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    NSGradient(starting: color(top), ending: color(bottom))!.draw(in: path, angle: -90)
}

func render(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let square = CGRect(x: 100, y: 100, width: 824, height: 824)
    NSGraphicsContext.saveGraphicsState()
    context.cgContext.setShadow(offset: CGSize(width: 0, height: -12), blur: 25,
                                color: NSColor.black.withAlphaComponent(0.35).cgColor)
    color(0x282979).setFill()
    NSBezierPath(roundedRect: square, xRadius: 190, yRadius: 190).fill()
    NSGraphicsContext.restoreGraphicsState()
    tile(square, 190, 0x9caaff, 0x282979)
    tile(square.insetBy(dx: 8, dy: 8), 182, 0x7067f9, 0x322998)
    for (x, y) in [(300.0, 596.0), (512.0, 409.0), (724.0, 655.0)] {
        tile(CGRect(x: x-28, y: 255, width: 56, height: 514), 28, 0x292265, 0x453cb6)
        tile(CGRect(x: x-23, y: 260, width: 46, height: y-260), 23, 0x86fff9, 0x21c8db)
        tile(CGRect(x: x-80, y: y-68, width: 160, height: 120), 47, 0x332980, 0x272066)
        tile(CGRect(x: x-80, y: y-54, width: 160, height: 120), 47, 0xffffff, 0xd8ddff)
        tile(CGRect(x: x-44, y: y-2, width: 88, height: 16), 8, 0x594bc1, 0x8679ea)
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let file = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try render(points * scale).write(to: directory.appendingPathComponent(file))
    }
}
