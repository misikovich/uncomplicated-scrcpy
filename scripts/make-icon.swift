// Renders an SVG from assets/ into PNGs with AppKit's built-in SVG support.
// Usage:
//   swift scripts/make-icon.swift <input.svg> <output.iconset>      every size `iconutil` needs
//   swift scripts/make-icon.swift <input.svg> <output.png> <pixels> one square PNG
// The SVGs are drawn on a 1024 canvas that already includes the macOS icon margin,
// so they are scaled edge to edge.
import AppKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write("make-icon: \(message)\n".data(using: .utf8)!)
    exit(1)
}

func png(_ image: NSImage, pixels px: Int) throws -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    ) else { fail("could not allocate a \(px)px bitmap") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else { fail("PNG encoding failed") }
    return data
}

let args = CommandLine.arguments
guard args.count >= 3, let image = NSImage(contentsOfFile: args[1]) else {
    fail("usage: make-icon.swift <input.svg> <output.iconset> | <output.png> <pixels>")
}
let output = URL(fileURLWithPath: args[2])

if args.count == 4 {
    guard let px = Int(args[3]), px > 0 else { fail("pixels must be a positive integer") }
    try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    try png(image, pixels: px).write(to: output)
} else {
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
            try png(image, pixels: base * scale).write(to: output.appendingPathComponent(name))
        }
    }
}
