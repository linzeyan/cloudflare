#!/usr/bin/env swift
// Generates the 1024×1024 App Store icon: an orange gradient with a white cloud.
// Pure CoreGraphics so it renders reliably headless. Run from the repo root:
//   swift tools/GenerateAppIcon.swift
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

// Orange gradient background (origin is bottom-left; brighter at the top).
let colors = [
    CGColor(srgbRed: 0.98, green: 0.62, blue: 0.18, alpha: 1),
    CGColor(srgbRed: 0.93, green: 0.40, blue: 0.05, alpha: 1),
] as CFArray
let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])

// White cloud: a rounded base bar plus three overlapping puffs.
ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))

let base = CGRect(x: s * 0.27, y: s * 0.39, width: s * 0.46, height: s * 0.15)
ctx.addPath(CGPath(roundedRect: base, cornerWidth: base.height / 2, cornerHeight: base.height / 2, transform: nil))
ctx.fillPath()

let puffs: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
    (0.39, 0.52, 0.12),
    (0.55, 0.56, 0.15),
    (0.66, 0.52, 0.11),
]
for puff in puffs {
    let r = puff.r * s
    let rect = CGRect(x: puff.x * s - r, y: puff.y * s - r, width: r * 2, height: r * 2)
    ctx.fillEllipse(in: rect)
}

guard let image = ctx.makeImage() else { fatalError("Could not render image") }
let url = URL(fileURLWithPath: output)
try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
    fatalError("Could not create PNG destination")
}
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("Could not write PNG") }
print("Wrote \(output) (\(side)×\(side))")
