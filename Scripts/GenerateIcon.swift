let output = URL(fileURLWithPath: CommandLine.arguments[1])
let representations: [(Int, Int, String)] = [
    (16, 1, "icp4"), (16, 2, "ic11"), (32, 1, "icp5"), (32, 2, "ic12"),
    (128, 1, "ic07"), (128, 2, "ic13"), (256, 1, "ic08"), (256, 2, "ic14"),
    (512, 1, "ic09"), (512, 2, "ic10")
]

func lengthBytes(_ count: Int) -> Data {
    var length = UInt32(count).bigEndian
    return withUnsafeBytes(of: &length) { Data($0) }
}

var contents = Data()

for (size, scale, type) in representations {
    let pixels = size * scale
    let image = Theme.logo(size: CGFloat(pixels))
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw CocoaError(.fileWriteUnknown)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    contents.append(Data(type.utf8))
    contents.append(lengthBytes(png.count + 8))
    contents.append(png)
}

var icon = Data("icns".utf8)
icon.append(lengthBytes(contents.count + 8))
icon.append(contents)
try icon.write(to: output, options: .atomic)
