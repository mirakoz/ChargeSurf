// Temperature and fan history: what is recorded each minute, the daily figures, and the sums
// the Temperature page shows.
//
// Pure functions on plain numbers, so tools can check them without the app. Temperatures are °C
// and fan speeds are rpm; a Mac without a fan has no fan numbers at all (nil, not 0).

import Foundation

/// One look at the sensors. `fan` is nil on a Mac without a fan, 0 when the fan stands still.
struct ThermalReading: Equatable {
    var chip: Double?        // the hottest CPU or GPU sensor
    var battery: Double?     // the hottest battery sensor
    var ssd: Double?
    var fan: Double?         // the fastest fan
    var level = 0            // macOS's thermal state: 0 nominal, 1 fair, 2 serious, 3 critical
}

/// About a minute of readings.
struct ThermalSample: Equatable {
    var ts: Double           // seconds since 1970, end of the minute
    var secs: Double         // how much of it was measured
    var chip: Double?, chipMax: Double?, battery: Double?, ssd: Double?      // averages, but for chipMax
    var fan: Double?         // average speed while it ran; 0 when it stood still the whole time
    var fanMax: Double?
    var fanOn = 0.0          // seconds the fan ran
    var hot = 0.0            // seconds with a thermal state of serious or critical

    var line: String {
        func s(_ v: Double?, _ digits: Int) -> String { v.map { String(format: "%.\(digits)f", $0) } ?? "" }
        return [s(ts, 0), s(secs, 0), s(chip, 1), s(chipMax, 1), s(battery, 1), s(ssd, 1), s(fan, 0), s(fanMax, 0), s(fanOn, 0), s(hot, 0)].joined(separator: ",")
    }
}
extension ThermalSample {
    init?(line: Substring) {
        let f = line.split(separator: ",", omittingEmptySubsequences: false).map { Double($0) }
        guard f.count == 10, let ts = f[0], let secs = f[1], secs > 0 else { return nil }
        self.init(ts: ts, secs: secs, chip: f[2], chipMax: f[3], battery: f[4], ssd: f[5], fan: f[6], fanMax: f[7], fanOn: f[8] ?? 0, hot: f[9] ?? 0)
    }
}

/// Collects readings and hands out one sample per minute. The time between two readings counts
/// for the later one; a gap over 30 s (sleep, a stopped app) is not counted.
struct ThermalRecorder {
    private var last: Double?
    private var start = 0.0, secs = 0.0, fanOn = 0.0, hot = 0.0
    private var chip = Mean(), battery = Mean(), ssd = Mean(), fan = Mean()
    private var chipMax: Double?, fanMax: Double?

    private struct Mean {
        var sum = 0.0, weight = 0.0
        mutating func add(_ v: Double?, _ w: Double) { if let v { sum += v * w; weight += w } }
        var value: Double? { weight > 0 ? sum / weight : nil }
    }

    mutating func add(_ r: ThermalReading, at now: Double) -> ThermalSample? {
        defer { last = now }
        guard let before = last, case let dt = now - before, dt > 0 else { return nil }
        guard dt <= 30 else { return flush(at: before) }          // close the minute before the gap
        if secs == 0 { start = before }
        secs += dt
        chip.add(r.chip, dt); battery.add(r.battery, dt); ssd.add(r.ssd, dt)
        if let c = r.chip { chipMax = max(chipMax ?? c, c) }
        if let f = r.fan {
            fanMax = max(fanMax ?? 0, f)
            if f > 0 { fan.add(f, dt); fanOn += dt }
        }
        if r.level >= 2 { hot += dt }
        return now - start >= 60 ? flush(at: now) : nil
    }

    private mutating func flush(at ts: Double) -> ThermalSample? {
        guard secs > 0 else { return nil }
        let x = ThermalSample(ts: ts, secs: secs, chip: chip.value, chipMax: chipMax, battery: battery.value, ssd: ssd.value,
                              fan: fanMax == nil ? nil : fan.value ?? 0, fanMax: fanMax, fanOn: fanOn, hot: hot)
        let keep = last
        self = ThermalRecorder()
        last = keep
        return x
    }
}

/// The figures of one day, or of several days added together.
struct ThermalDay: Codable, Equatable {
    var secs = 0.0
    var chipMax: Double?, chipMaxAt: Double?           // the highest reading and when it was
    var batteryMax: Double?, batteryMaxAt: Double?     // the highest minute and when it was
    var batteryWarm = 0.0                              // seconds with the battery at warmBattery or above
    var fanOn: Double?                                 // seconds; nil without a fan
    var fanTurns = 0.0                                 // speed x seconds while it ran, for the average
    var fanMax: Double?
    var hot = 0.0

    /// A fixed temperature, not the heat protection setting, so that days can be compared.
    static let warmBattery = 35.0

    var fanAverage: Double? { fanOn.flatMap { $0 > 0 ? fanTurns / $0 : nil } }

    mutating func add(_ x: ThermalSample) {
        var d = ThermalDay(secs: x.secs, chipMax: x.chipMax, chipMaxAt: x.ts, batteryMax: x.battery, batteryMaxAt: x.ts, hot: x.hot)
        if let b = x.battery, b >= Self.warmBattery { d.batteryWarm = x.secs }
        if let f = x.fan { d.fanOn = x.fanOn; d.fanTurns = f * x.fanOn; d.fanMax = x.fanMax }
        add(d)
    }

    mutating func add(_ d: ThermalDay) {
        secs += d.secs; batteryWarm += d.batteryWarm; fanTurns += d.fanTurns; hot += d.hot
        if let v = d.chipMax, v > chipMax ?? -.infinity { chipMax = v; chipMaxAt = d.chipMaxAt }
        if let v = d.batteryMax, v > batteryMax ?? -.infinity { batteryMax = v; batteryMaxAt = d.batteryMaxAt }
        if let v = d.fanOn { fanOn = (fanOn ?? 0) + v }
        if let v = d.fanMax { fanMax = max(fanMax ?? 0, v) }
    }
}

/// How often the fan came on, and how warm the chip was when it came on and when it went off again.
/// What the fan alone cooled can't be known: it comes on because the work, and so the heat, is growing.
struct FanRuns: Equatable {
    var starts = 0
    var onAt: Double?, offAt: Double?         // the chip's temperature, averaged over the starts and the stops

    static func of(_ list: [ThermalSample]) -> FanRuns {
        var on: [Double] = [], off: [Double] = [], r = FanRuns()
        for (a, b) in zip(list, list.dropFirst()) where b.ts - a.ts < 120 {       // minutes in a row
            if a.fanOn == 0, a.fan != nil, b.fanOn > 0 { r.starts += 1; if let c = b.chip { on.append(c) } }
            if a.fanOn > 0, b.fan != nil, b.fanOn == 0, let c = b.chip { off.append(c) }
        }
        if !on.isEmpty { r.onAt = on.reduce(0, +) / Double(on.count) }
        if !off.isEmpty { r.offAt = off.reduce(0, +) / Double(off.count) }
        return r
    }
}

/// A point of the 24-hour chart. Points with the same `run` are joined by a line; a gap starts a new run.
struct ThermalPoint: Identifiable, Equatable {
    var id: Double { ts }
    var ts: Double, run: Int, chip: Double?, battery: Double?, fan: Double?
}

extension Array where Element == ThermalSample {
    /// Averages over `bin` seconds, for the minutes after `start`.
    func points(after start: Double, bin: Double = 600) -> [ThermalPoint] {
        var groups: [Int: [ThermalSample]] = [:]
        for x in self where x.ts > start { groups[Int((x.ts - start) / bin), default: []].append(x) }
        var out: [ThermalPoint] = [], run = 0, previous: Int?
        for k in groups.keys.sorted() {
            if let p = previous, k > p + 1 { run += 1 }
            previous = k
            let g = groups[k]!
            func mean(_ v: (ThermalSample) -> Double?) -> Double? {
                let l = g.compactMap(v); return l.isEmpty ? nil : l.reduce(0, +) / Double(l.count)
            }
            // The fan over the whole time, so that a short run is a low bar, not a tall one.
            let secs = g.reduce(0) { $0 + $1.secs }
            let fan = g.contains { $0.fan != nil } ? g.reduce(0) { $0 + ($1.fan ?? 0) * $1.fanOn } / secs : nil
            out.append(ThermalPoint(ts: start + (Double(k) + 0.5) * bin, run: run, chip: mean(\.chip), battery: mean(\.battery), fan: fan))
        }
        return out
    }
}

/// Minutes for a week in a CSV file and the daily figures for a year in a JSON file, per user.
enum ThermalLog {
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ChargeSurf")
    static let minutes = folder.appendingPathComponent("thermal-history.csv")
    static let daily = folder.appendingPathComponent("thermal-daily.json")
    static let keep: Double = 7 * 86400

    /// `old`: the file has minutes past their week (or broken lines) and should be written again.
    static func load(_ file: URL = minutes, now: Double = Date().timeIntervalSince1970) -> (list: [ThermalSample], old: Bool) {
        guard let s = try? String(contentsOf: file, encoding: .utf8) else { return ([], false) }
        let lines = s.split(separator: "\n")
        let list = lines.compactMap(ThermalSample.init(line:)).filter { $0.ts > now - keep }.sorted { $0.ts < $1.ts }
        return (list, list.count < lines.count)
    }
    static func append(_ x: ThermalSample) {
        if let fh = try? FileHandle(forWritingTo: minutes) {
            _ = try? fh.seekToEnd(); try? fh.write(contentsOf: Data((x.line + "\n").utf8)); try? fh.close()
        } else {
            rewrite([x])
        }
    }
    static func rewrite(_ list: [ThermalSample]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(list.map { $0.line + "\n" }.joined().utf8).write(to: minutes, options: .atomic)
    }
    static func loadDays() -> [String: ThermalDay] {
        guard let data = try? Data(contentsOf: daily) else { return [:] }
        return (try? JSONDecoder().decode([String: ThermalDay].self, from: data)) ?? [:]
    }
    static func save(_ days: [String: ThermalDay], since: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(days.filter { $0.key >= since }) { try? data.write(to: daily, options: .atomic) }
    }
}
