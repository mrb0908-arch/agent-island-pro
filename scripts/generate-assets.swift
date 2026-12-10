#!/usr/bin/env swift
// Generates AgentIslandPro/Resources/Assets.xcassets:
// - AppIcon (drawn with Core Graphics)
// - an SF Symbols icon set exported as vector PDF template images
// - status and agent colors with light and dark variants
//
// Usage: swift scripts/generate-assets.swift [output .xcassets path]

import AppKit
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let output = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : root.appendingPathComponent("AgentIslandPro/Resources/Assets.xcassets")

let fm = FileManager.default
try? fm.removeItem(at: output)
try fm.createDirectory(at: output, withIntermediateDirectories: true)

func writeJSON(_ object: Any, to url: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: url)
}

try writeJSON(["info": ["author": "xcode", "version": 1]], to: output.appendingPathComponent("Contents.json"))

// MARK: - Colors

struct RGB { var r, g, b: Double }
func hex(_ value: UInt32) -> RGB {
    RGB(r: Double((value >> 16) & 0xFF) / 255, g: Double((value >> 8) & 0xFF) / 255, b: Double(value & 0xFF) / 255)
}

func colorSet(_ name: String, light: RGB, dark: RGB) throws {
    let folder = output.appendingPathComponent("\(name).colorset")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    func components(_ c: RGB) -> [String: Any] {
        ["color-space": "srgb", "components": ["red": String(format: "%.3f", c.r), "green": String(format: "%.3f", c.g), "blue": String(format: "%.3f", c.b), "alpha": "1.000"]]
    }
    let json: [String: Any] = [
        "info": ["author": "xcode", "version": 1],
        "colors": [
            ["idiom": "universal", "color": components(light)],
            ["idiom": "universal", "appearances": [["appearance": "luminosity", "value": "dark"]], "color": components(dark)],
        ],
    ]
    try writeJSON(json, to: folder.appendingPathComponent("Contents.json"))
}

try colorSet("AccentColor", light: hex(0x3B6FF5), dark: hex(0x5C8DFF))
try colorSet("WorkingColor", light: hex(0x2F6FEB), dark: hex(0x5B9BFF))
try colorSet("WaitingColor", light: hex(0xC97800), dark: hex(0xFFB340))
try colorSet("DoneColor", light: hex(0x1E9E4A), dark: hex(0x3DD068))
try colorSet("ErroredColor", light: hex(0xD93A33), dark: hex(0xFF6B61))
try colorSet("IslandColor", light: hex(0x000000), dark: hex(0x000000))
try colorSet("ClaudeColor", light: hex(0xD9734E), dark: hex(0xE8845F))
try colorSet("CodexColor", light: hex(0x148F7F), dark: hex(0x2BB5A0))
try colorSet("GeminiColor", light: hex(0x5B4FE0), dark: hex(0x7D72F7))

// MARK: - SF Symbols as template images
//
// Symbols are rendered into 1x and 2x bitmaps. (Drawing a symbol into a PDF
// context loses the glyph and leaves a filled box, so vectors are not used.)

func bitmap(pointSize size: CGSize, scale: Int, draw: (CGRect) -> Void) -> Data? {
    let width = Int((size.width * CGFloat(scale)).rounded(.up))
    let height = Int((size.height * CGFloat(scale)).rounded(.up))
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0)
    else { return nil }
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    draw(CGRect(origin: .zero, size: size))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

func templateSet(_ name: String, size: CGSize, draw: (CGRect) -> Void) throws {
    let folder = output.appendingPathComponent("\(name).imageset")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    var images: [[String: Any]] = []
    for scale in [1, 2] {
        let file = scale == 1 ? "\(name).png" : "\(name)@\(scale)x.png"
        guard let png = bitmap(pointSize: size, scale: scale, draw: draw) else {
            FileHandle.standardError.write(Data("Could not draw \(name)\n".utf8))
            exit(1)
        }
        try png.write(to: folder.appendingPathComponent(file))
        images.append(["idiom": "universal", "filename": file, "scale": "\(scale)x"])
    }
    let json: [String: Any] = [
        "info": ["author": "xcode", "version": 1],
        "images": images,
        "properties": ["template-rendering-intent": "template"],
    ]
    try writeJSON(json, to: folder.appendingPathComponent("Contents.json"))
}

func symbolSet(_ name: String, symbol: String, pointSize: CGFloat = 16, weight: NSFont.Weight = .semibold) throws {
    guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil),
          let image = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
    else {
        FileHandle.standardError.write(Data("Missing SF Symbol \(symbol)\n".utf8))
        exit(1)
    }
    try templateSet(name, size: image.size) { rect in image.draw(in: rect) }
}

try symbolSet("status.working", symbol: "bolt.fill")
try symbolSet("status.waiting", symbol: "hand.raised.fill")
try symbolSet("status.done", symbol: "checkmark.circle.fill")
try symbolSet("status.errored", symbol: "exclamationmark.triangle.fill")
try symbolSet("agent.claude", symbol: "sparkle", weight: .bold)
try symbolSet("agent.codex", symbol: "chevron.left.forwardslash.chevron.right", weight: .bold)
try symbolSet("agent.gemini", symbol: "diamond.fill", weight: .bold)

// The menu bar glyph: the island (a pill) over two list lines, like the app icon.
try templateSet("menubar.island", size: CGSize(width: 18, height: 16)) { _ in
    NSColor.black.setFill()
    NSBezierPath(roundedRect: CGRect(x: 1, y: 9.5, width: 16, height: 5.5), xRadius: 2.75, yRadius: 2.75).fill()
    NSBezierPath(roundedRect: CGRect(x: 3, y: 5, width: 12, height: 2), xRadius: 1, yRadius: 1).fill()
    NSBezierPath(roundedRect: CGRect(x: 3, y: 1, width: 8, height: 2), xRadius: 1, yRadius: 1).fill()
}

// MARK: - App icon

func cgColor(_ value: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    let c = hex(value)
    return CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha)
}

func drawIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.scaleBy(x: s / 1024, y: s / 1024)
    context.setShouldAntialias(true)
    context.interpolationQuality = .high

    // Body: the macOS icon grid's rounded square (824 pt with a soft shadow).
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: cgColor(0x000000, 0.35))
    context.addPath(bodyPath)
    context.setFillColor(cgColor(0x0D1024))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(bodyPath)
    context.clip()
    let background = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [cgColor(0x26305F), cgColor(0x111531), cgColor(0x07080F)] as CFArray, locations: [0, 0.55, 1])!
    context.drawLinearGradient(background, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Soft glow under the island.
    let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [cgColor(0x5C8DFF, 0.45), cgColor(0x5C8DFF, 0)] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 700), startRadius: 0, endCenter: CGPoint(x: 512, y: 700), endRadius: 420, options: [])

    // The island.
    let island = CGRect(x: 232, y: 640, width: 560, height: 150)
    let islandPath = CGPath(roundedRect: island, cornerWidth: 75, cornerHeight: 75, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: cgColor(0x000000, 0.6))
    context.addPath(islandPath)
    context.setFillColor(cgColor(0x000000))
    context.fillPath()
    context.restoreGState()
    context.addPath(islandPath)
    context.setStrokeColor(cgColor(0xFFFFFF, 0.14))
    context.setLineWidth(3)
    context.strokePath()

    // Status dots inside the island: working, waiting, done.
    let dots: [(CGFloat, UInt32)] = [(332, 0x5B9BFF), (432, 0xFFB340), (532, 0x3DD068)]
    for (x, color) in dots {
        let rect = CGRect(x: x - 26, y: 715 - 26, width: 52, height: 52)
        context.setFillColor(cgColor(color, 0.25))
        context.fillEllipse(in: rect.insetBy(dx: -14, dy: -14))
        context.setFillColor(cgColor(color))
        context.fillEllipse(in: rect)
    }
    // A short "timer" bar on the right of the island.
    let timer = CGPath(roundedRect: CGRect(x: 612, y: 700, width: 120, height: 30), cornerWidth: 15, cornerHeight: 15, transform: nil)
    context.addPath(timer)
    context.setFillColor(cgColor(0xFFFFFF, 0.8))
    context.fillPath()

    // Session rows below: a miniature of the expanded list.
    let rows: [(CGFloat, UInt32, CGFloat)] = [(470, 0xFFB340, 300), (350, 0x5B9BFF, 360), (230, 0x3DD068, 250)]
    for (y, color, width) in rows {
        let card = CGPath(roundedRect: CGRect(x: 212, y: y, width: 600, height: 92), cornerWidth: 30, cornerHeight: 30, transform: nil)
        context.addPath(card)
        context.setFillColor(cgColor(0xFFFFFF, 0.07))
        context.fillPath()
        context.setFillColor(cgColor(color))
        context.fillEllipse(in: CGRect(x: 250, y: y + 28, width: 36, height: 36))
        let line = CGPath(roundedRect: CGRect(x: 314, y: y + 36, width: width, height: 20), cornerWidth: 10, cornerHeight: 10, transform: nil)
        context.addPath(line)
        context.setFillColor(cgColor(0xFFFFFF, 0.55))
        context.fillPath()
    }
    context.restoreGState()

    // Thin highlight on the body edge.
    context.addPath(bodyPath)
    context.setStrokeColor(cgColor(0xFFFFFF, 0.10))
    context.setLineWidth(2)
    context.strokePath()

    guard let image = context.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: image)
    return rep.representation(using: .png, properties: [:])
}

let iconFolder = output.appendingPathComponent("AppIcon.appiconset")
try fm.createDirectory(at: iconFolder, withIntermediateDirectories: true)
var images: [[String: Any]] = []
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let pixels = points * scale
    let file = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    guard let png = drawIcon(size: pixels) else { exit(1) }
    try png.write(to: iconFolder.appendingPathComponent(file))
    images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": file])
}
try writeJSON(["info": ["author": "xcode", "version": 1], "images": images], to: iconFolder.appendingPathComponent("Contents.json"))

// A full-size copy for the README and landing page.
if let png = drawIcon(size: 1024) {
    let docs = root.appendingPathComponent("docs/assets")
    try fm.createDirectory(at: docs, withIntermediateDirectories: true)
    try png.write(to: docs.appendingPathComponent("icon-1024.png"))
}

print("Assets written to \(output.path)")
