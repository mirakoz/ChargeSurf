// Code shared by the menu bar app (ChargeSurfApp.swift) and the widget extension
// (ChargeSurfWidget.swift): file locations, localization helpers and the mode vocabulary.

import AppKit
import SwiftUI

let configPath = "/Library/Application Support/ChargeSurf/config"
let statusPath = "/Library/Application Support/ChargeSurf/status"
let configNotification = "io.github.mirakoz.chargesurf.config"

func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
func L(_ key: String, _ args: CVarArg...) -> String { String(format: NSLocalizedString(key, comment: ""), arguments: args) }
/// The language ChargeSurf runs in (the system language, if ChargeSurf has it; otherwise English).
let appLanguage = Bundle.main.preferredLocalizations.first ?? "en"
/// Percent as the app's language writes it: "%80" in Turkish, "80 %" in French, German and Russian.
func pct(_ n: Int) -> String {
    switch appLanguage {
    case "tr": return "%\(n)"
    case "fr", "de", "ru": return "\(n)\u{202F}%"
    default: return "\(n)%"
    }
}

func readKeyValues(_ path: String) -> [String: String] {
    guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { return [:] }
    var d: [String: String] = [:]
    for line in s.split(separator: "\n") where !line.hasPrefix("#") {
        let p = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if p.count == 2 { d[p[0]] = p[1] }
    }
    return d
}

/// When the Mac last woke up, dark wakes included; nil if it has not slept since it started.
func lastWake() -> Date? {
    var t = timeval(), size = MemoryLayout<timeval>.size
    guard sysctlbyname("kern.waketime", &t, &size, nil, 0) == 0, t.tv_sec > 0 else { return nil }
    return Date(timeIntervalSince1970: Double(t.tv_sec))
}

/// True when the daemon wrote its status file recently (it writes every `interval` seconds).
/// The daemon sleeps with the Mac, so after a wake the file is old until its next write:
/// for that long, an old file says nothing about the daemon.
func daemonIsAlive(_ status: [String: String], interval: Int, now: Date = Date(), woke: Date? = lastWake()) -> Bool {
    guard let z = status["time"] else { return false }
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    guard let t = f.date(from: z) else { return false }
    let every = Double(max(interval, 30))
    if now.timeIntervalSince(t) < every * 3 { return true }
    guard let woke else { return false }
    let awake = now.timeIntervalSince(woke)
    return awake >= 0 && awake < every + 15
}

/// The daemon's modes, as the panel, the menu bar and the widget show them.
enum Mode {
    static func symbol(_ mode: String) -> String {
        switch mode {
        case "sailing": return SailMark.name
        case "charging": return "bolt.fill"
        case "heat_protection": return "thermometer.high"
        case "full_charge": return "battery.100percent.bolt"
        case "disabled": return "pause.circle"
        default: return "battery.75percent"
        }
    }
    static func name(_ mode: String) -> String {
        switch mode {
        case "sailing": return L("Holding")
        case "charging": return L("Charging")
        case "heat_protection": return L("Heat protection")
        case "full_charge": return L("Full charge")
        case "disabled": return L("Disabled")
        default: return L("Unknown")
        }
    }
    static func color(_ mode: String) -> Color {
        switch mode {
        case "heat_protection": return .orange
        case "disabled": return .gray
        case "full_charge", "charging": return .green
        default: return .sea
        }
    }
}

extension Color {
    /// ChargeSurf's sea, from the app icon. It marks sailing, so the mode does not look like
    /// the system-accent controls next to it.
    static let sea = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.33, green: 0.74, blue: 0.88, alpha: 1)
            : NSColor(srgbRed: 0.09, green: 0.52, blue: 0.68, alpha: 1)
    })
}

/// What the app hands to the widget beyond the daemon's status file: numbers only the app
/// knows (this week's share in range, connected devices). Written to the user's
/// ~/Library/Application Support/ChargeSurf/widget.json, which the widget may read.
struct WidgetSnapshot: Codable, Equatable {
    struct Device: Codable, Equatable { var symbol: String; var name: String; var percent: Int?; var charging: Bool }
    var weekInRange: Int?          // percent of plugged-in time inside the range, last 7 days
    var devices: [Device] = []     // at most three
    var health: Int?               // maximum capacity, percent

    /// The real home folder: inside the widget's sandbox NSHomeDirectory() is its container.
    static var url: URL {
        let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/ChargeSurf/widget.json")
    }
    static func load() -> WidgetSnapshot? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
    }
}

/// A filled sine wave from `baseline` (a fraction of the height) down to the bottom edge.
struct Wave: Shape {
    var phase: Double, amplitude: CGFloat, wavelength: CGFloat, baseline: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        let y0 = r.height * baseline
        p.move(to: CGPoint(x: 0, y: r.height))
        for x in stride(from: CGFloat(0), through: r.width, by: 2) {
            p.addLine(to: CGPoint(x: x, y: y0 + CGFloat(sin((Double(x / wavelength) + phase) * 2 * .pi)) * amplitude))
        }
        p.addLine(to: CGPoint(x: r.width, y: r.height))
        p.closeSubpath()
        return p
    }
}

// MARK: - ChargeSurf's mark

/// ChargeSurf's own mark, used where the sailboat used to be: a sun, an orbit that thickens as
/// it goes round, and a four-panel solar sail at its end. Not an SF Symbol, so it is drawn here
/// and handed to SwiftUI as a template image that takes the surrounding color.
enum SailMark {
    /// The name the mode vocabulary uses for it, in place of an SF Symbol name.
    static let name = "chargesurf.mark"

    /// The mark in an 18x18 box, y up.
    static let path: CGPath = {
        let p = CGMutablePath()
        let sun = CGPoint(x: 7.4, y: 7.0)
        func polar(_ r: CGFloat, _ deg: CGFloat) -> CGPoint {
            CGPoint(x: sun.x + r * cos(deg * .pi / 180), y: sun.y + r * sin(deg * .pi / 180))
        }
        p.addEllipse(in: CGRect(x: sun.x - 3, y: sun.y - 3, width: 6, height: 6))
        // The orbit: from 82° round to 356°, 0.5 wide at the start and 2.4 at the end.
        let n = 60, a0: CGFloat = 82, a1: CGFloat = 356, r: CGFloat = 6.3
        var outer: [CGPoint] = [], inner: [CGPoint] = []
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n), a = a0 + (a1 - a0) * t, w = 0.5 + 1.9 * t
            outer.append(polar(r + w / 2, a)); inner.append(polar(r - w / 2, a))
        }
        p.addLines(between: outer + inner.reversed()); p.closeSubpath()
        p.addEllipse(in: CGRect(x: polar(r, a0).x - 0.25, y: polar(r, a0).y - 0.25, width: 0.5, height: 0.5))
        // The sail: a square on its corner, split into four panels by thin gaps along its booms.
        let c = polar(7.3, 40), size: CGFloat = 4.2, rot: CGFloat = 40, g: CGFloat = 0.39
        let corners = (0..<4).map { i -> CGPoint in
            let a = (rot + CGFloat(i) * 90) * .pi / 180
            return CGPoint(x: c.x + size * sin(a), y: c.y + size * cos(a))
        }
        for i in 0..<4 {
            let u = corners[i], v = corners[(i + 1) % 4]
            let mid = CGPoint(x: (u.x + v.x) / 2 - c.x, y: (u.y + v.y) / 2 - c.y)
            let len = (mid.x * mid.x + mid.y * mid.y).squareRoot()
            let d = CGPoint(x: mid.x / len * g, y: mid.y / len * g)
            p.addLines(between: [c, u, v].map { CGPoint(x: $0.x + d.x, y: $0.y + d.y) }); p.closeSubpath()
        }
        return p
    }()

    /// The mark as a size x size point image; a template unless a color is given.
    static func image(size: CGFloat, color: NSColor? = nil) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.scaleBy(x: size / 18, y: size / 18)
            ctx.addPath(path)
            ctx.setFillColor((color ?? .black).cgColor)
            ctx.fillPath()
            return true
        }
        img.isTemplate = color == nil
        img.accessibilityDescription = "ChargeSurf"
        return img
    }
}

/// An icon by name: an SF Symbol, or ChargeSurf's mark at `size` points (SF Symbols follow the font).
func symbolImage(_ name: String, size: CGFloat) -> Image {
    name == SailMark.name ? Image(nsImage: SailMark.image(size: size)).renderingMode(.template) : Image(systemName: name)
}
