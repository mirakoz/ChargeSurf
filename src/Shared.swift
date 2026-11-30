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

/// True when the daemon wrote its status file recently (it writes every `interval` seconds).
func daemonIsAlive(_ status: [String: String], interval: Int) -> Bool {
    guard let z = status["time"] else { return false }
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    guard let t = f.date(from: z) else { return false }
    return Date().timeIntervalSince(t) < Double(max(interval, 30) * 3)
}

/// The daemon's modes, as the panel, the menu bar and the widget show them.
enum Mode {
    static func symbol(_ mode: String) -> String {
        switch mode {
        case "sailing": return "sailboat.fill"
        case "charging": return "bolt.fill"
        case "heat_protection": return "thermometer.high"
        case "full_charge": return "battery.100percent.bolt"
        case "disabled": return "pause.circle"
        default: return "battery.75percent"
        }
    }
    static func name(_ mode: String) -> String {
        switch mode {
        case "sailing": return L("Sailing")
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
