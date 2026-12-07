// When will a device charging from the Mac be full?
//
// Devices don't tell us; they only report their level. So ChargeSurf learns how each device
// charges (how many minutes each percent takes, from earlier charges) and predicts the rest of
// the current charge from that curve, sped up or slowed down by how fast this charge is going.
//
// It only shows a time it can stand behind: the same prediction is replayed on every earlier
// charge of that device that reached 100%, at most once every five minutes, using a curve
// learned from the *other* charges. The time is shown only when at least 95% of those
// replayed predictions landed within 10 minutes, or 10% of the remaining time if that is
// larger, of when the device really reached 100%, over at least three such charges.
//
// Pure functions on plain numbers, so tools can replay recorded charges without the app.

import Foundation

struct ChargePoint: Equatable {
    var t: Double      // seconds since 1970
    var p: Int         // level, percent
}

enum ChargeEstimator {
    /// Readings further apart than this belong to different charges (unplugged in between).
    /// The app writes a reading every five minutes while a device is plugged in.
    static let gap = 12.0 * 60
    static let tolerance = (minutes: 10.0, share: 0.10)
    static let required = (hitRate: 0.95, fullCharges: 3, trials: 20)

    /// Splits readings into charges: a long gap or a falling level starts a new one.
    static func sessions(_ points: [ChargePoint]) -> [[ChargePoint]] {
        var out: [[ChargePoint]] = [], cur: [ChargePoint] = []
        for x in points.sorted(by: { $0.t < $1.t }) {
            if let l = cur.last, x.t - l.t > gap || x.p < l.p {
                if cur.count > 1 { out.append(cur) }
                cur = []
            }
            cur.append(x)
        }
        if cur.count > 1 { out.append(cur) }
        return out
    }

    /// The charge still going on: the readings after the last gap or drop in level.
    static func ongoing(_ points: [ChargePoint]) -> [ChargePoint] {
        var i = points.count - 1
        while i > 0, points[i].t - points[i - 1].t <= gap, points[i - 1].p <= points[i].p { i -= 1 }
        return i >= 0 ? Array(points[i...]) : []
    }

    /// The moments a charge reached a new, higher level. The first reading is left out: the
    /// device may have been partway through that level when it was plugged in.
    static func arrivals(_ s: [ChargePoint]) -> [ChargePoint] {
        var seen: [ChargePoint] = []
        for x in s where seen.last.map({ x.p > $0.p }) ?? true { seen.append(x) }
        return Array(seen.dropFirst())
    }

    /// Minutes each level took in one charge; a jump of several levels is spread evenly.
    static func levelMinutes(_ s: [ChargePoint]) -> [Int: Double] {
        let a = arrivals(s)
        guard a.count >= 2 else { return [:] }
        var out: [Int: Double] = [:]
        for i in 1..<a.count {
            let n = a[i].p - a[i - 1].p
            let each = (a[i].t - a[i - 1].t) / 60 / Double(n)
            for level in a[i - 1].p..<a[i].p where level < 100 { out[level] = each }
        }
        return out
    }

    /// Minutes per level 0...99 (median over charges, gaps filled from levels up to 5 away).
    static func curve(_ charges: [[ChargePoint]]) -> [Double?] {
        var per = Array(repeating: [Double](), count: 100)
        for s in charges { for (level, m) in levelMinutes(s) { per[level].append(m) } }
        let med: [Double?] = per.map { v in
            guard !v.isEmpty else { return nil }
            let s = v.sorted()
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
        return (0..<100).map { level in
            if let m = med[level] { return m }
            let near = (max(0, level - 5)...min(99, level + 5)).compactMap { med[$0] }
            return near.isEmpty ? nil : near.reduce(0, +) / Double(near.count)
        }
    }

    /// Minutes until 100% for the charge in `current` (its readings so far), at time `now`.
    /// nil when the curve doesn't cover the remaining levels, or when the level has stayed put
    /// far longer than usual (the device is holding its charge, as Optimized Charging does).
    static func predict(curve: [Double?], current: [ChargePoint], now: Double) -> Double? {
        guard let last = current.last, last.p < 100, last.p >= 0 else { return nil }
        var rest = 0.0
        for level in last.p..<100 {
            guard let m = curve[level] else { return nil }
            rest += m
        }
        let arrived = current.first(where: { $0.p == last.p })?.t ?? last.t
        let inLevel = (now - arrived) / 60
        guard let here = curve[last.p], inLevel <= max(20, 3 * here) else { return nil }
        // This charge against the curve, over the levels completed in the last 30 minutes.
        let a = arrivals(current)
        var took = 0.0, usual = 0.0
        if a.count >= 2 {
            for i in 1..<a.count where a[i].t >= now - 30 * 60 {
                took += (a[i].t - a[i - 1].t) / 60
                for level in a[i - 1].p..<a[i].p { usual += curve[level] ?? 0 }
            }
        }
        let speed = usual >= 5 ? min(1.6, max(0.6, took / usual)) : 1
        return max(0, speed * rest - inLevel)
    }

    struct Verdict: Equatable {
        var fullCharges = 0, trials = 0, hits = 0
        var hitRate: Double { trials > 0 ? Double(hits) / Double(trials) : 0 }
        var trusted: Bool {
            fullCharges >= ChargeEstimator.required.fullCharges && trials >= ChargeEstimator.required.trials
                && hitRate >= ChargeEstimator.required.hitRate
        }
    }

    /// Replays the prediction on every earlier charge that went from 90% or less to 100%.
    static func verdict(_ points: [ChargePoint]) -> Verdict {
        let all = sessions(points)
        var v = Verdict()
        for (i, s) in all.enumerated() {
            guard let start = s.first, start.p <= 90, let full = s.first(where: { $0.p >= 100 }) else { continue }
            v.fullCharges += 1
            var others = all
            others.remove(at: i)
            let c = curve(others)
            var lastTry = -Double.infinity
            for (j, x) in s.enumerated() where x.t < full.t && x.p < 98 && x.t - lastTry >= 300 {
                lastTry = x.t
                guard let guess = predict(curve: c, current: Array(s[...j]), now: x.t) else { continue }
                let actual = (full.t - x.t) / 60
                v.trials += 1
                if abs(guess - actual) <= max(tolerance.minutes, tolerance.share * actual) { v.hits += 1 }
            }
        }
        return v
    }
}
