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
    var calibrating = false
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
            calibrating: s["macos_calibration"] == "1" && (i(s, "percent") ?? 0) < 100,
            lower: i(s, "lower") ?? i(c, "lower") ?? 60,
            upper: i(s, "upper") ?? i(c, "upper") ?? 80,
            snapshot: WidgetSnapshot.load() ?? WidgetSnapshot())
    }

    var state: String { Mode.state(mode, alive: alive, paused: false, onAdapter: onAdapter, calibrating: calibrating) }
    var symbol: String { Mode.symbol(state, percent: percent) }
    var color: Color { Mode.color(state) }
    var title: String { Mode.name(state) }
    /// How far this charge goes, if the Mac is charging.
    var target: Int? { state == "charging" ? upper : ["full_charge", "calibrating"].contains(state) ? 100 : nil }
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

/// The whole tile as the battery's scale: empty at the left edge, full at the right one. The charge
/// range is a column, the charge a line across the tile, and what is still to be charged is green.
/// It is drawn as content, not as the background, which macOS takes away in tinted widgets.
struct Scale: View {
    let e: BatteryEntry
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, x = { (v: Int) in w * CGFloat(min(max(v, 0), 100)) / 100 }
            let flat = mode != .fullColor             // one color: the parts differ in strength only
            ZStack(alignment: .topLeading) {
                Rectangle().fill((flat ? Color.primary : .orbit).opacity(flat ? 0.18 : 0.17)).frame(width: x(e.upper) - x(e.lower)).offset(x: x(e.lower))
                if let p = e.percent, let t = e.target, t > p {
                    Rectangle().fill((flat ? Color.primary : e.color).opacity(flat ? 0.16 : 0.24)).frame(width: x(t) - x(p)).offset(x: x(p))
                }
                if let p = e.percent {
                    Rectangle().fill(e.state == "battery" ? Color.primary.opacity(0.7) : e.color).frame(width: 3, height: h - 24)        // ends above the numbers
                        .offset(x: min(max(x(p) - 1.5, 0), w - 3)).widgetAccentable()
                }
                let close = x(e.upper) - x(e.lower) < 30
                ForEach(close ? [e.upper] : [e.lower, e.upper], id: \.self) { v in
                    let at = close ? (x(e.lower) + x(e.upper)) / 2 : x(v)
                    Text(close ? "\(pct(e.lower)) – \(pct(e.upper))" : pct(v)).font(.caption2.weight(.medium)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                        .position(x: min(max(at, close ? 44 : 24), w - (close ? 44 : 24)), y: h - 14)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Charge range"))
        .accessibilityValue("\(pct(e.lower)) – \(pct(e.upper))")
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

/// The state's icon, the charge and the state's name.
struct Headline: View {
    let e: BatteryEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            symbolImage(e.symbol, size: 20).font(.system(size: 17, weight: .semibold)).foregroundStyle(e.color)
                .widgetAccentable()
            Spacer(minLength: 4)
            Text(e.percent.map(pct) ?? "–")
                .font(.system(size: 36, weight: .semibold, design: .rounded)).monospacedDigit()
                .minimumScaleFactor(0.6).lineLimit(1)
            Text(e.title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .lineLimit(2).minimumScaleFactor(0.75)
        }
        .frame(maxHeight: .infinity, alignment: .leading)
    }
}

/// What the medium size has room for: the week, and devices or battery health.
struct Aside: View {
    let e: BatteryEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let w = e.snapshot.weekInRange {
                Text(L("%@ in range this week", pct(w))).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            if e.snapshot.devices.isEmpty || e.snapshot.weekInRange == nil, let h = e.snapshot.health { Text(L("Battery health %@", pct(h))) }
            Spacer(minLength: 0)
            HStack(spacing: 10) { ForEach(Array(e.snapshot.devices.prefix(3).enumerated()), id: \.offset) { DeviceRing(d: $0.element) } }
        }
        .font(.caption).foregroundStyle(.secondary)
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Sizes

/// The text stands on the side of the charge line that has more room, so the line never crosses it.
/// In the medium size the second block joins it there, or takes the other side.
struct ScaleTile: View {
    let e: BatteryEntry
    var medium = false
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, at = w * CGFloat(e.percent ?? 100) / 100, left = at >= w / 2
            let room = (left ? at : w - at) - 24, both = medium && room >= 236
            ZStack(alignment: .topLeading) {
                Scale(e: e)
                HStack(alignment: .top, spacing: 14) {
                    Headline(e: e).frame(width: both ? 104 : room, alignment: .leading)
                    if both { Aside(e: e).frame(width: room - 118, alignment: .leading) }
                }
                .frame(height: g.size.height - 44).offset(x: left ? 16 : at + 10, y: 16)
                if medium, !both {
                    Aside(e: e).frame(width: w - room - 48, alignment: .leading)
                        .frame(height: g.size.height - 44).offset(x: left ? at + 10 : 16, y: 16)
                }
            }
        }
    }
}

struct EntryView: View {
    @Environment(\.widgetFamily) private var family
    let e: BatteryEntry
    var body: some View {
        ScaleTile(e: e, medium: family == .systemMedium)
            .containerBackground(for: .widget) { Color(nsColor: .windowBackgroundColor) }
    }
}

struct BatteryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ChargeSurfBattery", provider: Provider()) { EntryView(e: $0) }
            .configurationDisplayName("ChargeSurf")
            .description(L("Battery level, mode and charge range."))
            .supportedFamilies([.systemSmall, .systemMedium])
            .contentMarginsDisabled()             // the scale goes from edge to edge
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
                Label(on ? L("Charging") : L("Off"), systemImage: Mode.toFull)
            }
            .tint(.blue)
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
                Label(on ? L("On") : L("Off"), systemImage: on ? "smallcircle.filled.circle" : "pause.fill")
            }
            .tint(.orbit)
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
