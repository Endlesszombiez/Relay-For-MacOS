#!/usr/bin/env swift
import AppKit

// Rasterize the shared mark directly at each target scale.
let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let source = try String(contentsOf: base.appendingPathComponent("assets/relay.svg"), encoding: .utf8)
func render(_ side: Int, inset: Int = 0) -> Data {
    let size = side - 2 * inset
    let vector = source.replacingOccurrences(of: "1024", with: String(size))
    let image = NSImage(data: Data(vector.utf8))!
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    image.draw(in: NSRect(x: inset, y: inset, width: size, height: size))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let iconset = base.appendingPathComponent(".build/Relay.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = size * scale
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try render(n, inset: n / 10).write(to: iconset.appendingPathComponent(name))
    }
}
var ico = Data([0,0,1,0,3,0])
var payload = Data()
for n in [16,32,48] {
    let png = render(n)
    ico.append(contentsOf: [UInt8(n),UInt8(n),0,0,1,0,32,0])
    for value in [png.count,54 + payload.count] {
        withUnsafeBytes(of: UInt32(value).littleEndian) { ico.append(contentsOf: $0) }
    }
    payload.append(png)
}
try (ico + payload).write(to: base.appendingPathComponent("assets/favicon.ico"))
try render(32).write(to: base.appendingPathComponent("assets/favicon.png"))
try render(180).write(to: base.appendingPathComponent("assets/apple-touch-icon.png"))
