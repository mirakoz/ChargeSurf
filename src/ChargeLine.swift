// The battery level over time and what ChargeSurf was doing: the line on the History page.
//
// Two sources. While the app runs it writes a point whenever the level or the state changes, and
// at least every ten minutes. For the time it wasn't running, the level comes from macOS's own
// battery record (ChargedPercent.swift); what was happening then is mostly not known.
//
// Pure functions on plain numbers, so tools can check them without the app.

import Foundation

struct LevelPoint: Equatable, Sendable {
    var ts: Double, percent: Int, state: String        // seconds since 1970; a state of Mode (Shared.swift)
}

enum ChargeLine {
    static let unknown = "?"
    static let beat = 600.0            // seconds between points when nothing changes
    static let gap = 700.0             // points further apart than this: the app wasn't running
    static let keep = 8.0 * 86400

    /// A stretch of time in one state.
    struct Part: Equatable {
        var state: String
        var points: [(ts: Double, percent: Double)]
        var from: Double { points.first?.ts ?? 0 }
        var to: Double { points.last?.ts ?? 0 }
        var secs: Double { to - from }
        static func == (a: Self, b: Self) -> Bool {
            a.state == b.state && a.points.map(\.ts) == b.points.map(\.ts) && a.points.map(\.percent) == b.points.map(\.percent)
        }
    }

    /// Whether a reading is worth a new point after `last`.
    static func due(_ last: LevelPoint?, _ new: LevelPoint) -> Bool {
        guard let last else { return true }
        return last.percent != new.percent || last.state != new.state || new.ts - last.ts >= beat || new.ts < last.ts
    }

    /// The line between two moments, in parts of one state each. `mac`: macOS's record, for the gaps.
    static func parts(_ own: [LevelPoint], mac: [MacBatteryRecord.Reading], from start: Double, to end: Double) -> [Part] {
        let own = own.filter { $0.ts <= end }.sorted { $0.ts < $1.ts }
        let mac = mac.filter { $0.time <= end }.sorted { $0.time < $1.time }
        var out: [Part] = []
        func add(_ state: String, _ points: [(ts: Double, percent: Double)]) {
            guard let first = points.first, let last = points.last, last.ts > start, last.ts > first.ts else { return }
            // Cut at the start, at the level the line has there.
            var p = points.filter { $0.ts >= start }
            if first.ts < start, let after = p.first, let before = points.last(where: { $0.ts < start }) {
                let share = (start - before.ts) / (after.ts - before.ts)
                p.insert((start, before.percent + (after.percent - before.percent) * share), at: 0)
            }
            if let l = out.last, l.state == state, l.to >= p[0].ts - 1 { out[out.count - 1].points += p.dropFirst() } else { out.append(Part(state: state, points: p)) }
        }
        func levels(_ a: Double, _ b: Double) -> [(ts: Double, percent: Double)] {
            mac.filter { $0.time > a && $0.time < b }.map { ($0.time, Double($0.percent)) }
        }
        // Before the first point of its own.
        let firstOwn = own.first.map { ($0.ts, Double($0.percent)) }
        let early = levels(-.infinity, own.first?.ts ?? .infinity)
        add(unknown, early + (firstOwn.map { [(ts: $0.0, percent: $0.1)] } ?? early.last.map { [(ts: end, percent: $0.percent)] } ?? []))
        for (a, b) in zip(own, own.dropFirst()) {
            let from = (ts: a.ts, percent: Double(a.percent)), to = (ts: b.ts, percent: Double(b.percent))
            if b.ts - a.ts <= gap { add(a.state, [from, to]); continue }
            let between = levels(a.ts, b.ts)
            // Asleep, usually. The same state before and after, and a level that agrees with it: it went on.
            let all = [from] + between + [to]
            let same = a.state == b.state && (a.state == "sailing" ? all.allSatisfy { abs($0.percent - from.percent) <= 1 }
                                              : a.state == "battery" && zip(all, all.dropFirst()).allSatisfy { $0.percent >= $1.percent })
            add(same ? a.state : unknown, all)
        }
        if let l = own.last, end > l.ts {
            let p = (ts: l.ts, percent: Double(l.percent))
            if end - l.ts <= gap { add(l.state, [p, (end, p.percent)]) } else {
                let rest = [p] + levels(l.ts, end)
                add(unknown, rest + [(end, rest.last!.percent)])
            }
        }
        return out
    }

    /// When the state the line ends in began. Interruptions under two minutes don't count.
    static func since(_ parts: [Part]) -> Double? {
        guard let last = parts.last, last.state != unknown else { return nil }
        var from = last.from
        for (i, p) in parts.enumerated().reversed().dropFirst() {
            if p.state == last.state { from = p.from } else if p.secs >= 120 || i == 0 { break }
        }
        return from
    }

    /// Seconds in each state, the longest first; what isn't known comes last.
    static func totals(_ parts: [Part]) -> [(state: String, secs: Double)] {
        Dictionary(grouping: parts, by: \.state).map { ($0.key, $0.value.reduce(0) { $0 + $1.secs }) }
            .sorted { ($0.0 == unknown ? 1 : 0, -$0.1, $0.0) < ($1.0 == unknown ? 1 : 0, -$1.1, $1.0) }
            .map { (state: $0.0, secs: $0.1) }
    }
}

/// Eight days of points in a CSV file, per user.
enum ChargeLineLog {
    static let url = ThermalLog.folder.appendingPathComponent("battery-line.csv")

    static func line(_ p: LevelPoint) -> String { "\(Int(p.ts)),\(p.percent),\(p.state)" }
    static func parse(_ line: Substring) -> LevelPoint? {
        let f = line.split(separator: ",")
        guard f.count == 3, let t = Double(f[0]), let p = Int(f[1]), (0...100).contains(p) else { return nil }
        return LevelPoint(ts: t, percent: p, state: String(f[2]))
    }
    static func load(_ file: URL = url, now: Double = Date().timeIntervalSince1970) -> [LevelPoint] {
        guard let s = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return s.split(separator: "\n").compactMap(parse).filter { $0.ts > now - ChargeLine.keep && $0.ts <= now + 60 }.sorted { $0.ts < $1.ts }
    }
    static func append(_ p: LevelPoint) {
        if let fh = try? FileHandle(forWritingTo: url) {
            _ = try? fh.seekToEnd(); try? fh.write(contentsOf: Data((line(p) + "\n").utf8)); try? fh.close()
        } else {
            rewrite([p])
        }
    }
    static func rewrite(_ list: [LevelPoint]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(list.map { line($0) + "\n" }.joined().utf8).write(to: url, options: .atomic)
    }
}
