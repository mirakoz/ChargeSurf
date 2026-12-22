// Achievements on the History page: four that go on for years, each with a card to share.
//
// Counted from the recorded days (StatsLog); nothing here is an estimate, and nothing leaves the Mac
// unless its owner shares a card.

import SwiftUI

/// "15 days" in the app's language, with its plurals; whole years as years.
func dayCount(_ n: Int) -> String {
    let f = DateComponentsFormatter()
    var cal = Calendar(identifier: .gregorian); cal.locale = Locale(identifier: appLanguage)
    f.calendar = cal; f.unitsStyle = .full
    let years = n >= 365 && n % 365 == 0
    f.allowedUnits = years ? [.year] : [.day]
    return f.string(from: years ? DateComponents(year: n / 365) : DateComponents(day: n)) ?? "\(n)"
}

struct BatteryRecord {
    enum Kind: String, CaseIterable, Sendable { case health, held, streak, cycle }
    struct Entry: Identifiable { var id: String { title + (detail ?? "") }; let day: Date, title: String, detail: String? }

    var entries: [Entry] = []          // what was reached when, oldest first
    var held = 0.0                     // plugged in and inside the range, in all
    var streak = 0, run = 0            // days in a row in the range: the longest, and the one going on
    var cycles: Int?, health: Int?     // the last readings
    var onOneCycle = 0, onThisCycle = 0        // days with one cycle count: the most, and so far
    private var allDays = ("", ""), streakDays = ("", ""), cycleDays = ("", "")       // from, to

    static let dayGoals = [1, 7, 30, 100, 200, 365, 730, 1095, 1825, 3650]
    static let streakGoals = [7, 30, 100, 200, 365, 730, 1095, 1825]
    static let cycleGoals = [50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 1000, 1500]
    static let oneCycleGoals = [7, 14, 30, 60, 90, 180, 365]

    static func title(_ k: Kind) -> String {
        switch k {
        case .health: return L("Battery health")
        case .held: return L("Held in the range")
        case .streak: return L("Days in a row in the range")
        case .cycle: return L("Longest on one cycle")
        }
    }

    init(_ stats: [String: DayStats]) {
        var cooled = false, runStart = "", cycleStart = "", cycleDay = 0, first = "", last = ""
        func reached(_ goals: [Int], _ before: Int, _ now: Int, _ key: String, _ kind: Kind, _ detail: (Int) -> String) {
            guard now > before else { return }
            for g in goals where before < g && now >= g { entries.append(Entry(day: Self.date(key), title: Self.title(kind), detail: detail(g))) }
        }
        for k in stats.keys.sorted() {
            // Days filled in from macOS's record have a charged percent but no counted time.
            guard let d = stats[k], d.adapter + d.battery > 0, let day = Self.number(k) else { continue }
            if first.isEmpty { first = k }
            last = k
            let before = Int(held / 24)
            held += d.inRange / 3600
            reached(Self.dayGoals, before, Int(held / 24), k, .held, dayCount)
            if d.adapter >= 1800 {         // days with less time on the adapter say nothing
                run = d.inRange / d.adapter >= 0.8 ? run + 1 : 0
                if run == 1 { runStart = k }
                reached(Self.streakGoals, streak, run, k, .streak, dayCount)
                if run > streak { streak = run; streakDays = (runStart, k) }
            }
            if let h = d.health { health = h }
            if let c = d.cycles {
                if let old = cycles, c > old { reached(Self.cycleGoals, old, c, k, .health) { "\(pct(health ?? 100)), \(L("%d cycles", $0))" } }
                if c != cycles { cycleStart = k; cycleDay = day }
                cycles = c
                onThisCycle = day - cycleDay
                reached(Self.oneCycleGoals, onOneCycle, onThisCycle, k, .cycle, dayCount)
                if onThisCycle > onOneCycle { onOneCycle = onThisCycle; cycleDays = (cycleStart, k) }
            }
            if !cooled, let h = d.heat, h >= 60 {
                cooled = true
                entries.append(Entry(day: Self.date(k), title: L("First cooling break"), detail: duration(Int(h / 60))))
            }
        }
        allDays = (first, last)
    }

    /// Days since a fixed one, from "yyyy-MM-dd"; dates are made only for what is shown.
    private static func number(_ key: String) -> Int? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        let y = p[1] <= 2 ? p[0] - 1 : p[0], m = (p[1] + 9) % 12
        return 365 * y + y / 4 - y / 100 + y / 400 + (153 * m + 2) / 5 + p[2] - 1
    }
    static func date(_ key: String) -> Date {
        let p = key.split(separator: "-").compactMap { Int($0) }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: p[0], month: p[1], day: p[2])) ?? .distantPast
    }
    /// "Oct 24 – Dec 22, 2026", or nothing for a single day.
    private func span(_ d: (String, String)) -> String? {
        guard !d.0.isEmpty, d.0 < d.1 else { return nil }
        return (Self.date(d.0)..<Self.date(d.1)).formatted(.interval.day().month(.abbreviated).year())
    }
    /// "Dec 22, 2026": the day of the last reading. The battery's cycles are older than the
    /// record, so a span under them would read as the time those cycles took.
    private var readingDay: String? {
        allDays.1.isEmpty ? nil : Self.date(allDays.1).formatted(.dateTime.day().month(.abbreviated).year())
    }

    /// One achievement as the page and its card show it.
    struct Achievement: Identifiable {
        var id: BatteryRecord.Kind { kind }
        let kind: Kind, value: String, note: String?, next: String?, progress: Double
        let sentence: String, dates: String?           // on the card, after the value
    }

    private func toward(_ goals: [Int], done: Double, at now: Double) -> (goal: Int?, progress: Double) {
        guard let g = goals.first(where: { done < Double($0) }) else { return (nil, 1) }
        return (g, min(max(now / Double(g), 0), 1))
    }

    var achievements: [Achievement] {
        var out: [Achievement] = []
        if let health, let cycles {
            let t = toward(Self.cycleGoals, done: Double(cycles), at: Double(cycles))
            out.append(Achievement(kind: .health, value: pct(health), note: L("after %d cycles", cycles), next: t.goal.map { L("%d cycles", $0) }, progress: t.progress,
                                   sentence: L("battery health after %d cycles", cycles), dates: readingDay))
        }
        if held >= 1 {
            let t = toward(Self.dayGoals, done: held / 24, at: held / 24)
            out.append(Achievement(kind: .held, value: held < 24 ? hours(held * 3600) : dayCount(Int(held / 24)), note: nil, next: t.goal.map(dayCount), progress: t.progress,
                                   sentence: L("in my charge range instead of near 100%"), dates: span(allDays)))
        }
        if streak >= 1 {
            let t = toward(Self.streakGoals, done: Double(streak), at: Double(run))
            out.append(Achievement(kind: .streak, value: dayCount(streak), note: run < streak ? L("now %@", dayCount(run)) : nil, next: t.goal.map(dayCount), progress: t.progress,
                                   sentence: L("in a row in my charge range"), dates: span(streakDays)))
        }
        if onOneCycle >= 1 {
            let t = toward(Self.oneCycleGoals, done: Double(onOneCycle), at: Double(onThisCycle))
            out.append(Achievement(kind: .cycle, value: dayCount(onOneCycle), note: onThisCycle < onOneCycle ? L("now %@", dayCount(onThisCycle)) : nil, next: t.goal.map(dayCount), progress: t.progress,
                                   sentence: L("on a single charge cycle"), dates: span(cycleDays)))
        }
        return out
    }
}

// MARK: - On the page

struct RecordView: View {
    let stats: [String: DayStats]

    private func date(_ d: Date) -> String {
        Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? d.formatted(.dateTime.day().month(.abbreviated))
            : d.formatted(.dateTime.day().month(.abbreviated).year())
    }

    var body: some View {
        let r = BatteryRecord(stats), list = r.achievements
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Achievements")).font(.callout.weight(.semibold))
            if list.isEmpty {
                Text(L("Collecting data…")).font(.callout).foregroundStyle(.secondary)
            }
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                ForEach(Array(stride(from: 0, to: list.count, by: 2)), id: \.self) { i in
                    GridRow {
                        AchievementTile(a: list[i])
                        if i + 1 < list.count { AchievementTile(a: list[i + 1]) } else { Color.clear.frame(height: 1) }
                    }
                }
            }
            if !r.entries.isEmpty {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(r.entries.suffix(8).reversed()) { e in
                        GridRow {
                            Text(date(e.day)).foregroundStyle(.secondary).monospacedDigit().gridColumnAlignment(.trailing)
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(e.title).fixedSize(horizontal: false, vertical: true)
                                if let d = e.detail { Text(d).foregroundStyle(.secondary).monospacedDigit() }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.callout).padding(.top, 2)
            }
        }
    }
}

/// The value, how far the next goal is, and, on a click, the card to share.
struct AchievementTile: View {
    let a: BatteryRecord.Achievement
    @ViewState private var open = false
    @ViewState private var hover = false

    var body: some View {
        Button { open = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(BatteryRecord.title(a.kind)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Image(systemName: "square.and.arrow.up").font(.caption).foregroundStyle(hover ? Color.orbit : .secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(a.value).font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                    if let n = a.note { Text(n).font(.caption).foregroundStyle(.secondary) }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                Capsule().fill(Color.primary.opacity(0.1)).frame(height: 4)
                    .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(Color.orbit).frame(width: max(4, g.size.width * a.progress)) } }
                Text(a.next.map { L("Next: %@", $0) } ?? " ").font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .card(.primary, hover ? 0.09 : 0.05)
            .contentShape(RoundedRectangle(cornerRadius: Corner.card))
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(L("Share"))
        .popover(isPresented: $open, arrowEdge: .bottom) { AchievementShare(card: AchievementCard(a: a)) }
        .accessibilityElement(children: .combine).accessibilityHint(L("Share"))
    }
}

struct AchievementShare: View {
    let card: AchievementCard
    @ViewState private var copied = false
    @ViewState private var image: NSImage?

    var body: some View {
        VStack(spacing: 12) {
            card.clipShape(RoundedRectangle(cornerRadius: 18))
            HStack(spacing: 8) {
                if let img = image {
                    ShareLink(item: Image(nsImage: img), preview: SharePreview("ChargeSurf", image: Image(nsImage: img))) {
                        Label(L("Share"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([img])
                        copied = true
                    } label: {
                        Label(copied ? L("Copied") : L("Copy image"), systemImage: copied ? "checkmark" : "doc.on.doc").frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(width: AchievementCard.side, height: 24)
        }
        .padding(14)
        .onAppear { image = card.image() }
    }
}

// MARK: - The card

/// The icon's sky with its orbit as the progress toward the next goal: it thickens as it goes round,
/// and the sail is at its end.
struct AchievementCard: View {
    let a: BatteryRecord.Achievement
    static let side: CGFloat = 360

    private var sky: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [Color(red: 0.106, green: 0.165, blue: 0.333), Color(red: 0.02, green: 0.027, blue: 0.059)]),
                startPoint: CGPoint(x: size.width * 0.3, y: 0), endPoint: CGPoint(x: size.width * 0.7, y: size.height)))
            for (x, y, r) in [(28, 52, 1.2), (331, 30, 1), (318, 232, 1.3), (20, 176, 0.8), (342, 128, 0.9), (76, 22, 0.8), (262, 16, 0.7)] as [(CGFloat, CGFloat, CGFloat)] {
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.55)))
            }
            let c = CGPoint(x: size.width / 2, y: 142), radius: CGFloat = 104
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 130, y: c.y - 130, width: 260, height: 260)), with: .radialGradient(
                Gradient(colors: [Color(red: 1, green: 0.6, blue: 0.25).opacity(0.42), .clear]), center: c, startRadius: 0, endRadius: 118))
            func at(_ deg: Double, _ r: CGFloat) -> CGPoint { CGPoint(x: c.x + r * cos(deg * .pi / 180), y: c.y - r * sin(deg * .pi / 180)) }
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)), with: .color(.white.opacity(0.13)), lineWidth: 1)
            // From the top, against the clock, as in the icon.
            let end = 90 + 345 * max(a.progress, 0.03), n = 120
            var outer: [CGPoint] = [], inner: [CGPoint] = []
            for i in 0...n {
                let t = Double(i) / Double(n), w = 1.5 + 9 * t * max(a.progress, 0.25), d = 90 + (end - 90) * t
                outer.append(at(d, radius + w / 2)); inner.append(at(d, radius - w / 2))
            }
            ctx.fill(Path { $0.addLines(outer + inner.reversed()); $0.closeSubpath() }, with: .color(Color(red: 0.62, green: 0.88, blue: 1)))
            // The sail: a square on its corner, in four panels.
            let s = at(end + 5, radius), k: CGFloat = 17, g: CGFloat = 1.3
            func corner(_ i: Int) -> CGPoint { let d = (end + 50 + Double(i) * 90) * .pi / 180; return CGPoint(x: k * cos(d), y: -k * sin(d)) }
            for i in 0..<4 {
                let u = corner(i), v = corner(i + 1), mid = CGPoint(x: (u.x + v.x) / 2, y: (u.y + v.y) / 2), l = hypot(mid.x, mid.y)
                let o = CGPoint(x: s.x + mid.x / l * g, y: s.y + mid.y / l * g)
                ctx.fill(Path { $0.addLines([o, CGPoint(x: o.x + u.x, y: o.y + u.y), CGPoint(x: o.x + v.x, y: o.y + v.y)]); $0.closeSubpath() }, with: .color(.white))
            }
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            sky
            Text(a.value).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                .frame(width: 168, height: 60).offset(y: 112)
            VStack(spacing: 5) {
                Text(a.sentence).font(.system(size: 18, weight: .semibold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                if let d = a.dates { Text(d).font(.system(size: 12, weight: .medium)).opacity(0.7) }
            }
            .frame(width: Self.side - 44, height: 56).offset(y: 262)
            HStack(spacing: 6) {
                symbolImage(SailMark.name, size: 16)
                Text("ChargeSurf").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("mirakoz.github.io/ChargeSurf").font(.system(size: 11)).opacity(0.65)
            }
            .padding(.horizontal, 22).offset(y: Self.side - 32)
        }
        .foregroundStyle(.white)
        .frame(width: Self.side, height: Self.side, alignment: .top)
    }

    /// A 3x PNG-ready image of the card, for sharing or copying.
    @MainActor func image() -> NSImage? {
        let r = ImageRenderer(content: self.environment(\.colorScheme, .dark))
        r.scale = 3
        return r.nsImage
    }
}
