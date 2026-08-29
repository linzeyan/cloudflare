#!/usr/bin/env swift
// Generates the three 1024×1024 App Store icons — light, dark and tinted.
//
// The design follows the current iOS icon language rather than the flat, thin
// look of earlier releases: a radial gradient lit from the upper left for depth,
// a specular sweep across the top for the glassy highlight, and a single bold
// glyph that still reads at 40 pt. No rounded corners or drop shadow are drawn —
// the system masks and lights the artwork itself.
//
// Pure CoreGraphics so it renders reliably headless. Run from the repo root:
//     swift tools/GenerateAppIcon.swift
import CoreGraphics
import ImageIO
import Foundation

let side = 1024
let s = CGFloat(side)
let directory = "CloudflareApp/Resources/Assets.xcassets/AppIcon.appiconset"
let colorSpace = CGColorSpaceCreateDeviceRGB()

struct Palette {
    let name: String
    /// Background, from the lit centre outwards.
    let backgroundHighlight: CGColor
    let backgroundBase: CGColor
    let backgroundEdge: CGColor
    /// The globe.
    let foreground: CGColor
    /// Strength of the specular sweep across the top.
    let specular: CGFloat
}

func gray(_ value: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: value, green: value, blue: value, alpha: alpha)
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
}

let palettes = [
    // Light: a deep, saturated blue that keeps the white glyph at full contrast.
    Palette(
        name: "AppIcon-1024",
        backgroundHighlight: rgb(0.36, 0.62, 1.00),
        backgroundBase: rgb(0.16, 0.40, 0.94),
        backgroundEdge: rgb(0.06, 0.20, 0.66),
        foreground: gray(1),
        specular: 0.22
    ),
    // Dark: iOS dims the plate, not the symbol, so only the background drops.
    Palette(
        name: "AppIcon-1024-dark",
        backgroundHighlight: rgb(0.10, 0.22, 0.48),
        backgroundBase: rgb(0.05, 0.12, 0.30),
        backgroundEdge: rgb(0.02, 0.05, 0.13),
        foreground: gray(0.94),
        specular: 0.14
    ),
    // Tinted: the system maps luminance onto the user's colour, so this variant
    // is greyscale — the shape has to carry the whole design.
    Palette(
        name: "AppIcon-1024-tinted",
        backgroundHighlight: gray(0.30),
        backgroundBase: gray(0.19),
        backgroundEdge: gray(0.07),
        foreground: gray(1),
        specular: 0.16
    ),
]

/// Globe: outer circle, a flattened equator and a narrow meridian. Strokes are
/// more than twice the previous weight so the glyph survives a home-screen size.
func drawGlobe(_ ctx: CGContext, color: CGColor) {
    let cx = s * 0.5, cy = s * 0.5, r = s * 0.285
    ctx.setStrokeColor(color)
    ctx.setLineWidth(s * 0.046)
    ctx.setLineCap(.round)
    ctx.strokeEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    ctx.strokeEllipse(in: CGRect(x: cx - r, y: cy - r * 0.44, width: r * 2, height: r * 0.88))
    ctx.strokeEllipse(in: CGRect(x: cx - r * 0.46, y: cy - r, width: r * 0.92, height: r * 2))
}

/// Radial wash lit from the upper left, so the plate reads as a lit surface
/// instead of a flat linear ramp.
func drawBackground(_ ctx: CGContext, _ palette: Palette) {
    let colors = [palette.backgroundHighlight, palette.backgroundBase, palette.backgroundEdge] as CFArray
    guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 0.55, 1]) else { return }
    ctx.drawRadialGradient(
        gradient,
        startCenter: CGPoint(x: s * 0.32, y: s * 0.78), startRadius: 0,
        endCenter: CGPoint(x: s * 0.5, y: s * 0.42), endRadius: s * 0.92,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
}

/// Specular sweep: a soft glow centred just above the top edge. Its outer stop is
/// fully transparent and nothing is clipped, so it dissolves into the plate
/// instead of ending on a seam.
func drawSpecular(_ ctx: CGContext, _ palette: Palette) {
    let colors = [
        gray(1, palette.specular),
        gray(1, palette.specular * 0.35),
        gray(1, 0),
    ] as CFArray
    guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 0.4, 1]) else { return }
    ctx.drawRadialGradient(
        gradient,
        startCenter: CGPoint(x: s * 0.42, y: s * 1.06), startRadius: 0,
        endCenter: CGPoint(x: s * 0.42, y: s * 1.06), endRadius: s * 0.78,
        options: []
    )
}

for palette in palettes {
    guard let ctx = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else { fatalError("Could not create context") }

    drawBackground(ctx, palette)
    drawSpecular(ctx, palette)
    drawGlobe(ctx, color: palette.foreground)

    guard let image = ctx.makeImage() else { fatalError("Could not render image") }
    let url = URL(fileURLWithPath: "\(directory)/\(palette.name).png")
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        fatalError("Could not create PNG destination")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Could not write PNG") }
    print("Wrote \(url.path) (\(side)×\(side))")
}
