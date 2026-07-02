#!/usr/bin/env swift
// Generates the 1024×1024 App Store icon: a blue gradient with a white globe
// (a circle plus equator and meridian). Pure CoreGraphics so it renders reliably
// headless. Run from the repo root:  swift tools/GenerateAppIcon.swift
import CoreGraphics
import ImageIO
import Foundation

let side = 1024
let output = "CloudflareApp/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"

let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
    space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else { fatalError("Could not create context") }

let s = CGFloat(side)

// Blue gradient background (origin is bottom-left; brighter at the top).
let colors = [
    CGColor(srgbRed: 0.23, green: 0.51, blue: 0.96, alpha: 1),
    CGColor(srgbRed: 0.10, green: 0.29, blue: 0.83, alpha: 1),
] as CFArray
let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])

// White globe: outer circle, a flattened equator and a narrow meridian.
let cx = s * 0.5, cy = s * 0.5, r = s * 0.29
ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
ctx.setLineWidth(s * 0.020)
ctx.strokeEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
ctx.strokeEllipse(in: CGRect(x: cx - r, y: cy - r * 0.42, width: r * 2, height: r * 0.84))
ctx.strokeEllipse(in: CGRect(x: cx - r * 0.45, y: cy - r, width: r * 0.90, height: r * 2))

guard let image = ctx.makeImage() else { fatalError("Could not render image") }
let url = URL(fileURLWithPath: output)
try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
    fatalError("Could not create PNG destination")
}
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("Could not write PNG") }
print("Wrote \(output) (\(side)×\(side))")
