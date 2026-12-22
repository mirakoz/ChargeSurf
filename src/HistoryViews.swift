// The parts of the History page that tell about time: the day's line, and the card to share.

import SwiftUI

// MARK: - The line

/// The battery level as a line, in the color of what ChargeSurf was doing, over the charge range.
/// The height is the battery: the bottom is empty, the top is full.
struct ChargeLineChart: View {
    let parts: [ChargeLine.Part], start: Double, end: Double, lower: Int, upper: Int
    var week = false
    var height: CGFloat = 170
    private let hc = HighContrast()

    static func color(_ state: String) -> Color {
        state == ChargeLine.unknown ? .gray.opacity(0.55) : state == "battery" ? .gray : Mode.color(state)
    }
    static func name(_ state: String) -> String { state == ChargeLine.unknown ? L("Not recorded") : Mode.name(state) }

    /// Day: every fourth hour. Week: each midnight, with the day's name in the middle of the day.
    private var ticks: [(line: Double, label: Double, text: String)] {
        let cal = Calendar.current
        var out: [(line: Double, label: Double, text: String)] = []
        if week {
            var day = cal.startOfDay(for: Date(timeIntervalSince1970: start))
            while day.timeIntervalSince1970 < end {
                guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
                let a = max(day.timeIntervalSince1970, start), b = min(next.timeIntervalSince1970, end)
                out.append((day.timeIntervalSince1970, (a + b) / 2, b - a > 43200 ? day.formatted(.dateTime.weekday(.abbreviated)) : ""))
                day = next
            }
        } else {
            var t = cal.nextDate(after: Date(timeIntervalSince1970: start), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? .distantFuture
            while t.timeIntervalSince1970 < end {
                let s = t.timeIntervalSince1970
                if cal.component(.hour, from: t) % 4 == 0 { out.append((s, s, s - start > 2400 && end - s > 2400 ? t.formatted(.dateTime.hour()) : "")) }
                t.addTimeInterval(3600)
            }
        }
        return out
    }

    var body: some View {
        Canvas { ctx, size in
            let left: CGFloat = 40, top: CGFloat = 8, bottom = size.height - 18, right = size.width - 2
            func x(_ t: Double) -> CGFloat { left + (right - left) * CGFloat((t - start) / (end - start)) }
            func y(_ p: Double) -> CGFloat { bottom - (bottom - top) * CGFloat(p / 100) }
            func text(_ s: String, _ color: Color = .secondary, weight: Font.Weight = .regular) -> GraphicsContext.ResolvedText {
                ctx.resolve(Text(s).font(.caption2.weight(weight)).monospacedDigit().foregroundStyle(color))
            }
            func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ style: StrokeStyle = StrokeStyle(lineWidth: 0.5)) {
                ctx.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(color), style: style)
            }
            let grid = Color.primary.opacity(hc.on ? 0.4 : 0.15)

            ctx.fill(Path(CGRect(x: left, y: y(Double(upper)), width: right - left, height: y(Double(lower)) - y(Double(upper)))),
                     with: .color(.orbit.opacity(hc.on ? 0.25 : 0.13)))
            for t in ticks where t.line >= start { line(CGPoint(x: x(t.line), y: top), CGPoint(x: x(t.line), y: bottom), grid) }
            for t in ticks where !t.text.isEmpty { ctx.draw(text(t.text), at: CGPoint(x: x(t.label), y: size.height - 6)) }
            for p in [0.0, 100] { line(CGPoint(x: left, y: y(p)), CGPoint(x: right, y: y(p)), grid) }
            // The range's own numbers first; empty and full only where they don't touch them.
            var marks = [upper] + (y(Double(lower)) - y(Double(upper)) >= 11 ? [lower] : [])
            for p in [100, 0] where marks.allSatisfy({ abs(y(Double($0)) - y(Double(p))) >= 11 }) { marks.append(p) }
            for p in marks {
                ctx.draw(text(pct(p), [lower, upper].contains(p) ? .primary : .secondary), at: CGPoint(x: left - 5, y: y(Double(p))), anchor: .trailing)
            }

            for p in parts {
                var path = Path()
                for (i, q) in p.points.enumerated() {
                    let at = CGPoint(x: x(q.ts), y: y(q.percent))
                    if i == 0 { path.move(to: at) } else { path.addLine(to: at) }
                }
                let known = p.state != ChargeLine.unknown
                ctx.stroke(path, with: .color(Self.color(p.state)),
                           style: StrokeStyle(lineWidth: known ? 2.5 : 1.5, lineCap: known ? .round : .butt, lineJoin: .round, dash: known ? [] : [3, 3]))
            }
            if let l = parts.last, let q = l.points.last {
                let dot = CGRect(x: x(q.ts) - 6, y: y(q.percent) - 4, width: 8, height: 8)
                ctx.fill(Path(ellipseIn: dot), with: .color(Self.color(l.state)))
            }

            // Names on the line, where a part is long enough for its own; a cooling break is short
            // and worth one anyway, if nothing is in the way.
            guard !week else { return }
            var taken: [CGRect] = []
            func level(_ a: CGFloat, _ b: CGFloat) -> ClosedRange<CGFloat> {
                let ys = parts.flatMap(\.points).filter { x($0.ts) >= a - 12 && x($0.ts) <= b + 12 }.map { y($0.percent) }
                return (ys.min() ?? top)...(ys.max() ?? bottom)
            }
            for p in parts.sorted(by: { ($0.state == "heat_protection" ? 1 : 0, -$0.secs) < ($1.state == "heat_protection" ? 1 : 0, -$1.secs) })
            where p.state != ChargeLine.unknown {
                let t = text(Self.name(p.state), p.state == "battery" ? .secondary : Self.color(p.state), weight: .semibold), s = t.measure(in: size)
                let short = p.state == "heat_protection"
                guard short || x(p.to) - x(p.from) >= s.width + 6 else { continue }
                let mid = min(max((x(p.from) + x(p.to)) / 2, left + s.width / 2 + 2), right - s.width / 2 - 2)
                let near = level(mid - s.width / 2, mid + s.width / 2)
                for at in [near.lowerBound - 9, near.upperBound + 9] {
                    let box = CGRect(x: mid - s.width / 2, y: at - s.height / 2, width: s.width, height: s.height)
                    guard box.minY >= 0, box.maxY <= bottom, !taken.contains(where: { $0.insetBy(dx: -4, dy: -1).intersects(box) }) else { continue }
                    ctx.draw(t, in: box); taken.append(box)
                    break
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(week ? L("Battery level, last 7 days") : L("Battery level, last 24 hours"))
        .accessibilityValue(ChargeLine.totals(parts).map { "\(Self.name($0.state)), \(duration(Int($0.secs / 60)))" }.joined(separator: "; "))
    }
}

/// How long each state lasted, in its color; also the chart's key.
struct ChargeLineTotals: View {
    let parts: [ChargeLine.Part]
    var times = true
    var body: some View {
        Chips(spacing: 12) {
            ForEach(ChargeLine.totals(parts).filter { $0.secs >= 60 }, id: \.state) { t in
                HStack(spacing: 5) {
                    Circle().fill(ChargeLineChart.color(t.state)).frame(width: 7, height: 7)
                    Text(ChargeLineChart.name(t.state)).foregroundStyle(.secondary)
                    if times { Text(duration(Int(t.secs / 60))).monospacedDigit() }
                }
                .font(.caption).fixedSize()
            }
        }
        .accessibilityHidden(true)            // the chart says the same
    }
}

// MARK: - The card to share

/// The image people share. The card is the battery: its bottom is empty and its top is full, with
/// the time near 100% on top and the charge range where it is.
struct ShareCard: View {
    let summary: StatsSummary, period: Int, lower: Int, upper: Int, health: Int?
    static let side: CGFloat = 360

    private func y(_ p: Double) -> CGFloat { Self.side * CGFloat(1 - p / 100) }

    private var kept: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("%@ between %@ and %@", hours(summary.inRange), pct(lower), pct(upper))).font(.system(size: 21, weight: .bold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(L("%@ of plugged-in time", pct(summary.inRangeShare ?? 0))).font(.system(size: 13, weight: .medium)).opacity(0.85)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(period == 7 ? L("This week, plugged in for %@", hours(summary.adapter)) : L("Last 30 days, plugged in for %@", hours(summary.adapter)))
            if let health { Text(L("Battery health %@", pct(health))) }
        }
        .font(.system(size: 13, weight: .medium)).opacity(0.85).lineLimit(1).minimumScaleFactor(0.7)
    }

    private var sender: some View {
        HStack(spacing: 6) {
            symbolImage(SailMark.name, size: 16)
            Text("ChargeSurf").font(.system(size: 13, weight: .semibold))
            Spacer()
            Text("mirakoz.github.io/ChargeSurf").font(.system(size: 11)).opacity(0.65)
        }
    }

    var body: some View {
        let top = y(Double(upper)), band = y(Double(lower)) - top
        let sun = upper < 94 ? y(95) : 0                       // a range that reaches the top leaves no strip
        let inside = band >= 52                                // the numbers fit in the range
        let above = !inside && Self.side - (top + band) < 150  // ... or go under it, or over it
        ZStack(alignment: .topLeading) {
            Color(red: 0.05, green: 0.09, blue: 0.17)
            if sun > 0 {
                Color(white: 0.86).frame(height: sun)
                Text(L("%@ near 100%%", hours(summary.high))).font(.system(size: 11, weight: .semibold)).foregroundStyle(.black.opacity(0.8))
                    .frame(height: sun).padding(.leading, 22)
            }
            Color(red: 0.62, green: 0.86, blue: 0.94).frame(height: band).offset(y: top)
            if inside { kept.foregroundStyle(Color(red: 0.04, green: 0.17, blue: 0.27)).padding(.horizontal, 22).frame(height: band).offset(y: top) }
            VStack(alignment: .leading, spacing: 12) {
                let low = Self.side - (top + band) >= 100      // room under the range
                if low && !above { Color.clear.frame(height: top + band) } else { Color.clear.frame(height: sun + 6) }
                if !inside { kept }
                about
                Spacer(minLength: 0)
                if low { sender }
            }
            .padding(.horizontal, 22).padding(.vertical, 18).frame(height: Self.side)
            if Self.side - (top + band) < 100 { sender.padding(.horizontal, 22).offset(y: min(top + band + 14, Self.side - 34)) }
        }
        .foregroundStyle(.white)
        .frame(width: Self.side, height: Self.side)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    /// A 3x PNG-ready image of the card, for sharing or copying.
    @MainActor func image() -> NSImage? {
        let r = ImageRenderer(content: self.environment(\.colorScheme, .dark))
        r.scale = 3
        return r.nsImage
    }
}
