// The menu bar panel: what is happening, then cards the user can add, remove and reorder.
// Everything else is in the window.

import Charts
import SwiftUI

// MARK: - Cards

/// A small card: an icon, a value or an action, and a line about it.
struct PanelTile: View {
    let icon: String, title: String, detail: String
    var tint: Color = .sea
    var active = false                  // the thing it stands for is on
    var action: (() -> Void)? = nil
    @State private var hover = false

    var body: some View {
        Button { action?() } label: {
            VStack(alignment: .leading, spacing: 3) {
                symbolImage(icon, size: 15).foregroundStyle(active ? Color.white : tint).frame(height: 18)
                Text(title).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                Text(detail).font(.caption).foregroundStyle(active ? Color.white.opacity(0.85) : .secondary)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(active ? Color.white : .primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background { if active { RoundedRectangle(cornerRadius: 12).fill(tint) } }
            .card(.primary, active ? 0 : hover ? 0.1 : 0.055, radius: 12)
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

extension PanelCard {
    /// Its name in the list of cards that can be added.
    var title: String {
        switch self {
        case .range: return L("Charge range")
        case .charge: return L("Charge to 100%")
        case .pause: return L("Pause")
        case .temperature: return L("Temperature")
        case .power: return L("Power")
        case .devices: return L("Devices")
        case .fan: return L("Fan")
        case .health: return L("Battery health")
        case .week: return L("In range this week")
        case .usage: return L("Power chart")
        case .warmth: return L("Temperature chart")
        }
    }
    @MainActor func fits(_ m: Model) -> Bool { self != .fan || (m.fanRange != nil && !m.lacksFanControl) }
}

struct PanelCardView: View {
    @EnvironmentObject var m: Model
    let card: PanelCard
    let open: (String) -> Void
    var editing = false
    @AppStorage(Pref.tempUnit) private var tempUnit = ""
    @AppStorage(Pref.fanSpeed) private var fanSpeed = 3500.0
    @AppStorage(Pref.fanMinutes) private var fanMinutes = 30

    var body: some View {
        switch card {
        case .range: range
        case .charge: charge
        case .pause: pause
        case .temperature: temperature
        case .power: power
        case .devices: devices
        case .fan: fan
        case .health:
            PanelTile(icon: "heart", title: m.health?.maxCapacity.map { pct($0) } ?? "–",
                      detail: L("health, %d cycles", m.cycles ?? 0)) { open("history") }
        case .week:
            PanelTile(icon: "calendar", title: StatsSummary(m.stats, days: 7).inRangeShare.map { pct($0) } ?? "–",
                      detail: L("in range this week")) { open("history") }
        case .usage: chart(L("Power, 12 hours"), open: "power") { usage }
        case .warmth: chart(L("Temperature, 24 hours"), open: "temperature") { warmth }
        }
    }

    private var range: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L("Charge range")).font(.callout.weight(.semibold))
                Spacer()
                Text("\(pct(m.settings.lower)) – \(pct(m.settings.upper))").font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            RangeSlider(color: m.power == .battery || m.settings.disabled ? Color.secondary : Mode.color(m.mode), editable: true)
        }
        .disabled(m.settings.disabled || !m.daemonAlive)
        .opacity(m.settings.disabled ? 0.5 : 1)
        .padding(.horizontal, 10).padding(.vertical, 9)
        .card(.primary, 0.055, radius: 12)
    }

    private var charge: some View {
        let on = m.settings.fullCharge && !m.settings.disabled
        let detail: String = {
            if m.settings.disabled { return L("ChargeSurf is paused") }
            if on { return L("Click to stop") }
            if m.percent >= 100 { return L("Full") }
            if m.power == .battery { return L("once plugged in") }
            if m.mode == "heat_protection" { return L("once it has cooled") }
            return m.minutesToCharge(to: 100).map { L("About %@", duration($0)) } ?? L("for a trip")
        }()
        return PanelTile(icon: "battery.100percent.bolt", title: on ? L("Charging to 100%") : L("Charge to 100%"), detail: detail, tint: .green, active: on) {
            m.settings.fullCharge = !on; m.save()
        }
        .overlay(alignment: .topTrailing) {
            if !on {
                Button { open("battery") } label: { Image(systemName: "clock").font(.callout).padding(8).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(L("Be Full By…")).accessibilityLabel(L("Be Full By…"))
            }
        }
        .disabled(m.settings.disabled || !m.daemonAlive).opacity(m.settings.disabled ? 0.5 : 1)
    }

    private var pause: some View {
        let off = m.settings.disabled
        return PanelTile(icon: off ? "play.fill" : "pause.fill", title: off ? L("Resume") : L("Pause"),
                         detail: off ? L("charge range is off") : L("charge as usual"), tint: off ? .orange : .sea, active: off) {
            m.settings.disabled = !off; m.save()
        }
        .disabled(!m.daemonAlive)
    }

    private var temperature: some View {
        let r = m.thermalNow
        let detail: String = {
            if m.hasFan { return r?.fan.map { $0 > 0 ? L("Fan %@", rpm($0)) : L("Fan not running") } ?? L("Chip") }
            switch r?.level ?? 0 {
            case 1: return L("slightly warm")
            case 2, 3: return L("hot, Mac slows down")
            default: return L("Chip")
            }
        }()
        return PanelTile(icon: "thermometer.medium", title: (r?.chip ?? r?.battery ?? m.temperature).map { temp(Int($0.rounded())) } ?? "–",
                         detail: detail, tint: (r?.level ?? 0) >= 2 ? .orange : .sea) { open("temperature") }
    }

    private var power: some View {
        let p = m.powerNow
        let detail = p == nil ? L("Power") : m.power == .battery || (p?.inMW ?? 0) <= 0 ? L("From the battery") : L("From the adapter")
        return PanelTile(icon: "bolt.fill", title: p.map { fmt(Double($0.loadMW) / 1000, "W") } ?? "–", detail: detail) { open("power") }
    }

    private var fan: some View {
        let speed = m.settings.fanRPM
        let minutes = m.settings.fanUntil > 0 ? max(1, Int((Double(m.settings.fanUntil) - Date().timeIntervalSince1970) / 60 + 0.5)) : nil
        let title = speed <= 0 ? L("Fan") : speed >= Settings.fanMax ? L("Fan: maximum") : rpm(Double(speed))
        let detail = speed <= 0 ? L("Automatic") : ["busy", "failed", "unsupported"].contains(m.fanState) ? L("macOS controls it")
            : minutes.map { L("%@ left", duration($0)) } ?? L("Fan")
        return Menu {
            Button(L("Automatic")) { m.setFan(0, minutes: 0) }
            if let r = m.fanRange {
                let s = min(max(fanSpeed, r.lowerBound), r.upperBound)
                Button(rpm(s)) { m.setFan(Int(s), minutes: fanMinutes) }
                Button(L("Maximum")) { m.setFan(Settings.fanMax, minutes: fanMinutes) }
            }
            Divider()
            Button(L("Fan settings…")) { open("temperature") }
        } label: {
            PanelTile(icon: "fanblades", title: title, detail: detail, active: speed > 0)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).disabled(!m.daemonAlive)
        .accessibilityLabel(L("Fan control")).accessibilityValue("\(title), \(detail)")
    }

    @ViewBuilder private var devices: some View {
        let list = Array(m.panelDevices.prefix(3))
        Button { open("devices") } label: {
            VStack(alignment: .leading, spacing: 7) {
                if list.isEmpty {
                    Label(L("Devices charging from your Mac appear here"), systemImage: "cable.connector")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(list) { d in
                    HStack(spacing: 8) {
                        Image(systemName: DeviceCard(d: d).icon).foregroundStyle(Color.sea).frame(width: 18)
                        Text(d.name).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 6)
                        Text([(d.percent ?? d.levels.map(\.value).min()).map { pct($0) }, d.fullAt.map { L("full %@", $0.formatted(date: .omitted, time: .shortened)) }]
                            .compactMap { $0 }.joined(separator: " · "))
                            .foregroundStyle(.secondary).monospacedDigit().lineLimit(1).layoutPriority(1)
                    }
                    .font(.callout)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 9)
            .card(.primary, 0.055, radius: 12).contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func chart<C: View>(_ title: String, open page: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 9)
        .card(.primary, 0.055, radius: 12).contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { open(page) }
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var usage: some View {
        let now = Date().timeIntervalSince1970, bars = m.samples.bars(last: 12 * 3600, now: now)
        if bars.count >= 2 {
            UsageChart(bars: bars, start: Date(timeIntervalSince1970: now - 12 * 3600), end: Date(timeIntervalSince1970: now))
        } else { Text(L("Collecting data…")).font(.callout).foregroundStyle(.secondary) }
    }

    @ViewBuilder private var warmth: some View {
        MiniWarmth(samples: m.thermal, fahrenheit: useFahrenheit).equatable()
    }
}

/// The chip's temperature over 24 hours; drawn again only when a new minute has been recorded.
struct MiniWarmth: View, Equatable {
    let samples: [ThermalSample], fahrenheit: Bool
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.samples.last?.ts == b.samples.last?.ts && a.samples.count == b.samples.count && a.fahrenheit == b.fahrenheit
    }
    /// Every sixth hour, away from the edges so labels are not cut off.
    private func ticks(_ end: Double) -> [Date] {
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: end - 86400))
        return (0...8).compactMap { Calendar.current.date(byAdding: .hour, value: $0 * 6, to: day) }
            .filter { $0.timeIntervalSince1970 > end - 85000 && $0.timeIntervalSince1970 < end - 7000 }
    }

    var body: some View {
        let end = Date().timeIntervalSince1970, points = samples.points(after: end - 86400, bin: 900)
        if points.count >= 2 {
            Chart(points) { p in
                if let c = p.chip {
                    LineMark(x: .value("Time", Date(timeIntervalSince1970: p.ts)), y: .value("Temperature", fahrenheit ? c * 9 / 5 + 32 : c),
                             series: .value("Line", p.run))
                        .foregroundStyle(Color.orange)
                }
            }
            .chartXScale(domain: Date(timeIntervalSince1970: end - 86400)...Date(timeIntervalSince1970: end))
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis { AxisMarks(values: ticks(end)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine()
                    AxisValueLabel { if let n = v.as(Double.self) { Text("\(Int(n))°") } }
                }
            }
            .frame(height: 78)
            .accessibilityLabel(L("Temperature, last 24 hours"))
        } else { Text(L("The chart appears after about ten minutes.")).font(.callout).foregroundStyle(.secondary) }
    }
}

extension Model {
    /// Devices worth a line in the panel: not hubs and adapters, and really charging or with a known level.
    var panelDevices: [ChargedDevice] {
        devices.filter { $0.kind != .accessory && ($0.percent != nil || !$0.levels.isEmpty || ($0.power?.mw ?? 0) >= 250) }
    }

    /// The state in a word or two, so that the header keeps its height.
    var shortHeadline: String {
        if !daemonAlive { return L("Not protected") }
        if settings.disabled { return L("Paused") }
        if power == .battery { return L("On battery") }
        if macosCalibrating { return L("macOS is calibrating") }
        switch mode {
        case "full_charge": return L("Charging to 100%")
        case "heat_protection": return L("Cooling break")
        default: return Mode.name(mode)
        }
    }
}

extension Model {
    /// The lines under it; two fit. The long explanation of a calibration is in the tooltip.
    var panelLines: [String] {
        guard daemonAlive, !settings.disabled, power != .battery, macosCalibrating else { return sublines }
        return [L("Charges to 100% once"), minutesToCharge(to: 100).map { L("About %@ left", duration($0)) }].compactMap { $0 }
    }
}

// MARK: - Panel

private struct CardFrames: PreferenceKey {
    static let defaultValue: [PanelCard: CGRect] = [:]
    static func reduce(value: inout [PanelCard: CGRect], nextValue: () -> [PanelCard: CGRect]) { value.merge(nextValue()) { $1 } }
}

struct Panel: View {
    @EnvironmentObject var m: Model
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Pref.panelCards) private var stored = ""
    @AppStorage(Pref.hardwarePercent) private var hardware = false
    @State private var editing = CommandLine.arguments.contains("--edit")       // for --preview
    @State private var frames: [PanelCard: CGRect] = [:]
    @State private var moving: CardDrag?
    private var dragged: PanelCard? { moving?.card }

    private var cards: [PanelCard] {
        if isPreview {           // not the user's own cards
            let a = CommandLine.arguments
            return PanelLayout.parse(a.firstIndex(of: "--cards").flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } ?? "")
        }
        return PanelLayout.parse(stored)
    }
    /// What can be seen now. While editing, the devices card is there even with nothing plugged in.
    private var shown: [PanelCard] { cards.filter { $0.fits(m) && (editing || $0 != .devices || !m.panelDevices.isEmpty) } }

    private func set(_ new: [PanelCard]) { withAnimation(.snappy(duration: 0.2)) { stored = PanelLayout.text(new) } }

    /// Opens the main window at a page ("settings" is its General page). The panel closes by
    /// itself when a window comes forward.
    private func open(_ section: String) {
        m.section = WindowSection.normalized(section)
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ServiceFix(compact: true)
            PanelAlerts()
            VStack(spacing: 8) {
                ForEach(PanelLayout.rows(shown), id: \.self) { row in
                    HStack(spacing: 8) { ForEach(row) { slot($0) } }
                }
            }
            .coordinateSpace(name: "cards")
            .onPreferenceChange(CardFrames.self) { f in MainActor.assumeIsolated { frames = f } }
            if editing { editor } else { footer }
        }
        .padding(14)
        .frame(width: 320)
        .background { PanelShortcuts(openSettings: { open("settings") }, openWindow: { open("battery") }) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in if !isPreview { editing = false } }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            BigNumber(text: pct(m.shownPercent)).fixedSize()
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    symbolImage(m.headIcon, size: 14).foregroundStyle(m.headColor)
                    Text(m.shortHeadline).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                Text(m.panelLines.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true).minimumScaleFactor(0.85)
                if hardware, let raw = m.rawPercent, raw != m.percent {
                    Text(L("macOS shows %@", pct(m.percent))).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .help(m.macosCalibrating ? L(calibrationExplanation) : m.power == .draining ? L("macOS does this briefly after a limit change.") : m.headline)
    }

    @ViewBuilder private func slot(_ card: PanelCard) -> some View {
        if editing {
            PanelCardView(card: card, open: { _ in }, editing: true)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(dragged == card ? Color.accentColor : Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: dragged == card ? 2 : 1, dash: dragged == card ? [] : [4, 3]))
                        .contentShape(Rectangle())
                        .gesture(drag(card))
                        .contextMenu {
                            Button(L("Move up")) { set(PanelLayout.step(card, -1, in: cards, shown: shown)) }.disabled(card == shown.first)
                            Button(L("Move down")) { set(PanelLayout.step(card, 1, in: cards, shown: shown)) }.disabled(card == shown.last)
                            Divider()
                            Button(L("Remove")) { set(cards.filter { $0 != card }) }
                        }
                        .accessibilityElement().accessibilityLabel(card.title)
                        .accessibilityAction(named: L("Move up")) { set(PanelLayout.step(card, -1, in: cards, shown: shown)) }
                        .accessibilityAction(named: L("Move down")) { set(PanelLayout.step(card, 1, in: cards, shown: shown)) }
                        .accessibilityAction(named: L("Remove")) { set(cards.filter { $0 != card }) }
                }
                .overlay(alignment: .topLeading) {
                    Button { set(cards.filter { $0 != card }) } label: {
                        Image(systemName: "minus.circle.fill").font(.system(size: 17)).symbolRenderingMode(.palette).foregroundStyle(.white, .red)
                            .contentShape(Circle().inset(by: -5))
                    }
                    .buttonStyle(.plain).offset(x: -6, y: -6).help(L("Remove")).accessibilityHidden(true)
                }
                .scaleEffect(dragged == card ? 1.03 : 1)
                .background(GeometryReader { g in Color.clear.preference(key: CardFrames.self, value: [card: g.frame(in: .named("cards"))]) })
                .transition(.opacity)
        } else {
            PanelCardView(card: card, open: open)
        }
    }

    private func drag(_ card: PanelCard) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("cards"))
            .onChanged { d in
                if moving?.card != card { moving = CardDrag(card) }
                if let new = moving?.move(to: d.location, frames: frames, in: cards) { set(new) }
            }
            .onEnded { _ in moving = nil }
    }

    @ViewBuilder private var editor: some View {
        let more = PanelCard.allCases.filter { !cards.contains($0) && $0.fits(m) }
        VStack(alignment: .leading, spacing: 8) {
            if !more.isEmpty {
                Text(L("Add")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Chips(spacing: 6) {
                    ForEach(more) { c in
                        Button { set(cards + [c]) } label: { Label(c.title, systemImage: "plus").font(.caption) }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                }
            }
            Text(L("Drag the cards to reorder them.")).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(L("Reset")) { set(PanelLayout.standard) }.disabled(cards == PanelLayout.standard)
                Spacer()
                Button(L("Done")) { withAnimation(.snappy(duration: 0.2)) { editing = false } }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button { open("battery") } label: { Label(L("Open ChargeSurf…"), systemImage: "macwindow") }
            Spacer()
            Button { withAnimation(.snappy(duration: 0.2)) { editing = true } } label: { Text(L("Edit")) }.help(L("Choose and reorder the cards"))
            Menu {
                Button(L("Settings…")) { open("settings") }
                Divider()
                Button(L("Quit ChargeSurf")) { NSApp.terminate(nil) }
            } label: { Image(systemName: "gearshape") }
                .menuIndicator(.hidden).fixedSize().accessibilityLabel(L("Settings"))
        }
        .buttonStyle(.plain).menuStyle(.button)
        .font(.callout)
        .padding(.horizontal, 2)
    }
}

/// Buttons in lines, as many to a line as fit.
struct Chips: Layout {
    var spacing: CGFloat = 6
    private func place(_ width: CGFloat, _ views: Subviews) -> (CGSize, [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, at: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += line + spacing; line = 0 }
            at.append(CGPoint(x: x, y: y)); x += s.width + spacing; line = max(line, s.height)
        }
        return (CGSize(width: width, height: y + line), at)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? 290, subviews).0 }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(b.width, subviews).1) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
}
