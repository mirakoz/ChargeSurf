#!/usr/bin/env swift
// ChargeSurf app icon: ChargeSurf's mark on a night sky. A glowing orange sun, an orbit that
// thickens as it goes round, and a white four-panel solar sail at its end: a ship that surfs on
// sunlight. The mark's geometry is the same as SailMark in src/Shared.swift (18x18 box, y up).
// Drawn with CoreGraphics so it can be rebuilt without design tools. Flat art, no text.
// Usage: swift docs/icon/generate-icon.swift <outdir>
//   writes art-1024.png (full-bleed square) and icon-1024.png (macOS rounded shape, 824 px body).
// docs/icon/make-icon.sh turns icon-1024.png into resources/ChargeSurf.icns.

import AppKit
import CoreGraphics
import QuartzCore

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let cs = CGColorSpaceCreateDeviceRGB()

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255,
                                         CGFloat(hex & 0xFF) / 255, a])!
}

// Palette: night sky, sun orange, light blue orbit, white sail.
let skyTop: UInt32 = 0x1B2A55, skyBottom: UInt32 = 0x05070F
let sunTop: UInt32 = 0xFFD25A, sunBottom: UInt32 = 0xFF8A2A, glow: UInt32 = 0xFFB347
let orbitStart: UInt32 = 0x7FD3FF, orbitEnd: UInt32 = 0xFFFFFF, white: UInt32 = 0xFFFFFF

// MARK: The mark, in an 18x18 box

let sunCenter = CGPoint(x: 7.4, y: 7.0)
func polar(_ r: CGFloat, _ deg: CGFloat) -> CGPoint {
    CGPoint(x: sunCenter.x + r * cos(deg * .pi / 180), y: sunCenter.y + r * sin(deg * .pi / 180))
}
let sunPath = CGPath(ellipseIn: CGRect(x: sunCenter.x - 3, y: sunCenter.y - 3, width: 6, height: 6), transform: nil)
/// From 82° round to 356°, 0.5 wide at the start and 2.4 at the end.
let orbitPath: CGPath = {
    let p = CGMutablePath(), n = 90
    var outer: [CGPoint] = [], inner: [CGPoint] = []
    for i in 0...n {
        let t = CGFloat(i) / CGFloat(n), a = 82 + 274 * t, w = 0.5 + 1.9 * t
        outer.append(polar(6.3 + w / 2, a)); inner.append(polar(6.3 - w / 2, a))
    }
    p.addLines(between: outer + inner.reversed()); p.closeSubpath()
    let s = polar(6.3, 82); p.addEllipse(in: CGRect(x: s.x - 0.25, y: s.y - 0.25, width: 0.5, height: 0.5))
    return p
}()
/// A square on its corner, split into four panels by thin gaps along its booms.
let sailPath: CGPath = {
    let p = CGMutablePath(), c = polar(7.3, 40), r: CGFloat = 4.2, g: CGFloat = 0.39
    let corners = (0..<4).map { i -> CGPoint in
        let a = (40 + CGFloat(i) * 90) * .pi / 180
        return CGPoint(x: c.x + r * sin(a), y: c.y + r * cos(a))
    }
    for i in 0..<4 {
        let u = corners[i], v = corners[(i + 1) % 4]
        let m = CGPoint(x: (u.x + v.x) / 2 - c.x, y: (u.y + v.y) / 2 - c.y), l = (m.x * m.x + m.y * m.y).squareRoot()
        let d = CGPoint(x: m.x / l * g, y: m.y / l * g)
        p.addLines(between: [c, u, v].map { CGPoint(x: $0.x + d.x, y: $0.y + d.y) }); p.closeSubpath()
    }
    return p
}()

// MARK: Drawing

func makeContext() -> CGContext {
    let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setShouldAntialias(true)
    return ctx
}

func gradient(_ a: UInt32, _ b: UInt32) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: [rgb(a), rgb(b)] as CFArray, locations: [0, 1])!
}

/// Fills one part of the mark (scaled by k, moved by off) with whatever `paint` draws.
func fill(_ ctx: CGContext, _ path: CGPath, _ k: CGFloat, _ off: CGPoint, paint: (CGContext) -> Void) {
    var t = CGAffineTransform(translationX: off.x, y: off.y).scaledBy(x: k, y: k)
    guard let placed = path.copy(using: &t) else { return }
    ctx.saveGState(); ctx.addPath(placed); ctx.clip(); paint(ctx); ctx.restoreGState()
}

/// Full-bleed square art.
func art() -> CGImage {
    let ctx = makeContext()
    let all: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    ctx.drawLinearGradient(gradient(skyTop, skyBottom), start: CGPoint(x: 300, y: size), end: CGPoint(x: 700, y: 0), options: all)
    // A few faint stars.
    for (x, y, r) in [(150, 860, 5), (820, 900, 4), (900, 640, 3), (120, 420, 3), (260, 150, 4),
                      (700, 120, 3), (560, 940, 3), (930, 300, 4), (380, 980, 2.5)] as [(CGFloat, CGFloat, CGFloat)] {
        ctx.setFillColor(rgb(white, 0.55)); ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
    // The mark, centred on its bounding box (about x -0.1...17.6, y -0.5...16.2).
    let k: CGFloat = 40, off = CGPoint(x: 512 - 8.75 * k, y: 512 - 7.85 * k)
    let sun = CGPoint(x: off.x + sunCenter.x * k, y: off.y + sunCenter.y * k)
    ctx.drawRadialGradient(CGGradient(colorsSpace: cs, colors: [rgb(glow, 0.55), rgb(glow, 0)] as CFArray, locations: [0, 1])!,
                           startCenter: sun, startRadius: 0, endCenter: sun, endRadius: 330, options: [])
    fill(ctx, orbitPath, k, off) { $0.drawLinearGradient(gradient(orbitStart, orbitEnd), start: .zero, end: CGPoint(x: size, y: size), options: all) }
    fill(ctx, sunPath, k, off) { $0.drawLinearGradient(gradient(sunTop, sunBottom), start: CGPoint(x: 0, y: 700), end: CGPoint(x: 0, y: 200), options: all) }
    fill(ctx, sailPath, k, off) { $0.setFillColor(rgb(white)); $0.fill(CGRect(x: 0, y: 0, width: size, height: size)) }
    return ctx.makeImage()!
}

/// macOS app icon: the art inside the standard rounded shape (824 px body, continuous corners), transparent margin.
func appIcon(_ artwork: CGImage) -> CGImage {
    let body: CGFloat = 824, off = (size - body) / 2
    let mask = CALayer()
    mask.frame = CGRect(x: 0, y: 0, width: body, height: body)
    mask.cornerRadius = body * 0.225; mask.cornerCurve = .continuous
    mask.backgroundColor = rgb(white); mask.masksToBounds = true
    let mctx = makeContext()
    mctx.translateBy(x: off, y: off)
    mask.render(in: mctx)
    let maskImage = mctx.makeImage()!
    let ctx = makeContext()
    ctx.clip(to: CGRect(x: 0, y: 0, width: size, height: size), mask: maskImage)
    ctx.draw(artwork, in: CGRect(x: off, y: off, width: body, height: body))
    return ctx.makeImage()!
}

func save(_ img: CGImage, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name)"))
    print("wrote \(out)/\(name)")
}

try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let a = art()
save(a, "art-1024.png")
save(appIcon(a), "icon-1024.png")
