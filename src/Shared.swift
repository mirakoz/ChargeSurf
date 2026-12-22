// Code shared by the menu bar app (ChargeSurfApp.swift) and the widget extension
// (ChargeSurfWidget.swift): file locations, localization helpers and the mode vocabulary.

import AppKit
import SwiftUI

/// `@State` by another name. In the macOS 27.3 SDK `@State` became a macro whose plugin comes
/// only with Xcode, so with the Command Line Tools alone it no longer builds. This is the
/// property wrapper behind it, which works with both.
typealias ViewState = SwiftUI.State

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

/// What ChargeSurf is doing: the one vocabulary for the panel, the window, the menu bar, the
/// widget and VoiceOver, so that a state has the same name wherever it is read. A state is one of
/// the daemon's modes, or one of three that come before it: "unprotected", "battery", "calibrating".
enum Mode {
    static func state(_ mode: String, alive: Bool, paused: Bool, onAdapter: Bool, calibrating: Bool) -> String {
        if !alive { return "unprotected" }
        if paused || mode == "disabled" { return "disabled" }
        if !onAdapter { return "battery" }
        return calibrating ? "calibrating" : mode
    }
    /// `percent`: for the battery symbol, which is as full as the battery is.
    static func symbol(_ mode: String, percent: Int? = nil) -> String {
        switch mode {
        case "unprotected": return "exclamationmark.triangle.fill"
        case "calibrating": return "gauge.with.dots.needle.67percent"
        case "sailing": return SailMark.name
        case "charging": return "bolt.fill"
        case "heat_protection": return "thermometer.high"
        case "full_charge": return toFull
        case "disabled": return "pause.fill"
        default: return "battery.\(min(100, max(0, ((percent ?? 75) + 12) / 25 * 25)))percent"
        }
    }
    /// Charging past the range, to 100%. The bolt means charging in the range and nothing else.
    static let toFull = "arrow.up.to.line"
    static func name(_ mode: String) -> String {
        switch mode {
        case "sailing": return L("Holding")
        case "charging": return L("Charging")
        case "heat_protection": return L("Cooling break")
        case "full_charge": return L("Charging to 100%")
        case "disabled": return L("Paused")
        case "battery": return L("On battery")
        case "calibrating": return L("macOS is calibrating")
        case "unprotected": return L("Not protected")
        default: return L("Unknown")
        }
    }
    /// The name in one word, for the menu bar's word style.
    static func word(_ mode: String) -> String {
        switch mode {
        case "sailing": return L("HOLDING")
        case "charging": return L("CHARGING")
        case "heat_protection": return L("COOLING")
        case "full_charge": return L("TO 100%")
        case "disabled": return L("PAUSED")
        case "battery": return L("ON BATTERY")
        case "calibrating": return L("CALIBRATING")
        case "unprotected": return L("ATTENTION")
        default: return "CHARGESURF"
        }
    }
    /// Blue-green holds, green charges, blue goes to 100% (by request or because macOS calibrates),
    /// orange is heat, gray is off, red needs help.
    static func color(_ mode: String) -> Color {
        switch mode {
        case "unprotected": return .red
        case "heat_protection": return .orange
        case "calibrating", "full_charge": return .blue
        case "disabled": return .gray
        case "battery": return .secondary
        case "charging": return .green
        default: return .orbit
        }
    }
}

extension Color {
    /// The blue of the orbit in ChargeSurf's icon. It marks holding, so the mode does not look like
    /// the system-accent controls next to it. Increase Contrast makes it darker, or lighter on dark.
    static let orbit = Color(nsColor: NSColor(name: nil) { a in
        let name = a.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        let dark = name == .darkAqua || name == .accessibilityHighContrastDarkAqua
        if previewContrast || name == .accessibilityHighContrastAqua || name == .accessibilityHighContrastDarkAqua {
            return dark ? NSColor(srgbRed: 0.56, green: 0.87, blue: 0.97, alpha: 1) : NSColor(srgbRed: 0.03, green: 0.38, blue: 0.51, alpha: 1)
        }
        return dark ? NSColor(srgbRed: 0.33, green: 0.74, blue: 0.88, alpha: 1) : NSColor(srgbRed: 0.09, green: 0.52, blue: 0.68, alpha: 1)
    })
    /// macOS gives the high-contrast appearances only while the setting is on, so --preview --contrast asks for the look itself.
    private static let previewContrast = CommandLine.arguments.contains("--contrast")
}

/// The two corner radii: cards, and small things inside them.
enum Corner { static let card: CGFloat = 12, small: CGFloat = 6 }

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

// MARK: - ChargeSurf's mark

/// ChargeSurf's own mark, used where the sailboat used to be: a sun, an orbit that thickens as
/// it goes round, and a four-panel solar sail at its end. Not an SF Symbol, so it is drawn here
/// and handed to SwiftUI as a template image that takes the surrounding color.
enum SailMark {
    /// The name the mode vocabulary uses for it, in place of an SF Symbol name.
    static let name = "chargesurf.mark"

    /// For 20 points and less: a larger sail with one seam, and an orbit of one width.
    static let smallPath: CGPath = {
        let p = CGMutablePath(), sun = CGPoint(x: 6.9, y: 6.9), r: CGFloat = 6
        p.addEllipse(in: CGRect(x: sun.x - 2.7, y: sun.y - 2.7, width: 5.4, height: 5.4))
        let arc = CGMutablePath()
        arc.addArc(center: sun, radius: r, startAngle: 108 * .pi / 180, endAngle: 342 * .pi / 180, clockwise: false)
        p.addPath(arc.copy(strokingWithWidth: 1.7, lineCap: .round, lineJoin: .round, miterLimit: 1))
        // The sail: a tilted square, open along the seam that points away from the sun.
        let c = CGPoint(x: 12.7, y: 12.7), size: CGFloat = 5, g: CGFloat = 0.55
        let corner = { (deg: CGFloat) in CGPoint(x: c.x + size * cos(deg * .pi / 180), y: c.y + size * sin(deg * .pi / 180)) }
        for side: CGFloat in [1, -1] {
            let a = (50 + side * 90) * .pi / 180, d = CGPoint(x: cos(a) * g, y: sin(a) * g)
            p.addLines(between: [corner(50), corner(50 + side * 90), corner(230)].map { CGPoint(x: $0.x + d.x, y: $0.y + d.y) }); p.closeSubpath()
        }
        return p
    }()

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
            ctx.addPath(size <= 20 ? smallPath : path)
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
