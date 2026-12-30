#!/usr/bin/env swift
import AppKit
import CoreGraphics

// Generates resources/AppIcon.icns for RecAnalytiX.

let size = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

// background
let colors = [CGColor(red: 0.98, green: 0.24, blue: 0.42, alpha: 1), CGColor(red: 0.36, green: 0.24, blue: 0.98, alpha: 1)] as CFArray
let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])

// rounded card
let card = CGRect(x: 160, y: 220, width: 704, height: 584)
let path = CGPath(roundedRect: card, cornerWidth: 80, cornerHeight: 80, transform: nil)
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
ctx.addPath(path)
ctx.fillPath()

// waveform bars
let bars: [(CGFloat, CGFloat)] = [
    (250, 180), (330, 320), (410, 140), (490, 380), (570, 220), (650, 300), (730, 160),
]
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
for (x, h) in bars {
    let r = CGRect(x: x, y: 512 - h / 2, width: 36, height: h)
    let p = CGPath(roundedRect: r, cornerWidth: 18, cornerHeight: 18, transform: nil)
    ctx.addPath(p)
}
ctx.fillPath()

// sparkle
ctx.setFillColor(CGColor(red: 1, green: 0.9, blue: 0.4, alpha: 1))
let cx: CGFloat = 760, cy: CGFloat = 720, r1: CGFloat = 70, r2: CGFloat = 22
let star = CGMutablePath()
for i in 0..<8 {
    let angle = CGFloat(i) * .pi / 4
    let radius = i % 2 == 0 ? r1 : r2
    let pt = CGPoint(x: cx + cos(angle) * radius, y: cy + sin(angle) * radius)
    if i == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
}
star.closeSubpath()
ctx.addPath(star)
ctx.fillPath()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
let png = rep.representation(using: .png, properties: [:])!
let tmp = URL(fileURLWithPath: "resources/icon_1024.png")
try! png.write(to: tmp)
print("wrote \(tmp.path)")

// iconset
let set = URL(fileURLWithPath: "resources/AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
let sizes = [16, 32, 64, 128, 256, 512, 1024]
for s in sizes {
    let dest = URL(fileURLWithPath: "resources/AppIcon.iconset/icon_\(s)x\(s).png")
    scale(img, to: dest, px: s)
    if s <= 512 {
        scale(img, to: URL(fileURLWithPath: "resources/AppIcon.iconset/icon_\(s)x\(s)@2x.png"), px: s * 2)
    }
}

func scale(_ image: CGImage, to dest: URL, px: Int) {
    let w = px, h = px
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let out = c.makeImage()!
    let rep = NSBitmapImageRep(cgImage: out)
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: dest)
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", "resources/AppIcon.iconset", "-o", "resources/AppIcon.icns"]
try! proc.run()
proc.waitUntilExit()
print("iconutil exit \(proc.terminationStatus)")
