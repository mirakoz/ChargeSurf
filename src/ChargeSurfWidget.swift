// ChargeSurf widget extension: desktop and Notification Center widgets.
// Runs sandboxed. It reads the daemon's status and config files (a read-only exception for
// /Library/Application Support/ChargeSurf/) and the app's ~/Library/Application Support/
// ChargeSurf/widget.json (a home-relative read-only exception). The app asks WidgetKit to
// reload when the mode changes; otherwise the timeline refreshes every 15 minutes.
// Control Center controls (macOS 26+) write one key of the config file in place (a
// read-write exception for that file) and wake the daemon, as the app does.
// Built by build.sh with Shared.swift; linked with -e _NSExtensionMain.

import AppIntents

import SwiftUI
import WidgetKit

struct BatteryEntry: TimelineEntry {
    var date = Date()
    var percent: Int?
    var mode = "sailing"
    var onAdapter = true
    var alive = true
    var lower = 60, upper = 80
    var snapshot = WidgetSnapshot()

    static let sample = BatteryEntry(percent: 74, snapshot: WidgetSnapshot(weekInRange: 91, devices: [
        .init(symbol: "iphone", name: "iPhone", percent: 82, charging: true),
        .init(symbol: "airpods.chargingcase.fill", name: "AirPods", percent: 64, charging: false),
    ], health: 98))

    static func now() -> BatteryEntry {
        let s = readKeyValues(statusPath), c = readKeyValues(configPath)
        func i(_ d: [String: String], _ k: String) -> Int? { d[k].flatMap { Int($0) ?? Double($0).map { Int($0) } } }
        return BatteryEntry(
            percent: i(s, "percent"),
            mode: s["mode"] ?? "unknown",
            onAdapter: s["adapter"] != "0",
            alive: daemonIsAlive(s, interval: i(c, "interval") ?? 60),
            lower: i(s, "lower") ?? i(c, "lower") ?? 60,
            upper: i(s, "upper") ?? i(c, "upper") ?? 80,
            snapshot: WidgetSnapshot.load() ?? WidgetSnapshot())
    }

    var symbol: String { alive ? Mode.symbol(mode) : "exclamationmark.triangle" }
    var color: Color { alive ? Mode.color(mode) : .orange }
    var title: String {
        if !alive { return L("Not responding") }
        if !onAdapter { return L("On battery") }
        return Mode.name(mode)
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> BatteryEntry { .sample }
    func getSnapshot(in context: Context, completion: @escaping (BatteryEntry) -> Void) {
        completion(context.isPreview ? .sample : .now())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<BatteryEntry>) -> Void) {
        completion(Timeline(entries: [.now()], policy: .after(Date().addingTimeInterval(15 * 60))))
    }
}

// MARK: - Pieces

/// The surfing range as a track: the range in the mode color, the current charge as a dot.
struct RangeTrack: View {
    let lower: Int, upper: Int, percent: Int?
    var color: Color = .sea
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(color.opacity(0.55))
                    .frame(width: max(w * CGFloat(upper - lower) / 100, h))
                    .offset(x: w * CGFloat(lower) / 100)
                if let p = percent {
                    Circle().fill(Color.primary)
                        .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                        .frame(width: h * 1.9, height: h * 1.9)
                        .offset(x: min(max(w * CGFloat(p) / 100 - h * 0.95, 0), w - h * 1.9))
                }
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel(L("Charge range"))
        .accessibilityValue("\(pct(lower)) – \(pct(upper))")
    }
}

/// A small battery ring around a device glyph, as in the macOS Batteries widget.
struct DeviceRing: View {
    let d: WidgetSnapshot.Device
    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 3)
                if let v = d.percent {
                    Circle().trim(from: 0, to: CGFloat(min(max(v, 0), 100)) / 100)
                        .stroke(v <= 20 ? Color.orange : Color.green, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: d.symbol).font(.system(size: 13))
            }
            .frame(width: 32, height: 32)
            Text(d.percent.map(pct) ?? "–").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(d.name)
        .accessibilityValue(d.percent.map(pct) ?? "")
    }
}

/// Mode icon, big percentage and mode name: the top-left block of both sizes.
struct Headline: View {
    let e: BatteryEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            symbolImage(e.symbol, size: 20).font(.system(size: 17, weight: .semibold)).foregroundStyle(e.color)
                .widgetAccentable()
            Spacer(minLength: 4)
            Text(e.percent.map(pct) ?? "–")
                .font(.system(size: 36, weight: .semibold, design: .rounded)).monospacedDigit()
                .minimumScaleFactor(0.7).lineLimit(1)
            Text(e.title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
    }
}

/// The sea at the bottom of the widget, in the mode's color. Hidden when macOS draws the
/// widget without its background (on the desktop, behind windows).
struct SeaBackground: View {
    let color: Color
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            Wave(phase: 0.15, amplitude: 2.5, wavelength: 90, baseline: 0.87).fill(color.opacity(0.09))
            Wave(phase: 0.55, amplitude: 2, wavelength: 70, baseline: 0.92).fill(color.opacity(0.12))
        }
    }
}

// MARK: - Sizes

struct SmallView: View {
    let e: BatteryEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Headline(e: e)
            RangeTrack(lower: e.lower, upper: e.upper, percent: e.percent, color: e.color)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct MediumView: View {
    let e: BatteryEntry
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            SmallView(e: e).frame(width: 118)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Charge range")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text("\(pct(e.lower)) – \(pct(e.upper))").font(.headline).monospacedDigit()
                if let w = e.snapshot.weekInRange {
                    Text(L("%@ in range this week", pct(w))).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } else if let h = e.snapshot.health {
                    Text(L("Health %@", pct(h))).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if !e.snapshot.devices.isEmpty {
                    HStack(spacing: 10) { ForEach(Array(e.snapshot.devices.prefix(3).enumerated()), id: \.offset) { DeviceRing(d: $0.element) } }
                } else if e.snapshot.weekInRange != nil, let h = e.snapshot.health {
                    Label(L("Health %@", pct(h)), systemImage: "heart.fill").font(.caption).foregroundStyle(.secondary)
                        .padding(.bottom, 14)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct EntryView: View {
    @Environment(\.widgetFamily) private var family
    let e: BatteryEntry
    var body: some View {
        Group {
            if family == .systemMedium { MediumView(e: e) } else { SmallView(e: e) }
        }
        .containerBackground(for: .widget) { SeaBackground(color: e.color) }
    }
}

struct BatteryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ChargeSurfBattery", provider: Provider()) { EntryView(e: $0) }
            .configurationDisplayName("ChargeSurf")
            .description(L("Battery level, mode and charge range."))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Control Center

/// Sets one key in the config file, keeping the other lines, and wakes the daemon.
/// The directory is root-owned, so the file is rewritten in place, as the app does.
func setConfig(_ key: String, _ value: Int) throws {
    guard let fh = FileHandle(forUpdatingAtPath: configPath) else { throw CocoaError(.fileWriteNoPermission) }
    defer { try? fh.close() }
    let old = String(decoding: fh.readDataToEndOfFile(), as: UTF8.self)
    var lines = old.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if let i = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(key + "=") }) {
        lines[i] = "\(key)=\(value)"
    } else {
        if lines.last == "" { lines.removeLast() }
        lines += ["\(key)=\(value)", ""]
    }
    try fh.truncate(atOffset: 0)
    try fh.write(contentsOf: Data(lines.joined(separator: "\n").utf8))
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(configNotification as CFString), nil, nil, true)
}
func configFlag(_ key: String) -> Bool { readKeyValues(configPath)[key] == "1" }

struct TopUpIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Top up to 100%"
    @Parameter(title: "Top up") var value: Bool
    init() {}
    func perform() async throws -> some IntentResult {
        try setConfig("full_charge", value ? 1 : 0)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct ProtectionIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Charge protection"
    @Parameter(title: "On") var value: Bool
    init() {}
    func perform() async throws -> some IntentResult {
        try setConfig("disabled", value ? 0 : 1)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

@available(macOS 26.0, *)
struct TopUpValue: ControlValueProvider {
    var previewValue: Bool { false }
    func currentValue() async throws -> Bool { configFlag("full_charge") }
}

@available(macOS 26.0, *)
struct ProtectionValue: ControlValueProvider {
    var previewValue: Bool { true }
    func currentValue() async throws -> Bool { !configFlag("disabled") }
}

@available(macOS 26.0, *)
struct TopUpControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ChargeSurfTopUp", provider: TopUpValue()) { on in
            ControlWidgetToggle(L("Charge to 100%"), isOn: on, action: TopUpIntent()) { on in
                Label(on ? L("Charging") : L("Off"), systemImage: "battery.100percent.bolt")
            }
            .tint(.green)
        }
        .displayName(LocalizedStringResource(stringLiteral: L("Charge to 100%")))
        .description(LocalizedStringResource(stringLiteral: L("Charges to 100% once, then goes back to the charge range.")))
    }
}

@available(macOS 26.0, *)
struct ProtectionControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ChargeSurfProtection", provider: ProtectionValue()) { on in
            ControlWidgetToggle(L("Charge protection"), isOn: on, action: ProtectionIntent()) { on in
                Label(on ? L("On") : L("Off"), systemImage: on ? "smallcircle.filled.circle" : "pause.circle")
            }
            .tint(.sea)
        }
        .displayName(LocalizedStringResource(stringLiteral: L("Charge protection")))
        .description(LocalizedStringResource(stringLiteral: L("Turns ChargeSurf's charge limit on or off.")))
    }
}

@main
struct ChargeSurfWidgets: WidgetBundle {
    var body: some Widget {
        BatteryWidget()
        if #available(macOS 26.0, *) {
            TopUpControl()
            ProtectionControl()
        }
    }
}
