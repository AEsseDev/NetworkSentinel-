import AppKit

let outPath = CommandLine.arguments.dropFirst().first ?? "NetworkSentinel-1024.png"
let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)

image.lockFocus()

guard let ctx = NSGraphicsContext.current?.cgContext else {
    fputs("failed to get graphics context\n", stderr)
    exit(1)
}

let rect = NSRect(origin: .zero, size: size)

let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.06, green: 0.16, blue: 0.28, alpha: 1.0),
    NSColor(calibratedRed: 0.02, green: 0.44, blue: 0.43, alpha: 1.0)
])!
gradient.draw(in: rect, angle: -45)

let shieldRect = NSRect(x: 176, y: 148, width: 672, height: 728)
let shield = NSBezierPath(roundedRect: shieldRect, xRadius: 180, yRadius: 180)
NSColor(calibratedRed: 0.82, green: 0.95, blue: 0.93, alpha: 0.14).setFill()
shield.fill()

let rings = [260.0, 360.0, 460.0]
for r in rings {
    let circle = NSRect(x: 512 - r/2, y: 512 - r/2 + 10, width: r, height: r)
    let p = NSBezierPath(ovalIn: circle)
    NSColor(calibratedRed: 0.72, green: 1.00, blue: 0.93, alpha: 0.18).setStroke()
    p.lineWidth = 16
    p.stroke()
}

let center = NSRect(x: 458, y: 458, width: 108, height: 108)
let core = NSBezierPath(ovalIn: center)
NSColor(calibratedRed: 0.88, green: 1.0, blue: 0.95, alpha: 0.95).setFill()
core.fill()

let text = "NS"
let style = NSMutableParagraphStyle()
style.alignment = .center
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 220, weight: .bold),
    .foregroundColor: NSColor(calibratedRed: 0.90, green: 0.99, blue: 0.98, alpha: 0.96),
    .paragraphStyle: style
]
let textRect = NSRect(x: 0, y: 122, width: 1024, height: 280)
text.draw(in: textRect, withAttributes: attrs)

ctx.setStrokeColor(NSColor(calibratedRed: 0.88, green: 1.0, blue: 0.95, alpha: 0.75).cgColor)
ctx.setLineWidth(18)
ctx.move(to: CGPoint(x: 250, y: 265))
ctx.addLine(to: CGPoint(x: 774, y: 265))
ctx.strokePath()

image.unlockFocus()

guard
    let tiff = image.tiffRepresentation,
    let rep = NSBitmapImageRep(data: tiff),
    let pngData = rep.representation(using: .png, properties: [:])
else {
    fputs("failed to encode png\n", stderr)
    exit(1)
}

let url = URL(fileURLWithPath: outPath)
do {
    try pngData.write(to: url)
    print(url.path)
} catch {
    fputs("failed to write png: \(error)\n", stderr)
    exit(1)
}
