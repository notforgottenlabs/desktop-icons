// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 stone30513. Part of Desktop Icons; see LICENSE.
// Draws the app icon at every size macOS wants and writes them as one .icns file. Run by tools/make-icon.sh.
// Run it only to change the icon; the finished AppIcon.icns is kept in the repository.
import AppKit

func draw(_ side: Int) -> Data {
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
// Everything below is laid out on a 1024-pixel canvas and scaled to the size asked for.
let scale = NSAffineTransform()
scale.scale(by: CGFloat(side) / 1024)
scale.concat()

// The rounded square every Mac app icon sits on: 824 of the 1024 pixels, with a soft shadow below it.
let plate = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
NSGraphicsContext.saveGraphicsState()
let drop = NSShadow()
drop.shadowColor = NSColor.black.withAlphaComponent(0.3)
drop.shadowBlurRadius = 24
drop.shadowOffset = CGSize(width: 0, height: -12)
drop.set()
NSColor(calibratedRed: 0.16, green: 0.42, blue: 0.86, alpha: 1).setFill()
plate.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(starting: NSColor(calibratedRed: 0.36, green: 0.68, blue: 0.98, alpha: 1),
           ending: NSColor(calibratedRed: 0.11, green: 0.33, blue: 0.80, alpha: 1))!.draw(in: plate, angle: -90)

// Four tiles in a grid: the icons on a Desktop.
let tile: CGFloat = 250, gap: CGFloat = 76, start = (1024 - tile * 2 - gap) / 2
for row in 0..<2 {
    for col in 0..<2 {
        let r = CGRect(x: start + CGFloat(col) * (tile + gap), y: start + CGFloat(row) * (tile + gap), width: tile, height: tile)
        NSGraphicsContext.saveGraphicsState()
        let s = NSShadow()
        s.shadowColor = NSColor.black.withAlphaComponent(0.22)
        s.shadowBlurRadius = 18
        s.shadowOffset = CGSize(width: 0, height: -8)
        s.set()
        NSColor.white.withAlphaComponent(row == 1 && col == 1 ? 1 : 0.92).setFill()
        NSBezierPath(roundedRect: r, xRadius: 58, yRadius: 58).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}
NSGraphicsContext.current = nil
return rep.representation(using: .png, properties: [:])!
}

// An .icns file is a short header followed by one named block per size, each holding a PNG.
var blocks = Data()
for (name, side) in [("icp4", 16), ("icp5", 32), ("ic11", 32), ("ic12", 64), ("ic07", 128), ("ic13", 256), ("ic08", 256), ("ic14", 512), ("ic09", 512), ("ic10", 1024)] {
    let png = draw(side)
    blocks.append(name.data(using: .ascii)!)
    withUnsafeBytes(of: UInt32(png.count + 8).bigEndian) { blocks.append(contentsOf: $0) }
    blocks.append(png)
}
var file = "icns".data(using: .ascii)!
withUnsafeBytes(of: UInt32(blocks.count + 8).bigEndian) { file.append(contentsOf: $0) }
file.append(blocks)
try! file.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
