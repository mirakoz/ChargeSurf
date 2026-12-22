// How much was charged into the battery, in percent points per day.
//
// Charging from 45% to 80% adds 35%. A day with two charges can go over 100%; 100% in total is
// as much as one full charge.
//
// Two sources. While the app runs it counts the rises it sees. For the time before ChargeSurf
// was installed, or while the app was closed or the Mac asleep, it reads macOS's own battery
// record (/private/var/db/Battery/BDC, readable by everyone), which has a line for each change
// of level. Apple doesn't document that record, so when it is missing or looks different the
// app's own count is all there is.
//
// Pure functions on plain numbers, so tools can check them without the app.

import Foundation

/// Adds up the rises in the battery level. A held battery flickers between two neighbouring
/// percentages without charging, so a rise counts once it is two points or more.
struct ChargeCounter: Codable, Equatable {
    var level: Int?            // the lowest level since the last charge, or the latest while charging
    var charging = false

    /// Takes a new reading; returns the percent points charged since the one before.
    mutating func add(_ percent: Int) -> Int {
        guard let l = level, percent >= l else { level = percent; charging = false; return 0 }
        guard percent >= l + (charging ? 1 : 2) else { return 0 }
        level = percent; charging = true
        return percent - l
    }
}

enum MacBatteryRecord {
    static let folder = URL(fileURLWithPath: "/private/var/db/Battery/BDC")

    struct Reading: Equatable { var time: Double, percent: Int, celsius: Double? = nil }      // seconds since 1970

    /// The readings in one file, by column name. The times are as written, read as if they were UTC.
    static func readings(_ csv: String) -> [Reading] {
        let lines = csv.split(whereSeparator: \.isNewline)
        guard let head = lines.first?.split(separator: ",", omittingEmptySubsequences: false),
              let t = head.firstIndex(of: "TimeStamp"), let p = head.firstIndex(of: "CurrentCapacity") else { return [] }
        let c = head.firstIndex(of: "Temperature")
        return lines.dropFirst().compactMap { line in
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count > max(t, p), let v = Int(f[p]), (0...100).contains(v) else { return nil }
            let n = f[t].split(whereSeparator: { "- :".contains($0) }).compactMap { Int32($0) }      // 2026-12-09 13:13:16
            guard n.count == 6, n[0] > 2000, (1...12).contains(n[1]) else { return nil }
            var d = tm(); d.tm_year = n[0] - 1900; d.tm_mon = n[1] - 1; d.tm_mday = n[2]; d.tm_hour = n[3]; d.tm_min = n[4]; d.tm_sec = n[5]
            let t = c.flatMap { f.count > $0 ? Double(f[$0]) : nil }.map { $0 / 100 }
            return Reading(time: Double(timegm(&d)), percent: v, celsius: t)
        }
    }

    /// The record keeps its own clock, hours off local time and UTC alike. A line is written within
    /// minutes of its time, so the file's modification time gives the difference, to a quarter hour.
    static func corrected(_ readings: [Reading], modified: Double) -> [Reading] {
        guard let last = readings.map(\.time).max() else { return [] }
        let shift = ((modified - last) / 900).rounded() * 900
        guard abs(shift) <= 26 * 3600 else { return [] }       // a copied file; its clock can't be known
        return readings.map { Reading(time: $0.time + shift, percent: $0.percent, celsius: $0.celsius) }
    }

    /// Percent points charged per local day ("yyyy-MM-dd"). Days with a reading but no charge are
    /// 0, and so are the days in between and up to `now`: a line is written only when the level
    /// changes. A record that stopped two weeks ago says nothing about the days since.
    static func charged(_ readings: [Reading], calendar: Calendar = .current, now: Double? = nil) -> [String: Int] {
        func key(_ d: Date) -> String {
            let c = calendar.dateComponents([.year, .month, .day], from: d)
            return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        let sorted = readings.sorted { $0.time < $1.time }
        guard let first = sorted.first, let last = sorted.last else { return [:] }
        var out: [String: Int] = [:], counter = ChargeCounter()
        var day = calendar.startOfDay(for: Date(timeIntervalSince1970: first.time))
        let end = now.map { $0 - last.time < 14 * 86400 ? max($0, last.time) : last.time } ?? last.time
        while day.timeIntervalSince1970 <= end {
            out[key(day)] = 0
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        for r in sorted { out[key(Date(timeIntervalSince1970: r.time)), default: 0] += counter.add(r.percent) }
        return out
    }

    /// The highest battery temperature per local day, and when it was.
    static func warmest(_ readings: [Reading], key: (Date) -> String) -> [String: (celsius: Double, time: Double)] {
        var out: [String: (celsius: Double, time: Double)] = [:]
        for r in readings {
            guard let t = r.celsius, (1..<80).contains(t) else { continue }
            let k = key(Date(timeIntervalSince1970: r.time))
            if t > out[k]?.celsius ?? -.infinity { out[k] = (t, r.time) }
        }
        return out
    }

    /// Reads the files changed in the last `days` days. Takes a few milliseconds.
    static func load(days: Int, folder: URL = folder) -> [String: Int] {
        charged(files(days: days, folder: folder).flatMap(\.readings), now: Date().timeIntervalSince1970)
    }

    /// The levels of the last `days` days, for the line on the History page.
    static func levels(days: Int, folder: URL = folder) -> [Reading] {
        let since = Date().timeIntervalSince1970 - Double(days) * 86400
        return files(days: days, folder: folder).flatMap(\.readings).filter { $0.time > since }.sorted { $0.time < $1.time }
    }

    /// Temperatures only from format 3.3 on: those are hundredths of a degree (checked against the
    /// battery's own sensors). Older files use another unit.
    static func loadWarmest(days: Int, folder: URL = folder, key: (Date) -> String) -> [String: (celsius: Double, time: Double)] {
        warmest(files(days: days, folder: folder).filter { $0.version >= 3.3 }.flatMap(\.readings), key: key)
    }

    private static func files(days: Int, folder: URL) -> [(version: Double, readings: [Reading])] {
        let since = Date().addingTimeInterval(-Double(days) * 86400)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.compactMap { f in
            guard f.lastPathComponent.hasPrefix("BDC_SBC_"), f.pathExtension == "csv",
                  let m = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, m > since,
                  let text = try? String(contentsOf: f, encoding: .utf8) else { return nil }
            // BDC_SBC_version3.3_2026-12-01_14:23:51.csv
            let version = f.lastPathComponent.split(separator: "_").first { $0.hasPrefix("version") }.flatMap { Double($0.dropFirst(7)) } ?? 0
            return (version, corrected(readings(text), modified: m.timeIntervalSince1970))
        }
    }
}
