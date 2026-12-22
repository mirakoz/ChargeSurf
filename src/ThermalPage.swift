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
    @ViewState private var period = CommandLine.arguments.contains("--month") ? 30 : CommandLine.arguments.contains("--week") ? 7 : 1      // the flags: for --preview

    private func heatLevel(_ n: Int) -> (String, Color) {
        switch n {
        case 1: return (L("Slightly raised"), .primary)
        case 2: return (L("High"), .orange)
        case 3: return (L("Critical"), .red)
        default: return (L("Normal"), .primary)
        }
    }

    var body: some View {
        let known = m.thermalNow.map { $0.chip != nil || $0.battery != nil } ?? false
        VStack(alignment: .leading, spacing: 14) {
            if let now = m.thermalNow, known {
                headline(now)
            } else {
                Text(m.thermalNow == nil ? L("Collecting data…") : L("ChargeSurf can't read this Mac's temperature sensors."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Picker(L("Period"), selection: $period) {
                Text(L("24 hours")).tag(1)
                Text(L("Week")).tag(7)
                Text(L("Month")).tag(30)
            }
            .pickerStyle(.segmented).labelsHidden()
            history(.battery)
            Divider()
            if let now = m.thermalNow, known { tiles(now) }
            history(.chip)
            if m.hasFan {
                Divider()
                if let range = m.fanRange {
                    FanControl(range: range)
                } else if m.thermalNow?.fan == 0 {
                    Text(L("macOS keeps the fan off while the Mac is cool enough.")).font(.caption).foregroundStyle(.secondary)
                }
                history(.fan)
            }
            history(.note)
        }
        .onAppear { m.thermalPageOpen = windowShown }
        .onChange(of: windowShown) { _, now in m.thermalPageOpen = now }
        .onDisappear { m.thermalPageOpen = false }
    }

    private func history(_ part: ThermalHistoryView.Part) -> some View {
        let heat = m.settings.heatEnabled && !m.settings.disabled
        return ThermalHistoryView(part: part, period: period, samples: m.thermal, days: period == 1 ? [] : m.thermalDays(period),
                                  hasFan: m.hasFan, noFan: m.fanCount == 0, fahrenheit: useFahrenheit, day: StatsLog.key(Date()),
                                  pause: heat ? m.settings.heatStop : nil, resume: heat ? m.settings.heatResume : nil,
                                  cooling: part == .battery ? m.coolingBreak(days: period) : nil)
            .equatable()
    }

    // MARK: Now

    /// The battery first: charging stops and starts by its temperature.
    @ViewBuilder private func headline(_ r: ThermalReading) -> some View {
        if let b = r.battery {
            let cooling = m.state == "heat_protection"
            HStack(alignment: .center, spacing: 10) {
                BigNumber(text: temp(b)).foregroundStyle(cooling || (m.settings.heatEnabled && b >= Double(m.settings.heatStop)) ? .orange : .primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Battery, now")).font(.callout.weight(.semibold))
                    Text(m.settings.disabled ? L("ChargeSurf is paused") : !m.settings.heatEnabled ? L("Heat protection is off")
                         : cooling ? L("Charging resumes at %@", temp(m.settings.heatResume)) : L("Charging pauses at %@", temp(m.settings.heatStop)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func tiles(_ r: ThermalReading) -> some View {
        HStack(spacing: 8) {
            if let c = r.chip { ThermalTile(title: L("Chip, hottest spot"), value: temp(Int(c.rounded()))) }
            if let s = r.ssd { ThermalTile(title: L("SSD"), value: temp(s)) }
            if m.hasFan {
                ThermalTile(title: L("Fan"), value: r.fan.map { $0 > 0 ? rpm($0) : L("Not running") } ?? "–")
            } else if m.fanCount != nil {
                let (name, color) = heatLevel(r.level)
                ThermalTile(title: L("Heat level"), value: name, tint: color)
            }
        }
    }
}

extension Model {
    /// Seconds of cooling breaks in the period; nil when nothing was recorded.
    func coolingBreak(days: Int) -> Double? {
        if days == 1 {
            let all = ChargeLine.totals(lineParts(days: 1)).filter { $0.state != ChargeLine.unknown }
            return all.isEmpty ? nil : all.first { $0.state == "heat_protection" }?.secs ?? 0
        }
        let d = StatsSummary(stats, days: days)
        return d.adapter + d.battery > 0 ? d.days.reduce(0) { $0 + ($1.d.heat ?? 0) } : nil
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
    enum Part { case battery, chip, fan, note }
    let part: Part
    let period: Int, samples: [ThermalSample], days: [DayOf]
    let hasFan: Bool, noFan: Bool, fahrenheit: Bool, day: String
    let pause: Int?, resume: Int?          // °C; nil when the battery's temperature doesn't pause charging
    let cooling: Double?

    struct DayOf: Equatable, Identifiable { var id: Date { date }; let date: Date, d: ThermalDay }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.samples.last?.ts == b.samples.last?.ts && a.samples.count == b.samples.count && a.period == b.period && a.days == b.days
            && a.hasFan == b.hasFan && a.noFan == b.noFan && a.fahrenheit == b.fahrenheit && a.day == b.day && a.part == b.part
            && a.pause == b.pause && a.resume == b.resume && a.cooling.map { Int($0 / 60) } == b.cooling.map { Int($0 / 60) }
    }

    private var recent: [ThermalSample] { let start = Date().timeIntervalSince1970 - 86400; return samples.filter { $0.ts > start } }
    private var total: ThermalDay {
        period == 1 ? recent.reduce(into: ThermalDay()) { $0.add($1) } : days.reduce(into: ThermalDay()) { $0.add($1.d) }
    }

    var body: some View {
        switch part {
        case .battery, .chip: sensor
        case .fan: VStack(alignment: .leading, spacing: 10) { fan }
        case .note: note(macRecord: days.contains { $0.d.secs == 0 && $0.d.batteryMax != nil })
        }
    }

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

    // MARK: Battery and chip

    private struct Mark: Identifiable { var id: Double { at.timeIntervalSince1970 }; let at: Date, value: Double, run: Int }

    /// The averages of the last day, or the highest of each day.
    private var marks: [Mark] {
        if period == 1 {
            return recent.points(after: Date().timeIntervalSince1970 - 86400, bin: 300).compactMap { p in
                (part == .battery ? p.battery : p.chip).map { Mark(at: Date(timeIntervalSince1970: p.ts), value: shown($0), run: p.run) }
            }
        }
        let values = days.map { part == .battery ? $0.d.batteryMax : $0.d.chipMax }, run = runs(values.map { $0 != nil })
        return zip(days, values).enumerated().compactMap { i, x in x.1.map { v in
            Mark(at: Calendar.current.date(byAdding: .hour, value: 12, to: x.0.date) ?? x.0.date, value: shown(v), run: run[i])
        } }
    }

    private var span: ClosedRange<Date> {
        let now = Date(), today = Calendar.current.startOfDay(for: now)
        return period == 1 ? now.addingTimeInterval(-86400)...now
            : (days.first?.date ?? today)...(Calendar.current.date(byAdding: .day, value: 1, to: today) ?? now)
    }

    @ViewBuilder private var sensor: some View {
        let marks = marks, battery = part == .battery, total = total
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(battery ? (period == 1 ? L("Battery") : L("Battery, highest of each day")) : (period == 1 ? L("Chip") : L("Chip, highest of each day")))
                    .font(.callout.weight(.semibold)).foregroundStyle(Color.primary)
                Spacer(minLength: 8)
                if battery, let pause, let resume {          // the key to the two lines in the chart
                    key([], .orange); Text(L("pauses at %@", temp(pause)))
                    key([3, 2], .secondary).padding(.leading, 6); Text(L("resumes at %@", temp(resume)))
                }
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            if marks.count >= 2 {
                if battery { batteryChart(marks) } else { chipChart(marks) }
            } else {
                Text(period == 1 ? L("The chart appears after about ten minutes.") : L("Collecting data…")).font(.callout).foregroundStyle(.secondary).padding(.vertical, 8)
            }
            VStack(alignment: .leading, spacing: 4) {
                if battery {
                    if let v = total.batteryMax, let t = total.batteryMaxAt { row(L("Highest"), temp(v) + " · " + moment(t)) }
                    if total.secs > 0 { row(L("Battery at %@ or more", temp(Int(ThermalDay.warmBattery))), time(total.batteryWarm)) }
                    if let c = cooling { row(L("Cooling break"), time(c)) }
                } else {
                    if let v = total.chipMax, let t = total.chipMaxAt { row(L("Highest"), temp(Int(v.rounded())) + " · " + moment(t)) }
                    if total.secs > 0, total.hot >= 60 || noFan { row(L("High heat level"), time(total.hot)) }
                }
            }
            if !battery, noFan {
                Text(L("At a high heat level, macOS slows the Mac down to cool it."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func key(_ dash: [CGFloat], _ color: Color) -> some View {
        Path { $0.move(to: CGPoint(x: 0, y: 1)); $0.addLine(to: CGPoint(x: 14, y: 1)) }
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, dash: dash)).frame(width: 14, height: 2)
    }

    /// The battery on a scale of its own, with the temperatures at which charging pauses and resumes.
    private func batteryChart(_ marks: [Mark]) -> some View {
        let values = marks.map(\.value), limit = pause.map { shown(Double($0)) }, again = resume.map { shown(Double($0)) }
        let step = fahrenheit ? 2.0 : 1.0
        let low = min(values.min() ?? 20, again.map { $0 - 6 * step } ?? .infinity) - step, high = max(values.max() ?? 35, limit ?? 0) + 2 * step
        return Chart {
            if let limit {
                RectangleMark(yStart: .value("Limit", limit), yEnd: .value("Top", high)).foregroundStyle(Color.orange.opacity(0.13))
                RuleMark(y: .value("Limit", limit)).foregroundStyle(Color.orange).lineStyle(StrokeStyle(lineWidth: 1))
            }
            if let again {
                RuleMark(y: .value("Resume", again)).foregroundStyle(Color.secondary.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            ForEach(marks) { p in
                LineMark(x: .value("Time", p.at), y: .value("Temperature", p.value), series: .value("Line", p.run)).foregroundStyle(Color.orbit)
                if period != 1 {
                    PointMark(x: .value("Time", p.at), y: .value("Temperature", p.value))
                        .foregroundStyle(p.value >= limit ?? .infinity ? Color.orange : Color.orbit).symbolSize(20)
                }
            }
        }
        .chartXScale(domain: span).chartYScale(domain: low...high)
        .chartXAxis { axis }.chartYAxis { degrees }
        .chartPlotStyle { $0.clipped() }
        .frame(height: 160)
        .accessibilityLabel(period == 1 ? L("Battery temperature, last 24 hours") : L("Battery, highest of each day"))
    }

    private func chipChart(_ marks: [Mark]) -> some View {
        let values = marks.map(\.value), low = (((values.min() ?? 30) - 3) / 10).rounded(.down) * 10, high = (((values.max() ?? 90) + 3) / 10).rounded(.up) * 10
        return Chart(marks) { p in
            LineMark(x: .value("Time", p.at), y: .value("Temperature", p.value), series: .value("Line", p.run)).foregroundStyle(Color.gray)
            if period != 1 { PointMark(x: .value("Time", p.at), y: .value("Temperature", p.value)).foregroundStyle(Color.gray).symbolSize(20) }
        }
        .chartXScale(domain: span).chartYScale(domain: low...high)
        .chartXAxis { axis }.chartYAxis { degrees }
        .frame(height: 100)
        .accessibilityLabel(period == 1 ? L("Chip temperature, last 24 hours") : L("Chip, highest of each day"))
    }

    @AxisContentBuilder private var axis: some AxisContent {
        if period == 1 { AxisMarks(values: hourTicks(span)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour(), anchor: .top) } } else { DayChart.axis(period) }
    }

    // MARK: Fan

    @ViewBuilder private var fan: some View {
        let total = total
        if period == 1 {
            let points = recent.points(after: Date().timeIntervalSince1970 - 86400, bin: 300)
            if points.count >= 2 {
                Text(L("Fan speed (rpm)")).font(.caption).foregroundStyle(.secondary)
                Chart(points) { p in
                    RectangleMark(xStart: .value("Start", Date(timeIntervalSince1970: p.ts - 150)), xEnd: .value("End", Date(timeIntervalSince1970: p.ts + 150)),
                                  yStart: .value("Speed", 0.0), yEnd: .value("Speed", p.fan ?? 0))
                        .foregroundStyle(Color.orbit)
                }
                .chartXScale(domain: span)
                .chartYScale(domain: 0...max(1000, (points.compactMap(\.fan).max() ?? 0) * 1.1))
                .chartXAxis { axis }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                        AxisGridLine()
                        AxisValueLabel { if let n = v.as(Double.self) { DayChart.scale("\(Int(n))") } }
                    }
                }
                .frame(height: 76)
                .accessibilityLabel(L("Fan speed, last 24 hours"))
            }
        } else if total.fanOn != nil {
            Text(L("Hours the fan ran")).font(.callout.weight(.semibold))
            Chart(days, id: \.date) { x in
                BarMark(x: .value("Day", x.date, unit: .day), y: .value("Hours", (x.d.fanOn ?? 0) / 3600)).foregroundStyle(Color.orbit)
                    .accessibilityValue(hours(x.d.fanOn ?? 0))
            }
            .chartXScale(domain: span)
            .chartYScale(domain: 0...max(1, days.compactMap(\.d.fanOn).max().map { $0 / 3600 * 1.1 } ?? 1))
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
        // The minutes are kept for a week, so the starts are not known for a month.
        let runs = period == 30 ? nil : FanRuns.of(period == 1 ? recent : samples)
        if let on = total.fanOn {
            VStack(alignment: .leading, spacing: 4) {
                row(L("Fan ran"), time(on))
                if let avg = total.fanAverage { row(L("Average speed while it ran"), rpm(avg)) }
                if let top = total.fanMax, top > 0 { row(L("Highest speed"), rpm(top)) }
                if let runs, runs.starts > 0 { row(L("Times it came on"), runs.starts.formatted()) }
                if let t = runs?.onAt { row(L("Chip when it came on, on average"), temp(Int(t.rounded()))) }
                if let t = runs?.offAt { row(L("Chip when it went off, on average"), temp(Int(t.rounded()))) }
            }
        }
    }

    // MARK: Pieces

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
