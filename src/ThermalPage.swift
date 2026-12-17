// The Temperature page: how warm the chip, the battery and the SSD are, where they have been, and
// what the fan did. A Mac without a fan shows no fan anywhere; macOS's heat level, which is what
// tells such a Mac to slow down, takes the fan's place.

import Charts
import SwiftUI

func rpm(_ v: Double) -> String { L("%@ rpm", Int((v / 10).rounded() * 10).formatted()) }

struct ThermalTile: View {
    let title: String, value: String
    var tint: Color = .primary
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .card()
        .accessibilityElement(children: .combine)
    }
}

struct ThermalPage: View {
    @EnvironmentObject var m: Model
    @Environment(\.windowShown) private var windowShown
    @AppStorage(Pref.tempUnit) private var tempUnit = ""
    @State private var period = CommandLine.arguments.contains("--month") ? 30 : CommandLine.arguments.contains("--week") ? 7 : 1      // the flags: for --preview

    private func heatLevel(_ n: Int) -> (String, Color) {
        switch n {
        case 1: return (L("Slightly raised"), .primary)
        case 2: return (L("High"), .orange)
        case 3: return (L("Critical"), .red)
        default: return (L("Normal"), .primary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let now = m.thermalNow, now.chip != nil || now.battery != nil {
                current(now)
            } else {
                Text(m.thermalNow == nil ? L("Collecting data…") : L("ChargeSurf can't read this Mac's temperature sensors."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            Picker(L("Period"), selection: $period) {
                Text(L("24 hours")).tag(1)
                Text(L("Week")).tag(7)
                Text(L("Month")).tag(30)
            }
            .pickerStyle(.segmented).labelsHidden()
            ThermalHistoryView(period: period, samples: m.thermal, days: period == 1 ? [] : m.thermalDays(period),
                               hasFan: m.hasFan, noFan: m.fanCount == 0, fahrenheit: useFahrenheit, day: StatsLog.key(Date()))
                .equatable()
        }
        .onAppear { m.thermalPageOpen = windowShown }
        .onChange(of: windowShown) { _, now in m.thermalPageOpen = now }
        .onDisappear { m.thermalPageOpen = false }
    }

    // MARK: Now

    @ViewBuilder private func current(_ r: ThermalReading) -> some View {
        if let c = r.chip {
            HStack(alignment: .center, spacing: 10) {
                BigNumber(text: temp(Int(c.rounded())))
                Text(L("at the chip's hottest spot now")).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        HStack(spacing: 8) {
            if let b = r.battery { ThermalTile(title: L("Battery"), value: temp(b)) }
            if let s = r.ssd { ThermalTile(title: L("SSD"), value: temp(s)) }
            if m.hasFan {
                ThermalTile(title: L("Fan"), value: r.fan.map { $0 > 0 ? rpm($0) : L("Not running") } ?? "–")
            } else if m.fanCount != nil {
                let (name, color) = heatLevel(r.level)
                ThermalTile(title: L("Heat level"), value: name, tint: color)
            }
        }
        if let range = m.fanRange {
            FanControl(range: range)
        } else if m.hasFan, r.fan == 0 {
            Text(L("macOS keeps the fan off while the Mac is cool enough.")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Automatic, a chosen speed or full speed. Only shown on Macs whose fan ChargeSurf can control.
struct FanControl: View {
    @EnvironmentObject var m: Model
    let range: ClosedRange<Double>
    @AppStorage(Pref.fanSpeed) private var speed = 3500.0
    @AppStorage(Pref.fanMinutes) private var minutes = 30

    private enum Choice { case auto, chosen, full }
    private var choice: Choice { m.settings.fanRPM <= 0 ? .auto : m.settings.fanRPM >= Settings.fanMax ? .full : .chosen }
    private var chosen: Double { min(max(speed, range.lowerBound), range.upperBound) }

    private func set(_ c: Choice) { m.setFan(c == .auto ? 0 : c == .full ? Settings.fanMax : Int(chosen), minutes: minutes) }

    private var note: (String, Bool) {
        if choice == .auto { return (L("macOS controls the fan and keeps it off while the Mac is cool enough."), false) }
        switch m.fanState {
        case "busy": return (L("Another app is controlling the fan, so ChargeSurf leaves it alone."), true)
        case "failed", "unsupported": return (L("The fan didn't follow the setting, so macOS controls it again."), true)
        case "raised": return (L("The chip is hot, so the fan runs faster than you chose."), false)
        default: return (L("If the chip gets hot, the fan runs faster by itself. macOS takes over again when you quit ChargeSurf or the Mac sleeps."), false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Fan control")).font(.callout.weight(.semibold))
                Text(L("Experimental")).font(.caption).foregroundStyle(.secondary)
            }
            if m.lacksFanControl {
                HStack {
                    Text(L("ChargeSurf needs a quick update to use this.")).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Update…")) { m.fixService() }.disabled(m.helperBusy)
                }
                if let e = m.helperMessage {
                    Text(e).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Picker(L("Fan control"), selection: Binding(get: { choice }, set: { set($0) })) {
                    Text(L("Automatic")).tag(Choice.auto)
                    Text(L("Chosen speed")).tag(Choice.chosen)
                    Text(L("Maximum")).tag(Choice.full)
                }
                .pickerStyle(.segmented).labelsHidden().disabled(!m.daemonAlive)
                if choice == .chosen {
                    HStack(spacing: 10) {
                        Slider(value: Binding(get: { chosen }, set: { speed = ($0 / 50).rounded() * 50 }), in: range) { editing in
                            m.editing = editing
                            if !editing { set(.chosen) }
                        }
                        .labelsHidden()
                        .accessibilityLabel(L("Fan speed (rpm)")).accessibilityValue(rpm(chosen))
                        Text(rpm(chosen)).font(.callout).monospacedDigit().frame(minWidth: 84, alignment: .trailing)
                    }
                }
                if choice != .auto {
                    HStack {
                        Picker(L("Back to automatic"), selection: Binding(get: { minutes }, set: { minutes = $0; set(choice) })) {
                            ForEach([10, 30, 60, 180], id: \.self) { Text(L("after %@", duration($0))).tag($0) }
                            Text(L("when I change it")).tag(0)
                        }
                        .fixedSize()
                        Spacer()
                        if m.settings.fanUntil > 0 {
                            Text(L("%@ left", duration(Int((Double(m.settings.fanUntil) - Date().timeIntervalSince1970) / 60 + 0.5))))
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .font(.callout)
                }
                let (text, warning) = m.daemonAlive ? note : (L("ChargeSurf isn't running in the background"), true)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if warning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .card()
    }
}

/// The charts and figures of the chosen period. The page itself follows the sensors every few
/// seconds; this part is drawn again only when a new minute has been recorded.
struct ThermalHistoryView: View, Equatable {
    let period: Int, samples: [ThermalSample], days: [DayOf]
    let hasFan: Bool, noFan: Bool, fahrenheit: Bool, day: String

    struct DayOf: Equatable, Identifiable { var id: Date { date }; let date: Date, d: ThermalDay }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.samples.last?.ts == b.samples.last?.ts && a.samples.count == b.samples.count && a.period == b.period && a.days == b.days
            && a.hasFan == b.hasFan && a.noFan == b.noFan && a.fahrenheit == b.fahrenheit && a.day == b.day
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { if period == 1 { lastDay } else { daily } }
    }

    private var chipName: String { L("Chip") }
    private var batteryName: String { L("Battery") }
    /// The legend names only what is in the chart.
    private func sensors(chip: Bool, battery: Bool) -> [(String, Color)] { (chip ? [(chipName, .orange)] : []) + (battery ? [(batteryName, .sea)] : []) }

    /// A number for each stretch of days with a reading.
    private func runs(_ known: [Bool]) -> [Int] {
        var n = 0
        return known.map { if !$0 { n += 1 }; return n }
    }

    private func shown(_ c: Double) -> Double { fahrenheit ? c * 9 / 5 + 32 : c }

    private func moment(_ t: Double) -> String {
        let d = Date(timeIntervalSince1970: t)
        return period == 1 ? d.formatted(date: .omitted, time: .shortened)
            : period == 7 ? d.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            : d.formatted(.dateTime.day().month(.abbreviated))
    }

    // MARK: 24 hours

    @ViewBuilder private var lastDay: some View {
        let end = Date().timeIntervalSince1970, start = end - 86400
        let list = samples.filter { $0.ts > start }
        let points = list.points(after: start, bin: 300)
        if points.count >= 2 {
            let span = Date(timeIntervalSince1970: start)...Date(timeIntervalSince1970: end)
            let ticks = hourTicks(span)
            let shown24 = sensors(chip: points.contains { $0.chip != nil }, battery: points.contains { $0.battery != nil })
            Chart(points) { p in
                let t = Date(timeIntervalSince1970: p.ts)
                if let c = p.chip {
                    LineMark(x: .value("Time", t), y: .value("Temperature", shown(c)), series: .value("Line", "chip \(p.run)"))
                        .foregroundStyle(by: .value("Sensor", chipName))
                }
                if let b = p.battery {
                    LineMark(x: .value("Time", t), y: .value("Temperature", shown(b)), series: .value("Line", "battery \(p.run)"))
                        .foregroundStyle(by: .value("Sensor", batteryName))
                }
            }
            .chartForegroundStyleScale(domain: shown24.map(\.0), range: shown24.map(\.1))
            .chartLegend(position: .top, alignment: .leading, spacing: 6)
            .chartXScale(domain: span)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis { AxisMarks(values: ticks) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
            .chartYAxis { degrees }
            .frame(height: 150)
            .accessibilityLabel(L("Temperature, last 24 hours"))
            if hasFan {
                Text(L("Fan speed (rpm)")).font(.caption).foregroundStyle(.secondary)
                Chart(points) { p in
                    RectangleMark(xStart: .value("Start", Date(timeIntervalSince1970: p.ts - 150)), xEnd: .value("End", Date(timeIntervalSince1970: p.ts + 150)),
                                  yStart: .value("Speed", 0.0), yEnd: .value("Speed", p.fan ?? 0))
                        .foregroundStyle(Color.sea)
                }
                .chartXScale(domain: span)
                .chartYScale(domain: 0...max(1000, (points.compactMap(\.fan).max() ?? 0) * 1.1))
                .chartXAxis { AxisMarks(values: ticks) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                        AxisGridLine()
                        AxisValueLabel { if let n = v.as(Double.self) { DayChart.scale("\(Int(n))") } }
                    }
                }
                .frame(height: 76)
                .accessibilityLabel(L("Fan speed, last 24 hours"))
            }
        } else {
            Text(L("The chart appears after about ten minutes.")).font(.callout).foregroundStyle(.secondary).padding(.vertical, 8)
        }
        let total = list.reduce(into: ThermalDay()) { $0.add($1) }
        figures(total, runs: FanRuns.of(list))
        note(macRecord: false)
    }

    private func hourTicks(_ span: ClosedRange<Date>) -> [Date] {
        let cal = Calendar.current
        guard var t = cal.nextDate(after: span.lowerBound.addingTimeInterval(1800), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) else { return [] }
        var r: [Date] = []
        while t < span.upperBound.addingTimeInterval(-2700) {
            if cal.component(.hour, from: t) % 4 == 0 { r.append(t) }
            t.addTimeInterval(3600)
        }
        return r
    }

    private var degrees: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
            AxisGridLine()
            AxisValueLabel { if let n = v.as(Double.self) { DayChart.scale("\(Int(n))°") } }
        }
    }

    // MARK: Week and month

    @ViewBuilder private var daily: some View {
        let today = Calendar.current.startOfDay(for: Date())
        let all = days
        let span = (all.first?.date ?? today)...(Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today)
        let total = all.reduce(into: ThermalDay()) { $0.add($1.d) }
        // A line joins days in a row; a day without a reading breaks it.
        let chipRuns = runs(all.map { $0.d.chipMax != nil }), batteryRuns = runs(all.map { $0.d.batteryMax != nil })
        if total.chipMax != nil || total.batteryMax != nil {
            let shownDays = sensors(chip: total.chipMax != nil, battery: total.batteryMax != nil)
            Text(L("Highest of each day")).font(.callout.weight(.semibold))
            Chart(Array(all.enumerated()), id: \.offset) { i, x in
                if let c = x.d.chipMax {
                    LineMark(x: .value("Day", x.date, unit: .day), y: .value("Temperature", shown(c)), series: .value("Line", "chip \(chipRuns[i])")).foregroundStyle(by: .value("Sensor", chipName))
                    PointMark(x: .value("Day", x.date, unit: .day), y: .value("Temperature", shown(c))).foregroundStyle(by: .value("Sensor", chipName)).symbolSize(20)
                }
                if let b = x.d.batteryMax {
                    LineMark(x: .value("Day", x.date, unit: .day), y: .value("Temperature", shown(b)), series: .value("Line", "battery \(batteryRuns[i])")).foregroundStyle(by: .value("Sensor", batteryName))
                    PointMark(x: .value("Day", x.date, unit: .day), y: .value("Temperature", shown(b))).foregroundStyle(by: .value("Sensor", batteryName)).symbolSize(20)
                }
            }
            .chartForegroundStyleScale(domain: shownDays.map(\.0), range: shownDays.map(\.1))
            .chartLegend(position: .top, alignment: .leading, spacing: 6)
            .chartXScale(domain: span)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis { DayChart.axis(period) }
            .chartYAxis { degrees }
            .frame(height: 150)
            .accessibilityLabel(L("Highest temperature of each day"))
            if hasFan, total.fanOn != nil {
                Text(L("Hours the fan ran")).font(.callout.weight(.semibold))
                Chart(all, id: \.date) { x in
                    BarMark(x: .value("Day", x.date, unit: .day), y: .value("Hours", (x.d.fanOn ?? 0) / 3600)).foregroundStyle(Color.sea)
                        .accessibilityValue(hours(x.d.fanOn ?? 0))
                }
                .chartXScale(domain: span)
                .chartYScale(domain: 0...max(1, all.compactMap(\.d.fanOn).max().map { $0 / 3600 * 1.1 } ?? 1))
                .chartXAxis { DayChart.axis(period) }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                        AxisGridLine()
                        AxisValueLabel { if let h = v.as(Double.self) { DayChart.scale(L("%@ h", h.formatted(.number.precision(.fractionLength(0...1))))) } }
                    }
                }
                .frame(height: 90)
                .accessibilityLabel(L("Hours the fan ran"))
            }
        } else {
            Text(L("Collecting data…")).font(.callout).foregroundStyle(.secondary).padding(.vertical, 8)
        }
        // The minutes are kept for a week, so the starts are not known for a month.
        figures(total, runs: period == 7 ? FanRuns.of(samples) : nil)
        note(macRecord: all.contains { $0.d.secs == 0 && $0.d.batteryMax != nil })
    }

    // MARK: Figures

    @ViewBuilder private func figures(_ d: ThermalDay, runs: FanRuns?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let v = d.chipMax, let t = d.chipMaxAt { row(L("Chip, highest"), temp(Int(v.rounded())) + " · " + moment(t)) }
            if let v = d.batteryMax, let t = d.batteryMaxAt { row(L("Battery, highest"), temp(v) + " · " + moment(t)) }
            if d.secs > 0 { row(L("Battery at %@ or more", temp(Int(ThermalDay.warmBattery))), time(d.batteryWarm)) }
            if d.secs > 0, d.hot >= 60 || noFan { row(L("High heat level"), time(d.hot)) }
        }
        if hasFan, let on = d.fanOn {
            VStack(alignment: .leading, spacing: 4) {
                row(L("Fan ran"), time(on))
                if let avg = d.fanAverage { row(L("Average speed while it ran"), rpm(avg)) }
                if let top = d.fanMax, top > 0 { row(L("Highest speed"), rpm(top)) }
                if let runs, runs.starts > 0 { row(L("Times it came on"), runs.starts.formatted()) }
                if let t = runs?.onAt { row(L("Chip when it came on, on average"), temp(Int(t.rounded()))) }
                if let t = runs?.offAt { row(L("Chip when it went off, on average"), temp(Int(t.rounded()))) }
            }
        }
        if noFan {
            Text(L("At a high heat level, macOS slows the Mac down to cool it."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        Row(title: title) { Text(value).monospacedDigit() }.accessibilityElement(children: .combine)
    }

    private func time(_ seconds: Double) -> String { seconds < 30 ? L("none") : duration(Int((seconds / 60).rounded())) }

    private func note(macRecord: Bool) -> some View {
        Text(L("Recorded while ChargeSurf runs and kept only on this Mac.")
             + (macRecord ? " " + L("Battery temperatures from days without a recording come from macOS's own battery record.") : ""))
            .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
