// ChargeSurf menu bar app.
// The root daemon (chargesurfd) does the actual work. This app writes the config file,
// wakes the daemon with a Darwin notification, and shows the daemon's status file.
// Protection keeps running while the app is closed.
//
// Localization: English is the base language; translations live in
// resources/<lang>.lproj/Localizable.strings (keys are the English strings).

import AppKit
import Charts
import Darwin
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import SwiftUI
import UserNotifications
import WidgetKit

let logPath = "/Library/Logs/ChargeSurf.log"

/// "≈ 1 h 5 min" / "≈ 25 min" (localized).
func duration(_ minutes: Int) -> String {
    let m = max(minutes, 1)
    return m >= 60 ? L("%d h %d min", m / 60, m % 60) : L("%d min", m)
}
/// Fahrenheit if chosen in Settings, or automatically where the region uses US units.
/// Only the display changes; the settings file and the daemon always use °C.
var useFahrenheit: Bool {
    switch UserDefaults.standard.string(forKey: Pref.tempUnit) ?? "" {
    case "f": return true
    case "c": return false
    default: return Locale.current.measurementSystem == .us
    }
}
func temp(_ c: Int) -> String { useFahrenheit ? "\(Int((Double(c) * 9 / 5 + 32).rounded()))\u{00A0}°F" : "\(c)\u{00A0}°C" }
func temp(_ c: Double) -> String { useFahrenheit ? fmt(c * 9 / 5 + 32, "°F", digits: 1) : fmt(c, "°C", digits: 1) }

/// Compact form for the menu bar: "3:05".
func compactDuration(_ minutes: Int) -> String { String(format: "%d:%02d", max(minutes, 0) / 60, max(minutes, 0) % 60) }

// MARK: - Settings file (shared with the daemon)

struct Settings: Equatable {
    var lower = 60, upper = 80
    var heatEnabled = true
    var heatStop = 35
    var interval = 30
    var fullCharge = false, disabled = false
    var lowPower = -1        // one-shot Low Power Mode request for the daemon: -1 none, 0 off, 1 on
    var fullChargeAt = 0     // scheduled top-up start (unix time) for the daemon, 0 = none
    var sleepStop = false    // pause charging while the Mac sleeps
    var lowPowerBelow = 0    // turn Low Power Mode on at or below this percentage on battery, 0 = off
    var fanRPM = 0           // fan speed asked for, 0 = automatic (macOS), fanMax = full speed
    var fanUntil = 0         // when the fan goes back to automatic (unix time), 0 = no end
    static let fanMax = 99_999
    var heatResume: Int { heatStop - 3 }

    init() {}
    init(_ d: [String: String]) {
        func i(_ k: String, _ v: Int) -> Int { d[k].flatMap { Double($0) }.map { Int($0) } ?? v }
        lower = i("lower", 60); upper = i("upper", 80)
        heatEnabled = i("heat_protection", 1) != 0
        heatStop = i("heat_stop", 35)
        interval = i("interval", 30)
        fullCharge = i("full_charge", 0) != 0
        disabled = i("disabled", 0) != 0
        lowPower = [0, 1].contains(i("low_power", -1)) ? i("low_power", -1) : -1
        fullChargeAt = max(0, i("full_charge_at", 0))
        sleepStop = i("sleep_stop", 0) != 0
        lowPowerBelow = (5...95).contains(i("low_power_below", 0)) ? i("low_power_below", 0) : 0
        // A fan request counts only for the app that made it, and until its time is up.
        fanUntil = max(0, i("fan_until", 0))
        if i("fan_app", 0) == Int(getpid()), fanUntil == 0 || Double(fanUntil) > Date().timeIntervalSince1970 { fanRPM = max(0, i("fan_rpm", 0)) }
    }

    var fileText: String {
        """
        # ChargeSurf settings (the menu bar app writes this file too)
        lower=\(lower)
        upper=\(upper)
        heat_protection=\(heatEnabled ? 1 : 0)
        heat_stop=\(heatStop)
        heat_resume=\(heatResume)
        interval=\(interval)
        full_charge=\(fullCharge ? 1 : 0)
        disabled=\(disabled ? 1 : 0)
        \(lowPower >= 0 ? "low_power=\(lowPower)\n" : "")\(fullChargeAt > 0 ? "full_charge_at=\(fullChargeAt)\n" : "")\(sleepStop ? "sleep_stop=1\n" : "")\(lowPowerBelow > 0 ? "low_power_below=\(lowPowerBelow)\n" : "")\(fanRPM > 0 ? "fan_rpm=\(fanRPM)\nfan_until=\(fanUntil)\nfan_app=\(getpid())\n" : "")
        """
    }
}


// MARK: - Menu bar display preferences (per user, app only)

enum Pref {
    static let icon = "menubar.icon"
    static let percent = "menubar.percent"
    static let timeOnBattery = "menubar.timeOnBattery"
    static let timeCharging = "menubar.timeCharging"
    static let style = "menubar.style"              // "icon", "battery" or "text"
    static let fanSpeed = "fan.speed"       // the chosen speed, rpm
    static let fanMinutes = "fan.minutes"   // how long it holds, 0 = until changed
    static let panelCards = "panel.cards"   // PanelLayout, empty = as it comes
    static let tempUnit = "display.temperatureUnit" // "" (automatic), "c" or "f"
    static let fullByTime = "fullBy.minutes"        // chosen time of day, minutes after midnight
    static let fullByTarget = "fullBy.target"       // the pending "full by" moment (unix time), 0 = off
    static let onboardingDone = "onboarding.done"
    static let chargeRate = "battery.chargeRateMA"
    static let tab = "panel.tab"
    static let notifyFull = "devices.notifyFull"
    static let hardwarePercent = "display.hardwarePercent"   // show the battery's own charge level instead of macOS's
    static let section = "window.section"
    static let fullByDays = "fullBy.days"           // repeat on these weekdays (bit 0 = Sunday ... bit 6 = Saturday), 0 = once
    static let lowBattery = "notify.lowBattery"     // notify on battery at or below this percentage, 0 = off
    static let notifyCalibration = "notify.calibration"       // notify when macOS starts calibrating, on by default
    static let calibrationNotified = "notify.calibrationAt"   // when that was last shown (unix time)
    static let updateNotice = "update.notify"       // tell about new versions; not set until the user has answered
    static let updateChecked = "update.checkedAt"   // the last check (unix time)
    static let updateFailed = "update.failed"       // it got no answer
    static let updateAvailable = "update.available" // the newer version it found
    static let updateNotified = "update.notified"   // the last version a notification was shown for
    static let updateInstalling = "update.installing"   // the version Update Now is putting in place
    static let updateHidden = "update.hidden"       // the version whose line in the panel was closed
}

// MARK: - Notifications

/// Notifications: a device is full, the battery is low, macOS calibrates the battery, a new version is out.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    static var enabled: Bool { UserDefaults.standard.object(forKey: Pref.notifyFull) as? Bool ?? true }
    static var calibrationEnabled: Bool { UserDefaults.standard.object(forKey: Pref.notifyCalibration) as? Bool ?? true }

    func setUp() {
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        if Notifier.enabled || Notifier.calibrationEnabled || UserDefaults.standard.bool(forKey: Pref.updateNotice)
            || UserDefaults.standard.integer(forKey: Pref.lowBattery) > 0 {
            c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    func lowBattery(_ percent: Int, timeLeft: Int?) {
        let content = UNMutableNotificationContent()
        content.title = L("Battery at %@", pct(percent))
        content.body = timeLeft.map { L("About %@ left. Plug in your Mac soon.", duration($0)) } ?? L("Plug in your Mac soon.")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "low-battery", content: content, trigger: nil))
    }

    /// Information, nothing to do: no sound.
    func calibrating() {
        let content = UNMutableNotificationContent()
        content.title = L("macOS is calibrating the battery")
        content.body = L("It charges to 100% this time and ignores the charge limit. ChargeSurf can't prevent this.")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "calibration", content: content, trigger: nil))
    }

    func deviceFull(_ name: String, id: String) {
        let content = UNMutableNotificationContent()
        content.title = L("%@ is fully charged", name)
        content.body = L("You can unplug it from your Mac.")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "full-\(id)", content: content, trigger: nil))
    }

    /// Information, no sound. A click opens the page of that version.
    func newVersion(_ version: String) {
        let content = UNMutableNotificationContent()
        content.title = L("ChargeSurf %@ is available", version)
        content.body = L("Click to see what's new and how to update.")
        content.userInfo = ["version": version]
        // The button of the notification, under its Options.
        let button = UNNotificationAction(identifier: "update", title: Updates.usesHomebrew ? L("Update in Terminal") : L("Update Now"))
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: "update", actions: [button], intentIdentifiers: [])])
        content.categoryIdentifier = "update"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "update", content: content, trigger: nil))
    }

    /// After Update Now, which quits and reopens the app.
    func updated(_ version: String) {
        let content = UNMutableNotificationContent()
        content.title = L("ChargeSurf is updated")
        content.body = L("Version %@", version)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "update", content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let v = response.notification.request.content.userInfo["version"] as? String, Updates.parts(v) != nil {
            NSWorkspace.shared.open(Updates.page(v))
        } else if response.actionIdentifier == "update" {
            Task { @MainActor in Updates.shared.update() }
        }
        done()
    }

    // Show the banner even if ChargeSurf's panel happens to be open, and keep it in Notification Center.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }
}

// MARK: - Power: charger, consumption and history

/// Locale-aware number with a unit: "9.5 W", "24 W".
func fmt(_ v: Double, _ unit: String, digits: Int? = nil) -> String {
    let d = digits ?? (abs(v) < 10 ? 1 : 0)
    return v.formatted(.number.precision(.fractionLength(d))) + " " + unit
}
func fmtV(_ mv: Int) -> String { mv % 1000 == 0 ? "\(mv / 1000) V" : fmt(Double(mv) / 1000, "V", digits: 2) }

struct PDProfile: Equatable { var mv: Int, ma: Int }

/// What the connected charger reports (AppleSmartBattery > AdapterDetails).
struct ChargerInfo: Equatable {
    var watts: Int
    var name: String?, manufacturer: String?, firmware: String?
    var voltageMV: Int, currentMA: Int          // negotiated
    var profiles: [PDProfile]                   // USB-PD fixed supplies, low to high

    var title: String {
        if let n = name, !n.isEmpty { return n }
        return profiles.isEmpty ? L("%d W charger", watts) : L("%d W USB-C PD charger", watts)
    }
}

/// Live power flow from macOS's power telemetry (updated about once a minute).
struct PowerNow: Equatable {
    var loadMW: Int          // everything the Mac uses
    var inMW: Int            // drawn from the adapter
    var voltageMV: Int       // input voltage at the Mac
    var batteryMW: Int { inMW - loadMW }    // > 0: battery charging, < 0: battery helping
}

/// One reading of macOS's running energy counters. AccumulatedSystemLoad adds the
/// system load (mW) once per second since boot, so the difference between two
/// readings gives the exact average over that time, even while the app was closed.
struct PowerSample: Equatable {
    var ts: Double, boot: Int, acc: Int, count: Int
    var loadMW: Int, inMW: Int, voltMV: Int, adapterW: Int, adapterMV: Int

    var line: String { "\(Int(ts)),\(boot),\(acc),\(count),\(loadMW),\(inMW),\(voltMV),\(adapterW),\(adapterMV)" }
    init(ts: Double, boot: Int, acc: Int, count: Int, loadMW: Int, inMW: Int, voltMV: Int, adapterW: Int, adapterMV: Int) {
        self.ts = ts; self.boot = boot; self.acc = acc; self.count = count
        self.loadMW = loadMW; self.inMW = inMW; self.voltMV = voltMV; self.adapterW = adapterW; self.adapterMV = adapterMV
    }
    init?(line: Substring) {
        let p = line.split(separator: ",").compactMap { Int($0) }
        guard p.count == 9 else { return nil }
        self.init(ts: Double(p[0]), boot: p[1], acc: p[2], count: p[3], loadMW: p[4], inMW: p[5], voltMV: p[6], adapterW: p[7], adapterMV: p[8])
    }
}

struct Usage { var avgW: Double, wh: Double, covered: Double }
struct UsageBar: Identifiable { var id: Double { start.timeIntervalSince1970 }; var start: Date, end: Date, watts: Double }

extension Array where Element == PowerSample {
    /// Consecutive readings from the same boot (the counters restart at boot), with the
    /// share of each interval that falls after `start`.
    func intervals(after start: Double) -> [(a: PowerSample, b: PowerSample, f: Double)] {
        zip(self, dropFirst()).compactMap { a, b in
            guard b.ts > start, b.ts > a.ts, abs(b.boot - a.boot) < 60, b.count > a.count, b.acc >= a.acc else { return nil }
            return (a, b, a.ts >= start ? 1 : (b.ts - start) / (b.ts - a.ts))
        }
    }

    func usage(last window: Double, now: Double) -> Usage? {
        var e = 0.0, n = 0.0, covered = 0.0
        for (a, b, f) in intervals(after: now - window) {
            e += Double(b.acc - a.acc) * f
            n += Double(b.count - a.count) * f
            covered += Swift.min(Double(b.count - a.count), b.ts - a.ts) * f
        }
        guard n > 0 else { return nil }
        let w = e / n / 1000
        return Usage(avgW: w, wh: w * covered / 3600, covered: covered)
    }

    /// Highest one-minute average in the window (from readings about a minute apart).
    func peakW(last window: Double, now: Double) -> Double? {
        intervals(after: now - window).filter { $0.b.ts - $0.a.ts <= 180 }
            .map { Double($0.b.acc - $0.a.acc) / Double($0.b.count - $0.a.count) / 1000 }.max()
    }

    func minVoltage(watts: Int, nominalMV: Int, last window: Double, now: Double) -> Int? {
        filter { $0.ts > now - window && $0.adapterW == watts && $0.adapterMV == nominalMV && $0.inMW > 0 && $0.voltMV > 0 }
            .map(\.voltMV).min()
    }

    /// Average use in 10-minute bins for the chart; long gaps are left empty.
    func bars(last window: Double, now: Double, bin: Double = 600) -> [UsageBar] {
        let start = now - window
        var e: [Int: Double] = [:], n: [Int: Double] = [:]
        for (a, b, _) in intervals(after: start) where b.ts - a.ts <= 900 {
            let k = Int((b.ts - start) / bin)
            e[k, default: 0] += Double(b.acc - a.acc); n[k, default: 0] += Double(b.count - a.count)
        }
        return e.keys.sorted().map { k in
            let s = start + Double(k) * bin
            return UsageBar(start: Date(timeIntervalSince1970: s + 40), end: Date(timeIntervalSince1970: s + bin - 40),
                            watts: e[k]! / n[k]! / 1000)
        }
    }
}

/// Readings are kept per user for 24 hours, recorded while the menu bar app runs.
enum PowerLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/ChargeSurf/power-history.csv")
    static let keep: Double = 24 * 3600

    static func load() -> [PowerSample] {
        guard let s = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let cutoff = Date().timeIntervalSince1970 - keep
        return s.split(separator: "\n").compactMap(PowerSample.init(line:)).filter { $0.ts > cutoff }.sorted { $0.ts < $1.ts }
    }

    static func append(_ x: PowerSample) {
        if let fh = try? FileHandle(forWritingTo: url) {
            fh.seekToEndOfFile(); fh.write(Data((x.line + "\n").utf8)); try? fh.close()
        } else {
            rewrite([x])
        }
    }

    static func rewrite(_ list: [PowerSample]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(list.map { $0.line + "\n" }.joined().utf8).write(to: url, options: .atomic)
    }
}

/// Battery levels of devices charging from the Mac, kept 60 days to learn how each one charges
/// (ChargeEstimate.swift). One line per change of level, and one every five minutes while the
/// device stays plugged in: "seconds,device,percent".
enum DeviceChargeLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/ChargeSurf/device-charges.csv")
    static let keep: Double = 60 * 86400

    static func load() -> [String: [ChargePoint]] {
        guard let s = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        let cutoff = Date().timeIntervalSince1970 - keep
        var out: [String: [ChargePoint]] = [:]
        for line in s.split(separator: "\n") {
            let f = line.split(separator: ",")
            guard f.count == 3, let t = Double(f[0]), t > cutoff, let p = Int(f[2]) else { continue }
            out[String(f[1]), default: []].append(ChargePoint(t: t, p: p))
        }
        return out.mapValues { $0.sorted { $0.t < $1.t } }
    }

    static func line(_ id: String, _ x: ChargePoint) -> String { "\(Int(x.t)),\(id),\(x.p)\n" }

    static func append(_ id: String, _ x: ChargePoint) {
        if let fh = try? FileHandle(forWritingTo: url) {
            fh.seekToEndOfFile(); fh.write(Data(line(id, x).utf8)); try? fh.close()
        } else {
            rewrite([id: [x]])
        }
    }

    static func rewrite(_ all: [String: [ChargePoint]]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = all.flatMap { id, pts in pts.map { line(id, $0) } }.joined()
        try? Data(text.utf8).write(to: url, options: .atomic)
    }
}

// MARK: - Daily stats (Stats page)

/// What one day looked like, counted every few seconds while the app runs.
/// On adapter power, each moment goes to exactly one of inRange / high / other.
struct DayStats: Codable, Equatable {
    var inRange = 0.0       // seconds on adapter power with the charge inside the surfing range
    var high = 0.0          // ... outside the range, at 95% or more
    var other = 0.0         // ... outside the range, below 95% (charging up, or a raised limit)
    var battery = 0.0       // seconds on battery
    var cycles: Int?        // battery cycle count, last reading of the day
    var health: Int?        // maximum capacity in %, last reading of the day
    var heat: Double?       // seconds in heat protection (on adapter); counted since 0.2.3
    var charged: Int?       // percent points charged into the battery (ChargedPercent.swift); nil when unknown
    var adapter: Double { inRange + high + other }
}

/// One JSON file with ten years of days (about 60 KB each), keyed "yyyy-MM-dd" in local time.
enum StatsLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/ChargeSurf/daily-stats.json")
    static func key(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static func load() -> [String: DayStats] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: DayStats].self, from: data)) ?? [:]
    }
    static func save(_ days: [String: DayStats]) {
        let cutoff = key(Date().addingTimeInterval(-3660 * 86400))         // ten years: the achievements count them all
        let kept = days.filter { $0.key >= cutoff }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(kept) { try? data.write(to: url, options: .atomic) }
    }
}

/// Totals over the last `days` days (today included).
struct StatsSummary {
    var days: [(date: Date, d: DayStats)]
    var inRange = 0.0, high = 0.0, other = 0.0, battery = 0.0
    var adapter: Double { inRange + high + other }
    var inRangeShare: Int? { adapter >= 1800 ? Int((inRange / adapter * 100).rounded()) : nil }
    var firstHealth: (date: Date, value: Int)? { days.first { $0.d.health != nil }.map { ($0.date, $0.d.health!) } }
    var lastHealth: Int? { days.last { $0.d.health != nil }?.d.health }
    var cyclesUsed: Int? {
        guard let a = days.first(where: { $0.d.cycles != nil })?.d.cycles, let b = days.last(where: { $0.d.cycles != nil })?.d.cycles else { return nil }
        return b - a
    }

    init(_ all: [String: DayStats], days n: Int, now: Date = Date()) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        days = (0..<n).reversed().compactMap { i in
            guard let d = cal.date(byAdding: .day, value: -i, to: today) else { return nil }
            return (d, all[StatsLog.key(d)] ?? DayStats())
        }
        for x in days { inRange += x.d.inRange; high += x.d.high; other += x.d.other; battery += x.d.battery }
    }
}

func hours(_ seconds: Double) -> String {
    let h = seconds / 3600
    return h < 10 ? L("%@ h", h.formatted(.number.precision(.fractionLength(1)))) : L("%@ h", Int(h.rounded()).formatted())
}

func bootTime() -> Int {
    var tv = timeval(), size = MemoryLayout<timeval>.stride
    return sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 ? tv.tv_sec : 0
}

// MARK: - Devices: what the Mac powers over USB-C

/// Power going out of one USB-C port (AppleSmartBattery > PowerOutDetails, about once a minute).
struct PortPower: Equatable { var port: Int, mw: Int, mv: Int, ma: Int }

/// A USB device and the USB-C port it hangs off (from the port's usb-c-port-number).
struct USBDevice: Equatable {
    var name: String, vendor: String?, vendorID: Int, serial: String?, deviceClass: Int, port: Int
    var isAccessory: Bool {   // hubs, billboard (display adapters), docks: they have no battery
        deviceClass == 9 || deviceClass == 17 || ["adapter", "hub", "dock"].contains { name.lowercased().contains($0) }
    }
    var isAppleCase: Bool { vendorID == 0x05ac && name.lowercased().contains("case") }
}

func readPortPower() -> [PortPower] {
    let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard s != 0 else { return [] }
    defer { IOObjectRelease(s) }
    let list = IORegistryEntryCreateCFProperty(s, "PowerOutDetails" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [[String: Any]] ?? []
    func i(_ d: [String: Any], _ k: String) -> Int { (d[k] as? NSNumber)?.intValue ?? 0 }
    return list.map { PortPower(port: i($0, "PortIndex"), mw: i($0, "Watts"), mv: i($0, "AdapterVoltage"), ma: i($0, "Current")) }
        .filter { $0.port > 0 }
}

func readUSBDevices() -> [USBDevice] {
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(it) }
    var r: [USBDevice] = []
    while case let s = IOIteratorNext(it), s != 0 {
        defer { IOObjectRelease(s) }
        func p(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        // Walk up to the controller port that knows which USB-C receptacle it is.
        var port = 0, e = s
        IOObjectRetain(e)
        for _ in 0..<10 {
            if let d = IORegistryEntryCreateCFProperty(e, "usb-c-port-number" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data, d.count >= 4 {
                port = Int(d.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }); break
            }
            var parent: io_registry_entry_t = 0
            let ok = IORegistryEntryGetParentEntry(e, kIOServicePlane, &parent) == KERN_SUCCESS
            IOObjectRelease(e)
            guard ok else { e = 0; break }
            e = parent
        }
        if e != 0 { IOObjectRelease(e) }
        guard port > 0 else { continue }
        let name = (p("kUSBProductString") ?? p("USB Product Name")) as? String ?? L("USB device")
        r.append(USBDevice(name: name, vendor: p("kUSBVendorString") as? String, vendorID: (p("idVendor") as? NSNumber)?.intValue ?? 0,
                           serial: p("kUSBSerialNumberString") as? String, deviceClass: (p("bDeviceClass") as? NSNumber)?.intValue ?? 0, port: port))
    }
    return r
}

/// An iPhone or iPad on USB, read through Apple's MobileDevice framework (the one Finder uses).
/// Battery details need the device to trust this Mac; nothing here asks it to.
struct PhoneInfo: Equatable {
    var serial: String                 // device identifier without "-": the USB serial number
    var model: String, isTablet: Bool
    var trusted: Bool
    var percent: Int?, charging = false, full = false
    var batteryMV: Int?, batteryMA: Int?           // into the battery
    var mAh: Int?, maxMAh: Int?, nominalMAh: Int?, designMAh: Int?, cycles: Int?
}

/// AirPods levels, as macOS reports them over Bluetooth for AirPods paired with this Mac.
struct BudsInfo: Equatable { var caseLevel: Int?, left: Int?, right: Int?, charging = false }

/// Function table for the private MobileDevice framework, loaded at run time.
private struct MobileDeviceAPI {
    typealias Dev = UnsafeMutableRawPointer
    typealias Callback = @convention(c) (UnsafeRawPointer?, UnsafeMutableRawPointer?) -> Void
    let subscribe: @convention(c) (Callback, UInt32, UInt32, UnsafeMutableRawPointer?, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32
    let connect, validate, startSession, stopSession, disconnect, interface: @convention(c) (Dev) -> Int32
    let identifier: @convention(c) (Dev) -> Unmanaged<CFString>?
    let copyValue: @convention(c) (Dev, CFString?, CFString) -> Unmanaged<CFTypeRef>?
    let startService: @convention(c) (Dev, CFString, CFDictionary?, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32
    let send: @convention(c) (UnsafeMutableRawPointer, CFPropertyList, Int) -> Int32
    let receive: @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Unmanaged<CFPropertyList>?>, UnsafeMutablePointer<Int>?) -> Int32
    let invalidate: @convention(c) (UnsafeMutableRawPointer) -> Void

    init?() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MobileDevice.framework/MobileDevice", RTLD_NOW) else { return nil }
        func f<T>(_ n: String) -> T? { dlsym(h, n).map { unsafeBitCast($0, to: T.self) } }
        guard let a: @convention(c) (Callback, UInt32, UInt32, UnsafeMutableRawPointer?, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32 = f("AMDeviceNotificationSubscribe"),
              let b: @convention(c) (Dev) -> Int32 = f("AMDeviceConnect"), let c: @convention(c) (Dev) -> Int32 = f("AMDeviceValidatePairing"),
              let d: @convention(c) (Dev) -> Int32 = f("AMDeviceStartSession"), let e: @convention(c) (Dev) -> Int32 = f("AMDeviceStopSession"),
              let g: @convention(c) (Dev) -> Int32 = f("AMDeviceDisconnect"), let i: @convention(c) (Dev) -> Int32 = f("AMDeviceGetInterfaceType"),
              let j: @convention(c) (Dev) -> Unmanaged<CFString>? = f("AMDeviceCopyDeviceIdentifier"),
              let k: @convention(c) (Dev, CFString?, CFString) -> Unmanaged<CFTypeRef>? = f("AMDeviceCopyValue"),
              let l: @convention(c) (Dev, CFString, CFDictionary?, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32 = f("AMDeviceSecureStartService"),
              let m: @convention(c) (UnsafeMutableRawPointer, CFPropertyList, Int) -> Int32 = f("AMDServiceConnectionSendMessage"),
              let n: @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Unmanaged<CFPropertyList>?>, UnsafeMutablePointer<Int>?) -> Int32 = f("AMDServiceConnectionReceiveMessage"),
              let o: @convention(c) (UnsafeMutableRawPointer) -> Void = f("AMDServiceConnectionInvalidate")
        else { return nil }
        subscribe = a; connect = b; validate = c; startSession = d; stopSession = e; disconnect = g; interface = i
        identifier = j; copyValue = k; startService = l; send = m; receive = n; invalidate = o
    }
}

/// Watches iPhones/iPads (MobileDevice) and AirPods levels (Bluetooth) off the main thread.
final class DeviceMonitor: @unchecked Sendable {
    private let api = MobileDeviceAPI()
    private let q = DispatchQueue(label: "io.github.mirakoz.chargesurf.devices", qos: .utility)
    private let lock = NSLock()
    private var handles: [String: UnsafeMutableRawPointer] = [:]   // serial -> retained AMDevice (on q)
    private var _phones: [String: PhoneInfo] = [:]
    private var _buds: BudsInfo?
    private var lastPhoneRead = 0.0, lastBudsRead = 0.0, busy = false
    private var note: UnsafeMutableRawPointer?

    var phones: [String: PhoneInfo] { lock.lock(); defer { lock.unlock() }; return _phones }
    var buds: BudsInfo? { lock.lock(); defer { lock.unlock() }; return _buds }

    init() {
        guard let api else { return }
        let cb: MobileDeviceAPI.Callback = { info, ctx in
            guard let info, let ctx, let dev = info.load(as: UnsafeMutableRawPointer?.self) else { return }
            let msg = info.load(fromByteOffset: MemoryLayout<UnsafeRawPointer>.size, as: UInt32.self)
            Unmanaged<DeviceMonitor>.fromOpaque(ctx).takeUnretainedValue().deviceEvent(dev, msg)
        }
        _ = api.subscribe(cb, 0, 0, Unmanaged.passUnretained(self).toOpaque(), &note)
    }

    private func deviceEvent(_ dev: UnsafeMutableRawPointer, _ msg: UInt32) {
        guard let api, api.interface(dev) == 1, let id = api.identifier(dev)?.takeRetainedValue() else { return }   // 1 = USB
        let serial = (id as String).replacingOccurrences(of: "-", with: "")
        if msg == 1 {
            let retained = Unmanaged<AnyObject>.fromOpaque(dev).retain().toOpaque()
            q.async { [self] in
                if let old = handles[serial] { Unmanaged<AnyObject>.fromOpaque(old).release() }
                handles[serial] = retained
                lastPhoneRead = 0
            }
        } else if msg == 2 {
            q.async { [self] in
                if let old = handles.removeValue(forKey: serial) { Unmanaged<AnyObject>.fromOpaque(old).release() }
                lock.lock(); _phones[serial] = nil; lock.unlock()
            }
        }
    }

    /// Called every few seconds; reads phones about once a minute and AirPods only when a case is plugged in.
    func tick(wantBuds: Bool) {
        q.async { [self] in
            guard !busy else { return }
            let now = Date().timeIntervalSince1970
            let phonesDue = !handles.isEmpty && now - lastPhoneRead > 60
            let budsDue = wantBuds && now - lastBudsRead > 15
            if !wantBuds && _buds != nil { lock.lock(); _buds = nil; lock.unlock() }
            guard phonesDue || budsDue else { return }
            busy = true
            if phonesDue {
                lastPhoneRead = now
                var result: [String: PhoneInfo] = [:]
                for (serial, dev) in handles { result[serial] = readPhone(dev, serial: serial) }
                lock.lock(); _phones = result; lock.unlock()
            }
            if budsDue {
                lastBudsRead = now
                let b = DeviceMonitor.readBuds()
                lock.lock(); _buds = b; lock.unlock()
            }
            busy = false
        }
    }

    /// For --preview: lets the USB connect events arrive, then reads everything once.
    func readNow(wantBuds: Bool) {
        let end = Date().addingTimeInterval(2.5)
        while Date() < end { CFRunLoopRunInMode(.defaultMode, 0.1, false) }
        q.sync { lastPhoneRead = 0; lastBudsRead = 0 }
        tick(wantBuds: wantBuds)
        q.sync {}
    }

    private func readPhone(_ d: UnsafeMutableRawPointer, serial: String) -> PhoneInfo? {
        guard let api, api.connect(d) == 0 else { return nil }
        func value(_ domain: String?, _ key: String) -> Any? { api.copyValue(d, domain as CFString?, key as CFString)?.takeRetainedValue() }
        let cls = value(nil, "DeviceClass") as? String ?? "iPhone"
        var info = PhoneInfo(serial: serial, model: value(nil, "MarketingName") as? String ?? cls, isTablet: cls == "iPad", trusted: false)
        var service: UnsafeMutableRawPointer?
        if api.validate(d) == 0, api.startSession(d) == 0 {
            info.trusted = true
            info.percent = (value("com.apple.mobile.battery", "BatteryCurrentCapacity") as? NSNumber)?.intValue
            info.charging = value("com.apple.mobile.battery", "BatteryIsCharging") as? Bool ?? false
            info.full = value("com.apple.mobile.battery", "FullyCharged") as? Bool ?? false
            if api.startService(d, "com.apple.mobile.diagnostics_relay" as CFString, nil, &service) != 0 { service = nil }
            _ = api.stopSession(d)
        }
        _ = api.disconnect(d)
        guard let c = service else { return info }
        defer { _ = api.send(c, ["Request": "Goodbye"] as CFDictionary, 100); api.invalidate(c) }   // 100 = XML plist
        guard api.send(c, ["Request": "IORegistry", "EntryClass": "AppleSmartBattery"] as CFDictionary, 100) == 0 else { return info }
        var out: Unmanaged<CFPropertyList>?
        guard api.receive(c, &out, nil) == 0, let reply = out?.takeRetainedValue() as? [String: Any],
              let io = (reply["Diagnostics"] as? [String: Any])?["IORegistry"] as? [String: Any] else { return info }
        func n(_ d: [String: Any]?, _ k: String) -> Int? { (d?[k] as? NSNumber)?.intValue }
        let bd = io["BatteryData"] as? [String: Any]
        info.batteryMV = n(io, "Voltage"); info.batteryMA = n(io, "InstantAmperage") ?? n(io, "Amperage")
        info.cycles = n(io, "CycleCount")
        info.mAh = n(bd, "AppleRawCurrentCapacity"); info.maxMAh = n(bd, "AppleRawMaxCapacity")
        info.nominalMAh = n(bd, "NominalChargeCapacity"); info.designMAh = n(bd, "DesignCapacity")
        if info.percent == nil { info.percent = n(io, "CurrentCapacity") }
        return info
    }

    /// AirPods levels from macOS's accessory power sources: the same live Bluetooth LE readings
    /// the battery widget uses. They also arrive while the AirPods are connected to an iPhone,
    /// as long as they are paired with this Mac (same Apple Account) and Bluetooth is on.
    private static func readBuds() -> BudsInfo? {
        typealias ByType = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let sym = dlsym(h, "IOPSCopyPowerSourcesByType"),
              let info = unsafeBitCast(sym, to: ByType.self)(0)?.takeRetainedValue(),   // 0: every source, accessories included
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        let sources = list.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
            .filter { $0["Type"] as? String == "Accessory Source" }
        func level(_ d: [String: Any]?) -> Int? { (d?["Current Capacity"] as? NSNumber)?.intValue }
        // The case on the cable reports AC power; prefer it if more than one AirPods is around.
        let cases = sources.filter { $0["Part Identifier"] as? String == "Case" }
        guard let c = cases.first(where: { $0["Power Source State"] as? String == "AC Power" }) ?? cases.first else { return nil }
        let group = c["Group Identifier"] as? String
        let buds = sources.first { $0["Part Identifier"] as? String == "Combined" && $0["Group Identifier"] as? String == group }
        let parts = buds?["Combined Parts"] as? [[String: Any]] ?? []
        func part(_ id: String) -> [String: Any]? { parts.first { $0["Part Identifier"] as? String == id } }
        return BudsInfo(caseLevel: level(c), left: level(part("Left")), right: level(part("Right")),
                        charging: c["Is Charging"] as? Bool ?? false)
    }
}

enum DeviceKind: Equatable { case phone, tablet, buds, accessory, unknown, other }

/// One row in the Devices tab: a device on a USB-C port, with whatever its port and battery report.
struct ChargedDevice: Identifiable, Equatable {
    struct Level: Equatable { var label: String, value: Int }
    var id: String
    var kind: DeviceKind
    var name: String
    var subtitle: String?
    var port: Int
    var power: PortPower?
    var percent: Int?
    var levels: [Level] = []        // AirPods: case, left, right
    var charging: Bool?
    var full = false
    var batteryMW: Int?             // into the device's battery
    var health: Int?, cycles: Int?
    var minutesToFull: Int?         // shown only when trusted (see ChargeEstimate.swift)
    var fullAt: Date?
    var note: String?
}

/// Puts ports, USB devices, phones and AirPods together. One row per port with power or a
/// device on it; accessories (adapters, hubs) are listed but never treated as charging.
func composeDevices(ports: [PortPower], usb: [USBDevice], phones: [String: PhoneInfo], buds: BudsInfo?) -> [ChargedDevice] {
    var rows: [ChargedDevice] = []
    let portNumbers = Set(ports.filter { $0.mw >= 250 }.map(\.port)).union(usb.map(\.port)).sorted()
    for n in portNumbers {
        let power = ports.first { $0.port == n }
        let here = usb.filter { $0.port == n }
        let phone = here.compactMap { d in d.serial.flatMap { phones[$0] } }.first
        let budsCase = here.first(where: \.isAppleCase)
        let main = here.first { d in d.serial.flatMap { phones[$0] } != nil } ?? budsCase ?? here.first { !$0.isAccessory } ?? here.first
        var row = ChargedDevice(id: "port\(n)", kind: .other, name: main?.name ?? L("Device without data connection"),
                                subtitle: nil, port: n, power: power)
        if let p = phone {
            row.id = p.serial; row.kind = p.isTablet ? .tablet : .phone; row.name = p.model
            row.percent = p.percent; row.charging = p.charging; row.full = p.full
            if let mv = p.batteryMV, let ma = p.batteryMA, ma > 0 { row.batteryMW = mv * ma / 1000 }
            if let nom = p.nominalMAh, let des = p.designMAh, des > 0 { row.health = Int((Double(nom) * 100 / Double(des)).rounded()) }
            row.cycles = p.cycles
            if !p.trusted { row.note = L("Unlock it and tap Trust to see its battery.") }
            else if !p.charging && !p.full && (p.percent ?? 0) < 100 { row.note = L("Not charging right now (the device may be holding its charge).") }
        } else if let c = budsCase {
            row.id = "buds\(n)"; row.kind = .buds; row.name = L("AirPods charging case")
            _ = c
            if let b = buds {
                row.percent = b.caseLevel
                row.levels = [(L("Case"), b.caseLevel), (L("Left"), b.left), (L("Right"), b.right)]
                    .compactMap { l, v in v.map { ChargedDevice.Level(label: l, value: $0) } }
                row.full = (b.caseLevel ?? 0) >= 100
                row.charging = b.charging
            } else {
                row.note = L("Levels show when Bluetooth is on and the AirPods are paired with this Mac.")
            }
        } else if let d = main {
            row.kind = d.isAccessory ? .accessory : .other
            row.subtitle = d.vendor.flatMap { $0.allSatisfy { $0 == "x" || $0 == " " } ? nil : $0 }
            if !d.isAccessory { row.note = L("It does not report a battery level.") }
        } else {
            row.kind = .unknown
            row.note = L("Charging only, so it cannot report its battery.")
        }
        rows.append(row)
    }
    return rows
}

// MARK: - What keeps the Mac awake

/// A process holding a power assertion that stops idle sleep (or keeps the display on).
struct SleepBlocker: Identifiable, Equatable {
    var id: String { "\(pid)-\(display)" }
    let pid: Int32
    let name: String
    let display: Bool          // keeps the display on (which also keeps the Mac awake)
    let since: Date?
}

/// Read-only list of what keeps the Mac awake, from powerd's assertions by process (what
/// `pmset -g assertions` prints). Assertions younger than a minute and powerd's own, short-lived
/// ones are left out, so the list does not flicker.
func readSleepBlockers() -> [SleepBlocker] {
    var u: Unmanaged<CFDictionary>?
    guard IOPMCopyAssertionsByProcess(&u) == kIOReturnSuccess,
          let byPID = u?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
    let systemTypes: Set<String> = ["PreventUserIdleSystemSleep", "PreventSystemSleep", "NoIdleSleepAssertion"]
    let displayTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]
    let skip: Set<String> = ["powerd", "runningboardd", "apsd", "WindowServer", "ChargeSurf"]
    var out: [String: SleepBlocker] = [:]
    for (pidNum, list) in byPID {
        let pid = pidNum.int32Value
        for a in list {
            guard let type = a["AssertType"] as? String, systemTypes.contains(type) || displayTypes.contains(type),
                  (a["AssertLevel"] as? NSNumber)?.intValue ?? 255 != 0 else { continue }
            let process = a["Process Name"] as? String ?? ""
            if skip.contains(process) { continue }
            let since = a["AssertStartWhen"] as? Date
            if let s = since, Date().timeIntervalSince(s) < 60 { continue }
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? (process.isEmpty ? "pid \(pid)" : process)
            let display = displayTypes.contains(type)
            let key = "\(pid)"
            if let old = out[key] {
                // One row per process: "keeps the display on" wins, and the oldest start time.
                out[key] = SleepBlocker(pid: pid, name: name, display: old.display || display,
                                        since: [old.since, since].compactMap { $0 }.min())
            } else {
                out[key] = SleepBlocker(pid: pid, name: name, display: display, since: since)
            }
        }
    }
    return out.values.sorted { ($0.since ?? .distantFuture) < ($1.since ?? .distantFuture) }
}

// MARK: - Battery health

/// Maximum capacity and condition as System Settings > Battery shows them. macOS 27 no longer
/// publishes the raw capacity keys in the registry, so this asks system_profiler (about 0.2 s).
struct BatteryHealth: Equatable { var maxCapacity: Int?, condition: String? }

func readBatteryHealth() -> BatteryHealth? {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
    p.arguments = ["SPPowerDataType", "-json"]
    p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let sections = root["SPPowerDataType"] as? [[String: Any]],
          let h = sections.lazy.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first else { return nil }
    let cap = (h["sppower_battery_health_maximum_capacity"] as? String).flatMap { Int($0.filter(\.isNumber)) }
    return BatteryHealth(maxCapacity: cap, condition: h["sppower_battery_health"] as? String)
}

// MARK: - Model

enum PowerState { case charging, idle, draining, battery }

@MainActor
final class Model: ObservableObject {
    @Published var settings = Settings()
    @Published var status: [String: String] = [:]
    @Published var percent = 0
    @Published var rawPercent: Int?         // the battery's own level (remaining / full-charge capacity)
    @Published var section = WindowSection.normalized(UserDefaults.standard.string(forKey: Pref.section) ?? "battery") {   // main window page
        didSet { UserDefaults.standard.set(section, forKey: Pref.section) }
    }
    @Published var power = PowerState.idle
    @Published var amps = 0                 // mA, positive = charging
    @Published var capacity = 0             // full-charge capacity, mAh
    @Published var timeToEmpty: Int?        // minutes, on battery
    @Published var timeToFull: Int?         // minutes to 100%, from macOS, while charging
    @Published var adapterRate: Double?     // estimated charge current from adapter power, mA
    @Published var error: String?
    @Published var charger: ChargerInfo?
    @Published var powerNow: PowerNow?
    @Published var samples: [PowerSample] = []
    @Published var devices: [ChargedDevice] = []
    @Published var lowPowerMode = false     // macOS Low Power Mode is active right now
    @Published var stats: [String: DayStats] = [:]
    @Published var fullByTarget: Date? = {
        let t = UserDefaults.standard.double(forKey: Pref.fullByTarget)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }()
    @Published var thermalNow: ThermalReading?
    @Published var thermal: [ThermalSample] = []          // a week of minutes (ThermalHistory.swift)
    @Published var line: [LevelPoint] = []                // eight days of the battery level (ChargeLine.swift)
    @Published var macLevels: [MacBatteryRecord.Reading] = []      // macOS's own record, for the gaps in it
    @Published var fanCount: Int?           // nil until the Mac has said; fans are only shown when it is above 0
    private var thermalDays: [String: ThermalDay] = [:]
    private var macWarmest: [String: (celsius: Double, time: Double)] = [:]
    private var nextWarmestRead = 0.0
    private let sensors = ThermalSensors()
    private var recorder = ThermalRecorder()
    private var lastThermalRead = 0.0, lastThermalSave = 0.0
    private var readingThermal = false
    var thermalPageOpen = false
    var hasFan: Bool { (fanCount ?? 0) > 0 }
    @Published var fanRange: ClosedRange<Double>?       // nil when ChargeSurf can't control this Mac's fan
    @Published var fanState = "auto"        // from the service: auto, manual, raised, busy, failed, unsupported
    var lacksFanControl: Bool { (Int(status["features"] ?? "") ?? 0) < 5 }
    private var lastStatsTick: Double?
    private var lastStatsSave = 0.0
    private var counter = ChargeCounter()
    private var hasMacRecord = false
    private var nextChargedFill = 0.0
    private var widgetSnapshot: WidgetSnapshot?
    private var widgetState = ""            // mode and adapter at the last widget reload
    private var widgetPercent: String?
    private var lastWidgetReload = 0.0
    @Published var cycles: Int?             // battery charge cycles
    @Published var health: BatteryHealth?   // as System Settings shows it
    @Published var sleepBlockers: [SleepBlocker] = []   // what keeps the Mac awake (Power page)
    private var lastBlockersRead = 0.0
    private var lowBatteryArmed = true      // notify once per drop below the chosen level
    private var lastHealthRead = 0.0
    var editing = false
    private let live: Bool
    private var monitor: DeviceMonitor?
    private var charges: [String: [ChargePoint]] = [:]           // DeviceChargeLog, by device
    private var chargeVerdicts: [String: ChargeEstimator.Verdict] = [:]
    private var chargeCurves: [String: [Double?]] = [:]
    private var fullArmed: Set<String> = []      // devices seen below 98%, to notify once when full
    private var lastSave = Date.distantPast
    private var timer: Timer?

    init(live: Bool = true) {
        self.live = live
        monitor = live ? DeviceMonitor() : nil
        if live { Notifier.shared.setUp() }
        samples = PowerLog.load()          // read-only in --preview; recording needs live
        charges = DeviceChargeLog.load()
        for key in charges.keys { learnCharges(key) }
        stats = StatsLog.load()
        loadThermal()
        line = ChargeLineLog.load()
        if !live { macLevels = MacBatteryRecord.levels(days: 8) }        // live: with the charged percent, hourly
        refresh()
        guard live else { return }
        // A fan request left by an earlier run of the app: it must not count for this one.
        if readKeyValues(configPath)["fan_rpm"] != nil { settings.fanRPM = 0; settings.fanUntil = 0; save() }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        status = readKeyValues(statusPath)
        if live { lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled }
        readBattery()
        readDevices()
        if live { recordStats(); recordLine(); readThermal(); readFanState(); updateFullBy(); updateWidget(); checkLowBattery(); checkCalibration(); Updates.shared.tick() }
        if live, Date().timeIntervalSince1970 - lastBlockersRead > 15 {
            lastBlockersRead = Date().timeIntervalSince1970
            let b = readSleepBlockers()
            if b != sleepBlockers { sleepBlockers = b }
        }
        if !editing && Date().timeIntervalSince(lastSave) > 4 {
            let d = readKeyValues(configPath)
            if !d.isEmpty { settings = Settings(d) }
        }
    }

    /// Keeps the widget current: writes widget.json when its numbers change, and asks
    /// WidgetKit to reload at once when the mode or the power source changes, otherwise at
    /// most every 5 minutes for a new percentage (WidgetKit limits reloads per day).
    /// The Control Center toggles are refreshed with it, so they follow changes made here.
    private func updateWidget() {
        let snap = WidgetSnapshot(
            weekInRange: StatsSummary(stats, days: 7).inRangeShare,
            devices: devices.prefix(3).map { d in
                .init(symbol: DeviceCard(d: d).icon, name: d.name,
                      percent: d.percent ?? d.levels.map(\.value).min(), charging: d.charging ?? false)
            },
            health: health?.maxCapacity)
        var changed = false
        if snap != widgetSnapshot {
            widgetSnapshot = snap
            let url = WidgetSnapshot.url
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snap) { try? data.write(to: url, options: .atomic) }
            changed = true
        }
        let state = "\(status["mode"] ?? "") \(status["adapter"] ?? "") \(daemonAlive) \(settings.fullCharge) \(settings.disabled)"
        let now = Date().timeIntervalSince1970
        let due = now - lastWidgetReload > 300 && (changed || status["percent"] != widgetPercent)
        guard state != widgetState || due else { return }
        widgetState = state
        widgetPercent = status["percent"]
        lastWidgetReload = now
        WidgetCenter.shared.reloadTimelines(ofKind: "ChargeSurfBattery")
        if #available(macOS 26.0, *) { ControlCenter.shared.reloadAllControls() }   // the toggles' on/off
    }

    /// Adds the time since the last refresh to today's totals. Gaps over 15 s (sleep, a stopped
    /// app) are not counted. Written to disk about once a minute.
    private func recordStats() {
        let now = Date().timeIntervalSince1970
        recordCharge(now)
        defer { lastStatsTick = now }
        guard let last = lastStatsTick, case let dt = now - last, dt > 0, dt < 15 else { return }
        let key = StatsLog.key(Date())
        var d = stats[key] ?? DayStats()
        if power == .battery {
            d.battery += dt
        } else if percent >= settings.lower - 1 && percent <= settings.upper + 1 {
            d.inRange += dt
        } else if percent >= 95 {
            d.high += dt
        } else {
            d.other += dt
        }
        if power != .battery && status["mode"] == "heat_protection" { d.heat = (d.heat ?? 0) + dt }
        if let c = cycles { d.cycles = c }
        if let h = health?.maxCapacity { d.health = h }
        stats[key] = d
        if now - lastStatsSave > 60 { lastStatsSave = now; StatsLog.save(stats) }
    }

    /// The level and the state, whenever one of them changes.
    private func recordLine() {
        guard percent > 0 else { return }          // not read yet
        let p = LevelPoint(ts: Date().timeIntervalSince1970, percent: percent, state: state == "?" ? ChargeLine.unknown : state)
        guard ChargeLine.due(line.last, p) else { return }
        line.append(p)
        if let first = line.first, first.ts < p.ts - ChargeLine.keep - 86400 {
            line.removeAll { $0.ts < p.ts - ChargeLine.keep }
            ChargeLineLog.rewrite(line)
        } else {
            ChargeLineLog.append(p)
        }
    }

    /// The battery's line over the last `days` days, up to now.
    func lineParts(days: Int) -> [ChargeLine.Part] {
        let now = Date().timeIntervalSince1970
        return ChargeLine.parts(line, mac: macLevels, from: now - Double(days) * 86400, to: now)
    }

    /// Sample week for --demo, ending in the state shown. The last day has something of everything.
    private func demoLine() {
        macLevels = []
        var parts: [(hours: Double, to: Double, state: String)] = []
        for day in 0..<7 {
            let v = Double((day * 5) % 7)
            parts += [(9.5, 78 - v / 3, "sailing"), (2.5 + v / 4, 52 + v, "battery"), (1.1, 80, "charging"), (10.9 - v / 4, 79, "sailing")]
        }
        parts += [(7.2, 78, "sailing"), (3.4, 57, "battery"), (0.45, 68, "charging"), (0.35, 68, "heat_protection"), (0.5, 80, "charging")]
        switch state {
        case "charging": parts += [(5.6, 79, "sailing"), (3.9, 48, "battery"), (0.3, Double(percent), "charging")]
        case "battery": parts += [(8.2, 79, "sailing"), (1.6, Double(percent), "battery")]
        case "heat_protection": parts += [(6.5, 79, "sailing"), (2.8, 57, "battery"), (0.4, Double(percent), "charging"), (0.2, Double(percent), state)]
        default: parts += [(4.6, 79, "sailing"), (0.9, Double(percent), "battery"), (4.5, Double(percent), state)]
        }
        let now = Date().timeIntervalSince1970
        var t = now - parts.reduce(0) { $0 + $1.hours } * 3600, level = 79.0
        line = []
        for p in parts {
            let n = Int(p.hours * 6) + 1
            for i in 0..<n {
                line.append(LevelPoint(ts: t + p.hours * 3600 * Double(i) / Double(n), percent: Int((level + (p.to - level) * Double(i) / Double(n)).rounded()), state: p.state))
            }
            t += p.hours * 3600; level = p.to
        }
        line.append(LevelPoint(ts: now, percent: percent, state: state))
    }

    // MARK: Temperature and fan

    private func loadThermal() {
        let stored = ThermalLog.load()
        thermal = stored.list
        if live, stored.old { ThermalLog.rewrite(stored.list) }
        thermalDays = ThermalLog.loadDays()
        // The daily file is written once an hour; the minutes know the rest.
        var counted: [String: ThermalDay] = [:]
        for x in thermal { counted[StatsLog.key(Date(timeIntervalSince1970: x.ts)), default: ThermalDay()].add(x) }
        for (k, d) in counted where d.secs > thermalDays[k]?.secs ?? 0 { thermalDays[k] = d }
        if !live {           // --preview: once, without recording
            let r = sensors.readNow()
            thermalNow = r.reading; fanCount = r.fans; fanRange = r.range
            macWarmest = MacBatteryRecord.loadWarmest(days: 40) { StatsLog.key($0) }
        }
    }

    /// Every 12 seconds, and with each refresh while the Temperature page is open.
    private func readThermal() {
        let now = Date().timeIntervalSince1970
        guard !readingThermal, thermalPageOpen || now - lastThermalRead >= 11 else { return }
        readingThermal = true
        lastThermalRead = now
        sensors.read { [weak self] r in
            guard let self else { return }
            readingThermal = false
            if r.reading != thermalNow { thermalNow = r.reading }
            if let n = r.fans, n != fanCount { fanCount = n }
            if r.range != fanRange { fanRange = r.range }
            if let x = recorder.add(r.reading, at: Date().timeIntervalSince1970) { record(x) }
        }
        if now >= nextWarmestRead {
            nextWarmestRead = now + 3600
            macWarmest = MacBatteryRecord.loadWarmest(days: 40) { StatsLog.key($0) }
        }
    }

    private func readFanState() {
        guard hasFan else { return }
        let s = readKeyValues("/Library/Application Support/ChargeSurf/fan-status")["state"] ?? "auto"
        if s != fanState { fanState = s }
    }

    /// Asks the service for a fan speed; 0 gives the fan back to macOS. `minutes` 0: until changed.
    func setFan(_ rpm: Int, minutes: Int) {
        settings.fanRPM = rpm
        settings.fanUntil = rpm > 0 && minutes > 0 ? Int(Date().timeIntervalSince1970) + minutes * 60 : 0
        save()
    }

    private func record(_ x: ThermalSample) {
        thermal.append(x)
        if let first = thermal.first, first.ts < x.ts - ThermalLog.keep - 86400 {
            thermal.removeAll { $0.ts < x.ts - ThermalLog.keep }
            ThermalLog.rewrite(thermal)
        } else {
            ThermalLog.append(x)
        }
        thermalDays[StatsLog.key(Date(timeIntervalSince1970: x.ts)), default: ThermalDay()].add(x)
        if x.ts - lastThermalSave > 3600 {
            lastThermalSave = x.ts
            ThermalLog.save(thermalDays, since: StatsLog.key(Date().addingTimeInterval(-400 * 86400)))
        }
    }

    /// One day's figures. The battery's highest temperature also comes from macOS's battery
    /// record, which covers the time ChargeSurf wasn't running.
    func thermalDay(_ date: Date) -> ThermalDay {
        let key = StatsLog.key(date)
        var d = thermalDays[key] ?? ThermalDay()
        if let w = macWarmest[key] { d.add(ThermalDay(batteryMax: w.celsius, batteryMaxAt: w.time)) }
        return d
    }

    func thermalDays(_ n: Int) -> [ThermalHistoryView.DayOf] {
        let today = Calendar.current.startOfDay(for: Date())
        return (0..<n).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }.map { .init(date: $0, d: thermalDay($0)) }
    }

    /// Sample week for --demo: office days with a few heavy jobs. `fan`: false draws a Mac without one.
    private func demoThermal(fan: Bool) {
        fanCount = fan ? 1 : 0; fanRange = fan ? 2000...6000 : nil
        macWarmest = [:]; thermalDays = [:]
        let now = Date().timeIntervalSince1970
        var list: [ThermalSample] = [], chip = 38.0, speed = 0.0, cooling = 0
        for k in 0..<(7 * 1440) {
            let ts = now - Double(7 * 1440 - 1 - k) * 60
            let c = Calendar.current.dateComponents([.hour, .minute, .weekday], from: Date(timeIntervalSince1970: ts))
            let h = Double(c.hour!) + Double(c.minute!) / 60
            guard h >= 8.5, h < 23 else { chip = 34; speed = 0; continue }
            let heavy = (h > 10.4 && h < 11) || (h > 15 && h < 15.7 && c.weekday! % 2 == 0) || (h > 20.5 && h < 20.8)
            let goal = heavy ? (fan ? 88.0 : 96) : 43 + 5 * sin(h * 2.3) + 3 * sin(h * 7.1)
            chip += (goal - (speed > 0 ? 9 : 0) - chip) * 0.2
            if fan { if chip > 72 { cooling = 14 } else if cooling > 0 { cooling -= 1 }; speed = cooling > 0 ? 2000 + max(0, chip - 62) * 90 : 0 }
            list.append(ThermalSample(ts: ts, secs: 60, chip: chip, chipMax: chip + 4, battery: 28.5 + (chip - 40) * (fan ? 0.165 : 0.13) + sin(h * 0.5),
                                      ssd: 31 + (chip - 40) * 0.2, fan: fan ? speed : nil, fanMax: fan ? speed : nil,
                                      fanOn: speed > 0 ? 60 : 0, hot: !fan && chip > 93 ? 60 : 0))
        }
        thermal = list
        for x in list { thermalDays[StatsLog.key(Date(timeIntervalSince1970: x.ts)), default: ThermalDay()].add(x) }
        for i in 8..<60 {
            let day = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(-i) * 86400), v = Double((i * 7) % 11)
            let at = day.timeIntervalSince1970 + 15 * 3600
            thermalDays[StatsLog.key(day)] = ThermalDay(secs: 40_000, chipMax: 74 + v * 1.6, chipMaxAt: at, batteryMax: 31 + v * 0.35, batteryMaxAt: at,
                                                        fanOn: fan ? v * 420 : nil, fanTurns: v * 420 * 2900, fanMax: fan ? 2400 + v * 180 : nil, hot: fan ? 0 : v * 40)
        }
        thermalNow = ThermalReading(chip: 46.2, battery: 30.6, ssd: 33.1, fan: fan ? 2480 : nil, level: 0)
    }

    /// Counts the percent charged today. What happened while the app was closed or the Mac asleep
    /// is taken from macOS's battery record, on the right day; without that record, a rise seen
    /// after a gap counts for today.
    private func recordCharge(_ now: Double) {
        guard percent > 0 else { return }          // not read yet
        if lastStatsTick.map({ now - $0 >= 15 }) ?? true {
            nextChargedFill = 0
            if hasMacRecord { counter = ChargeCounter() }
        }
        if now >= nextChargedFill {
            // Right after a gap the record may still be a few minutes behind: look again soon.
            nextChargedFill = now + (nextChargedFill == 0 ? 300 : 3600)
            let days = MacBatteryRecord.load(days: 60)
            macLevels = MacBatteryRecord.levels(days: 8)
            hasMacRecord = !days.isEmpty
            for (day, n) in days where n > (stats[day]?.charged ?? -1) { stats[day, default: DayStats()].charged = n }
        }
        let n = counter.add(percent)
        let key = StatsLog.key(Date())
        if n > 0 || stats[key]?.charged == nil { stats[key, default: DayStats()].charged = (stats[key]?.charged ?? 0) + n }
    }

    // MARK: Full by (scheduled top-up)

    var fullByMinutes: Int {
        get { UserDefaults.standard.object(forKey: Pref.fullByTime) as? Int ?? 8 * 60 }
        set { UserDefaults.standard.set(newValue, forKey: Pref.fullByTime); objectWillChange.send() }
    }
    /// Repeat "Full by" on these weekdays (bit 0 = Sunday ... bit 6 = Saturday); 0 = one time only.
    @Published var fullByDays = UserDefaults.standard.integer(forKey: Pref.fullByDays)
    /// True when the background service is new enough to run scheduled top-ups.
    var daemonSchedules: Bool { status["schedule"] == "1" }
    /// The installed daemon knows sleep_stop and low_power_below.
    var daemonHasSleepAndAutoLowPower: Bool { (Int(status["features"] ?? "") ?? 0) >= 2 }
    /// The running service predates sleep and automatic Low Power Mode, so those settings need an update.
    var lacksSleepFeatures: Bool { daemonAlive && !daemonHasSleepAndAutoLowPower }
    /// macOS is recalibrating the battery: it charges to 100% and ignores every charge limit until then.
    var macosCalibrating: Bool {
        status["macos_calibration"] == "1" && daemonAlive && !settings.disabled && power != .battery && percent < 100
    }
    /// The percentage to show: macOS's, or the battery's own level if the user chose that.
    var shownPercent: Int {
        UserDefaults.standard.bool(forKey: Pref.hardwarePercent) ? (rawPercent ?? percent) : percent
    }

    /// The next time of day `minutes` after midnight, at least 15 minutes from now, on one of
    /// the chosen weekdays (`days`, bit 0 = Sunday; 0 = any day).
    func nextOccurrence(_ minutes: Int, days: Int = 0, after: Date = Date()) -> Date {
        let cal = Calendar.current
        let soonest = max(Date(), after).addingTimeInterval(900)
        let start = cal.startOfDay(for: soonest)
        for d in 0...8 {
            guard let day = cal.date(byAdding: .day, value: d, to: start),
                  let at = cal.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) else { continue }
            let weekday = cal.component(.weekday, from: at)          // 1 = Sunday
            if at > soonest && (days == 0 || days & (1 << (weekday - 1)) != 0) { return at }
        }
        return soonest.addingTimeInterval(86400)
    }

    /// When charging has to start: the time to 100% at the current rate, plus 15 minutes.
    var fullByStart: Date? {
        guard let t = fullByTarget else { return nil }
        let mins = (minutesToCharge(to: 100) ?? (percent >= 100 ? 0 : 150)) + 15
        return max(Date(), t.addingTimeInterval(Double(-mins * 60)))
    }

    func setFullBy(_ on: Bool) {
        fullByTarget = on ? nextOccurrence(fullByMinutes, days: fullByDays) : nil
        UserDefaults.standard.set(fullByTarget?.timeIntervalSince1970 ?? 0, forKey: Pref.fullByTarget)
        if !on, settings.fullChargeAt != 0 { settings.fullChargeAt = 0; save() }
        updateFullBy()
    }

    func setFullByTime(_ minutes: Int) {
        fullByMinutes = minutes
        if fullByTarget != nil { setFullBy(true) }
    }

    /// Once, every day, weekdays or weekends. Moves a pending Full by to the next chosen day.
    func setFullByDays(_ days: Int) {
        fullByDays = days
        UserDefaults.standard.set(days, forKey: Pref.fullByDays)
        if fullByTarget != nil { setFullBy(true) }
    }

    /// Keeps the daemon's start time in step with the charge level, and ends the schedule once
    /// the battery is full or the time has passed.
    private func updateFullBy() {
        guard let target = fullByTarget, live else { return }
        let now = Date()
        if now > target.addingTimeInterval(600) || (percent >= 100 && !settings.fullCharge && now > (fullByStart ?? now)) {
            // Done for this time: a repeating Full by moves on to the next chosen day.
            fullByTarget = fullByDays != 0 ? nextOccurrence(fullByMinutes, days: fullByDays, after: max(now, target)) : nil
            UserDefaults.standard.set(fullByTarget?.timeIntervalSince1970 ?? 0, forKey: Pref.fullByTarget)
            if settings.fullChargeAt != 0 { settings.fullChargeAt = 0; save() }
            return
        }
        guard !settings.fullCharge, let start = fullByStart else { return }
        let at = Int(start.timeIntervalSince1970)
        if abs(at - settings.fullChargeAt) > 300 { settings.fullChargeAt = at; save() }
    }

    /// A notification when the Mac is on battery and drops to the chosen level (Settings > General).
    /// Once per drop: it is armed again above that level or on adapter power.
    private func checkLowBattery() {
        let level = UserDefaults.standard.integer(forKey: Pref.lowBattery)
        guard level > 0, percent > 0 else { lowBatteryArmed = true; return }
        if power != .battery || percent > level { lowBatteryArmed = true; return }
        if lowBatteryArmed {
            lowBatteryArmed = false
            Notifier.shared.lowBattery(percent, timeLeft: timeToEmpty)
        }
    }

    /// A notification when macOS starts to calibrate the battery. Unplugging, plugging in again or
    /// reopening the app during the same calibration must not repeat it, so at most one in 12 hours.
    private func checkCalibration() {
        guard macosCalibrating, Notifier.calibrationEnabled else { return }
        let now = Date().timeIntervalSince1970, last = UserDefaults.standard.double(forKey: Pref.calibrationNotified)
        guard Model.calibrationNoticeDue(last: last, now: now) else { return }
        UserDefaults.standard.set(now, forKey: Pref.calibrationNotified)
        Notifier.shared.calibrating()
    }
    /// A time in the future (the clock was set back) doesn't count.
    nonisolated static func calibrationNoticeDue(last: Double, now: Double) -> Bool { last > now || now - last >= 12 * 3600 }

    private static func smartBattery(_ key: String) -> Any? {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        return IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private func readBattery() {
        if let v = Model.smartBattery("InstantAmperage") as? NSNumber { amps = v.intValue }
        cycles = (Model.smartBattery("CycleCount") as? NSNumber)?.intValue
        // Maximum capacity changes slowly; read it at launch and then every six hours.
        let now = Date().timeIntervalSince1970
        if now - lastHealthRead > 6 * 3600 {
            lastHealthRead = now
            if live {
                DispatchQueue.global(qos: .utility).async {
                    let h = readBatteryHealth()
                    Task { @MainActor [weak self] in if let h { self?.health = h } }
                }
            } else {
                health = readBatteryHealth()
            }
        }
        if let d = Model.smartBattery("BatteryData") as? [String: Any], let fcc = d["FullChargeCapacity"] as? Int, fcc > 0 {
            capacity = fcc
        }
        // Fallback charge-current estimate when no charge has been observed yet:
        // (adapter watts x ~85% efficiency - current system load) / battery voltage.
        adapterRate = nil
        if let ad = Model.smartBattery("AdapterDetails") as? [String: Any], let watts = ad["Watts"] as? Int, watts > 0,
           let mv = (Model.smartBattery("Voltage") as? NSNumber)?.doubleValue, mv > 0 {
            let loadMW = ((Model.smartBattery("PowerTelemetryData") as? [String: Any])?["SystemLoad"] as? Int).map(Double.init) ?? 10_000
            let ma = (Double(watts) * 1000 * 0.85 - loadMW) / mv * 1000
            let cap = capacity > 0 ? 0.7 * Double(capacity) : 4000
            if ma > 300 { adapterRate = min(ma, cap) }
        }
        if let bd = Model.smartBattery("BatteryData") as? [String: Any],
           let rem = (bd["RemainingCapacity"] as? NSNumber)?.doubleValue, let full = (bd["FullChargeCapacity"] as? NSNumber)?.doubleValue, full > 0 {
            rawPercent = min(100, Int((rem / full * 100).rounded()))
        } else { rawPercent = nil }
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            percent = max > 0 ? Int((Double(cur) * 100 / Double(max)).rounded()) : cur
            let onAdapter = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            power = charging ? .charging : !onAdapter ? .battery : amps < -150 ? .draining : .idle
            let tte = d[kIOPSTimeToEmptyKey] as? Int ?? -1
            timeToEmpty = !onAdapter && tte > 0 ? tte : nil
            let ttf = d[kIOPSTimeToFullChargeKey] as? Int ?? -1
            timeToFull = charging && ttf > 0 ? ttf : nil
        }
        readPower()
        // Remember a smoothed charging current, so estimates also work while not charging.
        if power == .charging && amps > 300 && percent < 80 {
            let old = UserDefaults.standard.double(forKey: Pref.chargeRate)
            UserDefaults.standard.set(old > 0 ? old * 0.8 + Double(amps) * 0.2 : Double(amps), forKey: Pref.chargeRate)
        }
    }

    private func readPower() {
        func i(_ d: [String: Any], _ k: String) -> Int? { (d[k] as? NSNumber)?.intValue }
        let t = Model.smartBattery("PowerTelemetryData") as? [String: Any] ?? [:]
        if let load = i(t, "SystemLoad"), let pin = i(t, "SystemPowerIn") {
            powerNow = PowerNow(loadMW: load, inMW: pin, voltageMV: i(t, "SystemVoltageIn") ?? 0)
        } else {
            powerNow = nil
        }
        var c: ChargerInfo?
        if power != .battery, let ad = Model.smartBattery("AdapterDetails") as? [String: Any], let w = i(ad, "Watts"), w > 0 {
            let menu = (ad["UsbHvcMenu"] as? [[String: Any]] ?? []).compactMap { d -> PDProfile? in
                guard let v = i(d, "MaxVoltage"), let a = i(d, "MaxCurrent"), v > 0 else { return nil }
                return PDProfile(mv: v, ma: a)
            }
            c = ChargerInfo(watts: w, name: ad["Name"] as? String, manufacturer: ad["Manufacturer"] as? String,
                            firmware: ad["FwVersion"] as? String,
                            voltageMV: i(ad, "AdapterVoltage") ?? 0, currentMA: i(ad, "Current") ?? 0,
                            profiles: menu.sorted { $0.mv < $1.mv })
        }
        if c != charger { charger = c }

        // Record a reading whenever macOS updates its counters (about once a minute).
        guard live, let acc = i(t, "AccumulatedSystemLoad"), let n = i(t, "SystemLoadAccumulatorCount"), n > 0,
              let p = powerNow else { return }
        let boot = bootTime()
        if let last = samples.last, abs(last.boot - boot) < 60, last.acc == acc, last.count == n { return }
        let x = PowerSample(ts: Date().timeIntervalSince1970, boot: boot, acc: acc, count: n, loadMW: p.loadMW, inMW: p.inMW,
                            voltMV: p.voltageMV, adapterW: c?.watts ?? 0, adapterMV: c?.voltageMV ?? 0)
        samples.append(x)
        if let first = samples.first, first.ts < x.ts - PowerLog.keep - 3600 {
            samples.removeAll { $0.ts < x.ts - PowerLog.keep }
            PowerLog.rewrite(samples)
        } else {
            PowerLog.append(x)
        }
    }

    /// Replays the earlier charges of a device and relearns its curve (at launch and after each full charge).
    private func learnCharges(_ key: String) {
        let h = charges[key] ?? []
        chargeVerdicts[key] = ChargeEstimator.verdict(h)
        chargeCurves[key] = ChargeEstimator.curve(ChargeEstimator.sessions(h))
    }

    /// --preview --live-devices: render the Devices tab from what is plugged in now.
    func loadDevicesNow() {
        let mon = DeviceMonitor()
        monitor = mon
        mon.readNow(wantBuds: readUSBDevices().contains(where: \.isAppleCase))
        readDevices()
    }

    private func readDevices() {
        guard let monitor else { return }
        let usb = readUSBDevices()
        monitor.tick(wantBuds: usb.contains(where: \.isAppleCase))
        let now = Date().timeIntervalSince1970
        var rows = composeDevices(ports: readPortPower(), usb: usb, phones: monitor.phones, buds: monitor.buds)
        for i in rows.indices {
            guard let p = rows[i].percent, [.phone, .tablet, .buds].contains(rows[i].kind) else { continue }
            let key = rows[i].kind == .buds ? "airpods-case" : rows[i].id   // AirPods have no serial here
            let x = ChargePoint(t: now, p: min(p, 100))
            var h = charges[key] ?? []
            if let last = h.last, last.p == x.p, now - last.t < 300 {
                // unchanged: nothing to record yet
            } else {
                h.append(x)
                if live { DeviceChargeLog.append(key, x) }
                if x.p >= 100, let before = h.dropLast().last, before.p < 100, now - before.t < ChargeEstimator.gap {
                    charges[key] = h
                    learnCharges(key)                                         // a charge just finished
                }
            }
            charges[key] = h
            guard rows[i].charging != false, !rows[i].full, p < 100, chargeVerdicts[key]?.trusted == true,
                  let c = chargeCurves[key] else { continue }
            if let m = ChargeEstimator.predict(curve: c, current: ChargeEstimator.ongoing(h), now: now) {
                rows[i].minutesToFull = max(1, Int(m.rounded()))
                rows[i].fullAt = Date(timeIntervalSince1970: now + m * 60)
            }
        }
        if live, let first = charges.values.compactMap(\.first).min(by: { $0.t < $1.t }),
           first.t < now - DeviceChargeLog.keep - 86400 {
            charges = charges.mapValues { $0.filter { $0.t > now - DeviceChargeLog.keep } }.filter { !$0.value.isEmpty }
            DeviceChargeLog.rewrite(charges)
        }
        // Notify once when a device that was charging below 98% reaches full. Plugging in an
        // already full device does not notify; unplugging resets.
        for r in rows {
            guard let p = r.percent else { continue }
            let full = r.full || p >= 100
            if !full && p < 98 {
                fullArmed.insert(r.id)
            } else if full, fullArmed.remove(r.id) != nil, live, Notifier.enabled {
                Notifier.shared.deviceFull(r.name, id: r.id)
            }
        }
        fullArmed = fullArmed.filter { id in rows.contains { $0.id == id } }
        if rows != devices { devices = rows }
    }

    /// Minutes to charge from the current percentage to `target`, or nil if unknown.
    /// Linear up to 80%; the constant-voltage phase above 80% is slower (factor 1.6).
    func minutesToCharge(to target: Int) -> Int? {
        guard target > percent, capacity > 0 else { return nil }
        if target >= 100, let t = timeToFull { return t }
        let remembered = UserDefaults.standard.double(forKey: Pref.chargeRate)
        let rate = power == .charging && amps > 300 && percent < 80 ? Double(amps)
                 : remembered > 300 ? remembered : (adapterRate ?? 0)
        guard rate > 300 else { return nil }
        let knee = 80
        let fast = Double(max(0, min(target, knee) - percent))
        let slow = Double(max(0, target - max(percent, knee)))
        let mAh = (fast + slow * 1.6) / 100 * Double(capacity)
        return Int((mAh / rate * 60).rounded())
    }

    /// The level the Mac is charging toward right now, if any.
    var chargeTarget: Int? {
        guard power == .charging else { return nil }
        switch mode {
        case "full_charge", "disabled": return 100
        case "charging": return settings.upper
        default: return Int(status["target_limit"] ?? "").flatMap { $0 > percent ? $0 : nil }
        }
    }

    /// Low Power Mode as shown on the switch: a request just sent wins over the current state for a few
    /// seconds, until the daemon has applied it (if it never does, the switch falls back to the truth).
    var lowPowerShown: Bool {
        settings.lowPower >= 0 && Date().timeIntervalSince(lastSave) < 6 ? settings.lowPower == 1 : lowPowerMode
    }

    func setLowPower(_ on: Bool) {
        settings.lowPower = on ? 1 : 0
        save()
    }

    func save() {
        var s = settings
        s.upper = min(max(s.upper, 20), 99)
        s.lower = min(max(s.lower, 10), s.upper - 5)
        s.heatStop = min(max(s.heatStop, 28), 45)
        settings = s
        // The directory is root-owned; the file is admin-group writable. Write in place.
        guard let fh = FileHandle(forUpdatingAtPath: configPath) else {
            error = L("Cannot write settings. Re-run the installer: sudo ./install.sh")
            return
        }
        fh.truncateFile(atOffset: 0)
        fh.write(Data(s.fileText.utf8))
        try? fh.close()
        error = nil
        lastSave = Date()
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(configNotification as CFString), nil, nil, true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refresh() }
    }

    /// chargesurf:// links, for the Shortcuts app ("Open URLs") and scripts:
    ///   chargesurf://topup/on|off|toggle        chargesurf://protection/on|off|toggle
    ///   chargesurf://lowpower/on|off            chargesurf://limit?upper=80&lower=60
    ///   chargesurf://sleep/on|off               chargesurf://open[/overview|charge|energy|devices|stats|settings]
    /// Returns the window page to open, if the link asks for one.
    @discardableResult
    func handle(url: URL) -> String? {
        guard url.scheme?.lowercased() == "chargesurf" else { return nil }
        let command = (url.host ?? "").lowercased()
        let arg = url.pathComponents.dropFirst().first?.lowercased() ?? ""
        func flag(_ current: Bool) -> Bool { arg == "off" || arg == "0" ? false : arg == "toggle" ? !current : true }
        let query = Dictionary(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.compactMap { q in
            q.value.flatMap(Int.init).map { (q.name.lowercased(), $0) } } ?? [], uniquingKeysWith: { $1 })
        switch command {
        case "topup", "top-up", "full": settings.fullCharge = flag(settings.fullCharge); save()
        case "protection": settings.disabled = !flag(!settings.disabled); save()
        case "lowpower", "low-power": setLowPower(flag(lowPowerMode))
        case "sleep": settings.sleepStop = flag(settings.sleepStop); save()
        case "limit", "range":
            if let u = query["upper"] { settings.upper = u }
            if let l = query["lower"] { settings.lower = l }
            save()
        case "open", "": return WindowSection.normalized(arg)
        default: NSLog("ChargeSurf: unknown link %@", url.absoluteString)
        }
        return nil
    }

    /// Fixed sample states for README screenshots (--preview ... --demo NAME).
    func applyDemo(_ name: String) {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        settings = Settings()
        capacity = 6091; adapterRate = 3600; timeToEmpty = nil; timeToFull = nil
        var s = ["time": f.string(from: Date()), "temperature": "30.6", "features": "3"]
        if name == "noservice" { s["time"] = "2000-01-01 00:00:00" }
        switch name {
        case "charging":
            percent = 54; power = .charging; amps = 3700
            s["mode"] = "charging"; s["macos_limit"] = "80"; s["target_limit"] = "80"; s["temperature"] = "31.4"
        case "calibrating":
            percent = 91; power = .charging; amps = 2400
            s["mode"] = "sailing"; s["macos_limit"] = "91"; s["target_limit"] = "91"; s["macos_calibration"] = "1"
        case "topup":
            percent = 88; power = .charging; amps = 2600; settings.fullCharge = true
            s["mode"] = "full_charge"; s["macos_limit"] = "100"; s["target_limit"] = "100"
        case "paused":
            percent = 80; power = .charging; amps = 3000; settings.disabled = true
            s["mode"] = "disabled"
        case "heat":
            percent = 67; power = .idle; amps = 0
            s["mode"] = "heat_protection"; s["macos_limit"] = "67"; s["target_limit"] = "67"; s["temperature"] = "35.8"
        case "battery", "lowpower":
            percent = 71; power = .battery; amps = -1400; timeToEmpty = name == "lowpower" ? 262 : 205
            s["mode"] = "sailing"; s["macos_limit"] = "72"; s["target_limit"] = "72"
            lowPowerMode = name == "lowpower"
        default:
            percent = 74; power = .idle; amps = 0
            s["mode"] = "sailing"; s["macos_limit"] = "74"; s["target_limit"] = "74"
        }
        status = s

        // Sample power data: a 65 W third-party USB-C PD charger and 12 hours of use.
        charger = power == .battery ? nil : ChargerInfo(
            watts: 65, name: nil, manufacturer: nil, firmware: nil, voltageMV: 20000, currentMA: 3250,
            profiles: [PDProfile(mv: 5000, ma: 3000), PDProfile(mv: 9000, ma: 3000), PDProfile(mv: 12000, ma: 3000),
                       PDProfile(mv: 15000, ma: 3000), PDProfile(mv: 20000, ma: 3250)])
        let load = name == "charging" ? 11_800 : 8_600
        let input = power == .battery ? 0 : load + (power == .charging ? 46_000 : 0)
        powerNow = PowerNow(loadMW: load, inMW: input, voltageMV: power == .battery ? 12_480 : 19_960)
        let now = Date().timeIntervalSince1970
        var acc = 0, n = 0, list: [PowerSample] = []
        for k in 0...720 {
            let h = Double(k) / 60
            var w = 5.2 + 1.8 * sin(h * 2.1) + 6.5 * pow(max(0, sin(h * 0.62 - 0.4)), 3) + 2.2 * max(0, sin(h * 7.3))
            if (250..<268).contains(k) { w += 13 }     // a heavy build
            if (420..<470).contains(k) { w = 1.1 }     // lunch, display off
            acc += Int(w * 1000) * 60; n += 60
            list.append(PowerSample(ts: now - Double(720 - k) * 60, boot: 1, acc: acc, count: n, loadMW: Int(w * 1000),
                                    inMW: Int(w * 1000), voltMV: 19_960 - Int(w * 9), adapterW: 65, adapterMV: 20000))
        }
        samples = list
        cycles = 142
        health = BatteryHealth(maxCapacity: 96, condition: "Good")
        var demo: [String: DayStats] = [:]
        for i in 0..<60 {
            let day = Date().addingTimeInterval(Double(-i) * 86400)
            let weekend = [1, 7].contains(Calendar.current.component(.weekday, from: day))
            let plugged = (weekend ? 3.5 : 7.5 + Double((i * 7) % 5) * 0.4) * 3600
            let high = i % 9 == 4 ? 2.2 * 3600 : 0          // a top-up before a trip
            let other = plugged * 0.04
            demo[StatsLog.key(day)] = DayStats(inRange: plugged - other - high, high: high, other: other,
                                               battery: (weekend ? 4 : 2.5) * 3600, cycles: 142 - i / 3, health: i > 20 ? 97 : 96,
                                               heat: i == 12 ? 1800 : nil,
                                               charged: high > 0 ? 62 : weekend ? 34 + i % 3 * 5 : i % 3 == 1 ? 0 : 18 + (i * 7) % 11)
        }
        stats = demo
        demoLine()
        demoThermal(fan: !CommandLine.arguments.contains("--no-fan"))
        thermalNow?.battery = temperature
        // --fan-state manual|raised|busy|failed|old: the fan setting for --preview.
        let args = CommandLine.arguments
        status["features"] = args.contains("old") ? "3" : "5"
        if let i = args.firstIndex(of: "--fan-state"), i + 1 < args.count, args[i + 1] != "old" {
            fanState = args[i + 1]; settings.fanRPM = 3500; settings.fanUntil = Int(Date().timeIntervalSince1970) + 27 * 60
        }
        if name == "fullby" || name == "fullbyrepeat" {
            if name == "fullbyrepeat" { fullByDays = 62 }
            fullByTarget = nextOccurrence(8 * 60, days: fullByDays)
            status["schedule"] = "1"
        }
        sleepBlockers = [
            SleepBlocker(pid: 101, name: "Music", display: false, since: Date().addingTimeInterval(-38 * 60)),
            SleepBlocker(pid: 102, name: "Keynote", display: true, since: Date().addingTimeInterval(-12 * 60)),
        ]

        // Sample devices on the USB-C ports.
        devices = [
            ChargedDevice(id: "phone", kind: .phone, name: "iPhone 16 Pro", port: 1,
                          power: PortPower(port: 1, mw: 7400, mv: 5180, ma: 1430), percent: 64, charging: true,
                          batteryMW: 5600, health: 94, cycles: 286, minutesToFull: 74, fullAt: Date().addingTimeInterval(74 * 60)),
            ChargedDevice(id: "adapter", kind: .accessory, name: "USB-C Digital AV Multiport Adapter", port: 2,
                          power: PortPower(port: 2, mw: 450, mv: 5200, ma: 87)),
            ChargedDevice(id: "buds", kind: .buds, name: L("AirPods charging case"), port: 3,
                          power: PortPower(port: 3, mw: 1100, mv: 5220, ma: 210), percent: 58,
                          levels: [.init(label: L("Case"), value: 58), .init(label: L("Left"), value: 100), .init(label: L("Right"), value: 100)],
                          charging: true, minutesToFull: 41, fullAt: Date().addingTimeInterval(41 * 60)),
        ]
    }

    var mode: String { status["mode"] ?? "?" }
    var macosLimit: Int { Int(status["macos_limit"] ?? "") ?? -1 }
    var temperature: Double? { Double(status["temperature"] ?? "") }

    var daemonAlive: Bool { daemonIsAlive(status, interval: settings.interval) }

    // MARK: Background service: set up, repair, update, remove (no Terminal)

    @Published var helperBusy = false
    @Published var helperMessage: String?

    /// The running service is older than this app (features 3: macOS calibration and log trimming).
    var needsUpdate: Bool { daemonAlive && (Int(status["features"] ?? "") ?? 0) < 3 }

    /// What is wrong with the background service, in one sentence, and the button that fixes it.
    var serviceIssue: (text: String, button: String, loginItems: Bool)? {
        if !daemonAlive && !Helper.installed {
            return (L("ChargeSurf needs to finish setting up. You'll be asked for your password."), L("Finish Setup…"), false)
        }
        if !daemonAlive {
            return (L("ChargeSurf isn't running in the background. Check that it is allowed in Login Items, or repair it (you'll be asked for your password)."), L("Fix…"), true)
        }
        if needsUpdate {
            return (L("ChargeSurf needs a quick update to use all features. You'll be asked for your password."), L("Update…"), false)
        }
        return nil
    }

    func fixService() {
        guard !helperBusy else { return }
        helperBusy = true; helperMessage = nil
        Task {
            let r = await Helper.install()
            helperBusy = false
            switch r {
            case .done: helperMessage = nil; refreshSoon()
            case .cancelled: break
            case .failed(let e): helperMessage = e.isEmpty ? L("It didn't work. Open the log in Settings > Advanced for details.") : e
            }
        }
    }

    func uninstallEverything() {
        guard !helperBusy else { return }
        helperBusy = true; helperMessage = nil
        Task {
            let r = await Helper.uninstall()
            helperBusy = false
            switch r {
            case .done: NSApp.terminate(nil)
            case .cancelled: break
            case .failed(let e): helperMessage = e
            }
        }
    }

    /// Reads the status again a few times after the service was (re)installed.
    func refreshSoon() {
        Task {
            for _ in 0..<6 {
                try? await Task.sleep(for: .seconds(2))
                refresh()
            }
        }
    }


    /// What is happening, in the shared vocabulary (Mode, in Shared.swift).
    var state: String {
        Mode.state(mode, alive: daemonAlive, paused: settings.disabled, onAdapter: power != .battery, calibrating: macosCalibrating)
    }

    var modeDetail: String {
        switch mode {
        case "sailing": return L("Charges again below %@", pct(settings.lower))
        case "charging": return L("Charging up to %@", pct(settings.upper))
        case "heat_protection": return L("Battery is hot, charging paused")
        case "full_charge": return L("Charging to 100%, then back to the charge range")
        case "disabled": return L("macOS default charging")
        default: return ""
        }
    }

    /// On battery the mode card says what happens when the Mac is plugged in,
    /// not what the daemon is doing (nothing charges on battery).
    var onBatteryCard: Bool { power == .battery && daemonAlive && !settings.disabled }

    var cardDetail: String {
        guard onBatteryCard else { return modeDetail }
        if settings.fullCharge { return L("When plugged in, charges to 100%") }
        if percent >= settings.lower { return L("When plugged in, charges only if below %@", pct(settings.lower)) }
        return L("When plugged in, charges up to %@", pct(settings.upper))
    }

    // MARK: Panel wording: one headline and one or two short lines per state.

    var headline: String {
        switch state {
        case "sailing": return L("Holding at %@", pct(shownPercent))
        case "charging": return L("Charging to %@", pct(settings.upper))
        default: return Mode.name(state)
        }
    }

    /// "About 26 min left", while the Mac is really charging toward a target.
    var chargeTimeLeft: String? {
        guard let target = chargeTarget, let mins = minutesToCharge(to: target) else { return nil }
        return L("About %@ left", duration(mins))
    }

    var sublines: [String] {
        if !daemonAlive { return [L("ChargeSurf isn't running in the background")] }
        if settings.disabled { return [L("Your Mac charges to 100% as usual")] }
        if power == .battery { return [timeToEmpty.map { L("%@ left", duration($0)) }, cardDetail].compactMap { $0 } }
        if macosCalibrating {
            return [L("It charges to 100% once. ChargeSurf can't stop this."),
                    minutesToCharge(to: 100).map { L("About %@ left", duration($0)) }].compactMap { $0 }
        }
        switch mode {
        case "sailing":
            return power == .draining ? [L("Plugged in, using the battery for a moment")]
                                      : [L("Running on adapter"), L("Charges again below %@", pct(settings.lower))]
        case "charging": return [chargeTimeLeft].compactMap { $0 }
        case "full_charge": return [chargeTimeLeft, L("Then back to %@–%@", pct(settings.lower), pct(settings.upper))].compactMap { $0 }
        case "heat_protection":
            if let t = temperature { return [L("%@ now, charging resumes at %@", temp(t), temp(settings.heatResume))] }
            return [L("Charging resumes at %@", temp(settings.heatResume))]
        default: return [modeDetail].filter { !$0.isEmpty }
        }
    }

    var headIcon: String { Mode.symbol(state, percent: percent) }
    var headColor: Color { Mode.color(state) }
    /// The range in the slider: gray while it is not in force.
    var rangeColor: Color { ["battery", "disabled", "unprotected"].contains(state) ? .secondary : Mode.color(state) }

    /// Second header line: time left on battery, or time to the current charge target.
    var timeText: String? {
        if let t = timeToEmpty { return L("%@ left", duration(t)) }
        if let target = chargeTarget, let m = minutesToCharge(to: target) { return L("≈ %@ to %@", duration(m), pct(target)) }
        return nil
    }
}

// MARK: - Views

let isPreview = CommandLine.arguments.contains("--preview")

/// The system switch; in --preview it is drawn in SwiftUI, because offscreen renders
/// show AppKit switches in their inactive (grey) state.
struct AppSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        if isPreview {
            PreviewSwitch(configuration: configuration)
        } else {
            Toggle(configuration).toggleStyle(.switch)
        }
    }
}

/// A switch row for Forms: the label on the left and the switch at the trailing edge.
struct FormSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 12)
            if isPreview {
                PreviewSwitch(configuration: configuration).labelsHidden()
            } else {
                Toggle("", isOn: configuration.$isOn).labelsHidden().toggleStyle(.switch)
            }
        }
    }
}

struct PreviewSwitch: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.labelsVisibility) private var labels
    var body: some View {
            HStack(spacing: 8) {
                if labels != .hidden { configuration.label }
                Capsule().fill(configuration.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.12)))
                    .frame(width: 32, height: 18)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 0.5, y: 0.5)
                            .frame(width: 16, height: 16).padding(1)
                    }
            }
    }
}

/// True inside the main window, where the panel's footer and back buttons are not shown.
private struct InWindowKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var inWindow: Bool {
        get { self[InWindowKey.self] }
        set { self[InWindowKey.self] = newValue }
    }
}

/// False while nobody can see the window the view is in: it is minimized, covered or on another
/// Space. Its pages then stay as they were last drawn.
private struct WindowShownKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var windowShown: Bool {
        get { self[WindowShownKey.self] }
        set { self[WindowShownKey.self] = newValue }
    }
}

/// Content that is made again only when `key` changes, and not at all while the window can't be
/// seen. The model publishes every 3 seconds, and the charts cost far more than the numbers in them.
/// `key` must name everything the content shows, the page's own state included.
struct Held<Key: Equatable & Sendable, Content: View>: View, Equatable {
    let shown: Bool, key: Key
    @ViewBuilder let content: () -> Content

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.shown == b.shown && (!a.shown || a.key == b.key)
    }
    var body: some View { content() }
}

/// --preview --contrast forces the Increase Contrast look (the system value cannot be set).
private struct ForceContrastKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var forceHighContrast: Bool {
        get { self[ForceContrastKey.self] }
        set { self[ForceContrastKey.self] = newValue }
    }
}

/// Reads System Settings > Accessibility > Display > Increase contrast.
struct HighContrast: DynamicProperty {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.forceHighContrast) private var forced
    var on: Bool { forced || contrast == .increased }
}

/// A tinted, rounded card; with Increase Contrast it is stronger and gets an outline.
struct CardBackground: ViewModifier {
    var color: Color = .primary
    var opacity: Double = 0.05
    var radius: CGFloat = Corner.card
    private let hc = HighContrast()
    func body(content: Content) -> some View {
        content
            .background(color.opacity(hc.on ? min(opacity * 2.5, 0.3) : opacity), in: RoundedRectangle(cornerRadius: radius))
            .overlay {
                if hc.on { RoundedRectangle(cornerRadius: radius).strokeBorder(Color.primary.opacity(0.45), lineWidth: 1) }
            }
    }
}
extension View {
    func card(_ color: Color = .primary, _ opacity: Double = 0.05, radius: CGFloat = Corner.card) -> some View {
        modifier(CardBackground(color: color, opacity: opacity, radius: radius))
    }
}

/// The large figure at the top of each tab: rounded, and it follows the system text size.
struct BigNumber: View {
    let text: String
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 34
    var body: some View {
        Text(text).font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
    }
}


/// A gauge needle: a small round head that narrows to a fine tip.
struct Needle: Shape {
    let head: CGFloat, tip: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.addArc(center: CGPoint(x: r.midX, y: r.minY + head / 2), radius: head / 2, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addArc(center: CGPoint(x: r.midX, y: r.maxY - tip / 2), radius: tip / 2, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// The charge range as one control: drag the two handles to set the lower and the upper limit,
/// each with its number under it; a needle shows the current charge. With keyboard
/// navigation on, Tab focuses a handle and the arrow keys move it by 1%.
struct RangeSlider: View {
    @EnvironmentObject var m: Model
    let color: Color
    var editable = true
    var note: String? = nil           // before the lower number, if there is room
    var finish: String? = nil         // above the upper handle, if the needle is not in the way
    enum Handle: Hashable { case lower, upper }
    @FocusState private var focus: Handle?
    private let hc = HighContrast()
    private static let knob: CGFloat = 18
    private var knob: CGFloat { Self.knob }

    func value(_ h: Handle) -> Int { h == .lower ? m.settings.lower : m.settings.upper }
    func set(_ h: Handle, _ v: Int) {
        if h == .lower { m.settings.lower = min(max(v, 10), m.settings.upper - 5) }
        else { m.settings.upper = min(max(v, m.settings.lower + 5, 20), 99) }
    }
    func step(_ h: Handle, _ d: Int) { set(h, value(h) + d); m.save() }

    // MARK: Where the numbers go

    private static func x(_ v: Int, _ width: CGFloat) -> CGFloat { knob / 2 + (width - knob) * CGFloat(min(max(v, 0), 100)) / 100 }
    private static func measure(_ s: String, _ style: NSFont.TextStyle) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: NSFont.preferredFont(forTextStyle: style)]).width) + 4
    }
    /// Each number under its handle; close handles share one text between them.
    private static func numbers(_ lower: Int, _ upper: Int, _ width: CGFloat) -> [(text: String, x: CGFloat, width: CGFloat)] {
        func place(_ text: String, _ at: CGFloat) -> (text: String, x: CGFloat, width: CGFloat) {
            let w = measure(text, .subheadline)
            return (text, min(max(at, w / 2), width - w / 2), w)
        }
        let a = place(pct(lower), x(lower, width)), b = place(pct(upper), x(upper, width))
        if b.x - b.width / 2 - a.x - a.width / 2 >= 4 { return [a, b] }
        return [place("\(pct(lower)) – \(pct(upper))", (x(lower, width) + x(upper, width)) / 2)]
    }
    /// Whether `note` has room before the lower number in a slider of this width.
    static func fits(_ note: String, lower: Int, upper: Int, width: CGFloat) -> Bool {
        let n = numbers(lower, upper, width)
        return n.count == 2 && measure(note, .caption1) + 2 <= n[0].x - n[0].width / 2
    }

    var body: some View {
        GeometryReader { g in
            let width = g.size.width, w = width - knob
            let x = { (v: Int) -> CGFloat in Self.x(v, width) }
            let lo = x(m.settings.lower), hi = x(m.settings.upper)
            let numbers = Self.numbers(m.settings.lower, m.settings.upper, width)
            ZStack {
                if let finish, case let half = Self.measure(finish, .caption1) / 2, case let at = min(hi, width - half), at - half - x(m.percent) > 6 {
                    Text(finish).font(.caption).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                        .position(x: at, y: 7).accessibilityHidden(true)
                }
                // The track opens around the needle, so it reads on any color.
                let gap = Needle(head: 8, tip: 5).path(in: CGRect(x: x(m.percent) - 4, y: 4, width: 8, height: 30))
                let bar = { (from: CGFloat, to: CGFloat) in Path(roundedRect: CGRect(x: from, y: 23, width: max(to - from, 6), height: 6), cornerRadius: 3).subtracting(gap) }
                bar(2, width - 2).fill(Color.primary.opacity(hc.on ? 0.25 : 0.1)).accessibilityHidden(true)
                bar(lo, hi).fill(color.opacity(hc.on ? 1 : 0.8)).accessibilityHidden(true)
                Needle(head: 4, tip: 1).fill(Color.primary.opacity(hc.on ? 1 : 0.85))
                    .frame(width: 4, height: 26).position(x: x(m.percent), y: 19)
                    .accessibilityElement().accessibilityLabel(L("Battery at %@", pct(m.percent)))
                ForEach(numbers, id: \.text) { n in
                    Text(n.text).font(.subheadline.weight(.medium)).monospacedDigit().fixedSize()
                        .position(x: n.x, y: 45).accessibilityHidden(true)
                }
                if let note, Self.fits(note, lower: m.settings.lower, upper: m.settings.upper, width: width) {
                    let right = numbers[0].x - numbers[0].width / 2 - 2
                    Text(note).font(.caption).foregroundStyle(.secondary).fixedSize()
                        .frame(width: right, alignment: .trailing).position(x: right / 2, y: 45)
                }
                ForEach(editable ? [Handle.lower, .upper] : [], id: \.self) { h in
                    Circle().fill(Color.white)
                        .shadow(color: .black.opacity(0.3), radius: 1, y: 0.5)
                        .overlay(Circle().strokeBorder(focus == h ? Color.accentColor : Color.black.opacity(hc.on ? 0.5 : 0.12),
                                                       lineWidth: focus == h ? 2 : 0.5))
                        .frame(width: knob, height: knob)
                        .contentShape(Circle().inset(by: -6))
                        .position(x: x(value(h)), y: 26)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("surf"))
                            .onChanged { d in m.editing = true; set(h, Int(((d.location.x - knob / 2) / w * 100).rounded())) }
                            .onEnded { _ in m.editing = false; m.save() })
                        .focusable().focused($focus, equals: h).focusEffectDisabled()
                        .onKeyPress(.leftArrow) { step(h, -1); return .handled }
                        .onKeyPress(.rightArrow) { step(h, 1); return .handled }
                        .onKeyPress(.downArrow) { step(h, -1); return .handled }
                        .onKeyPress(.upArrow) { step(h, 1); return .handled }
                        .accessibilityElement()
                        .accessibilityLabel(h == .lower ? L("Lower limit") : L("Upper limit"))
                        .accessibilityValue(pct(value(h)))
                        .accessibilityAdjustableAction { d in step(h, d == .increment ? 1 : -1) }
                }
            }
            .coordinateSpace(name: "surf")
        }
        .frame(height: 53)
        .accessibilityElement(children: editable ? .contain : .ignore)
        .accessibilityLabel(editable ? L("Charge range")
                            : L("Charge range %@ to %@, battery at %@", pct(m.settings.lower), pct(m.settings.upper), pct(m.percent)))
    }
}

struct Row<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            trailing
        }
        .font(.callout)
    }
}

/// One line of status with a small icon.
struct InfoLine: View {
    let icon: String, text: String
    var tint: Color = .secondary
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 18)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.caption)
    }
}

struct StatsBar: Identifiable {
    var id: String { "\(date.timeIntervalSince1970)-\(kind)" }
    let date: Date, kind: String, hours: Double
}

/// The History page: the last day as a line, how plugged-in time was spent this week or month,
/// battery health over time, a dated record, and a card to share.
struct StatsPage: View {
    @EnvironmentObject var m: Model
    var back: (() -> Void)? = nil
    @ViewState private var period = CommandLine.arguments.contains("--month") ? 30 : CommandLine.arguments.contains("--week") ? 7 : 1      // the flags: for --preview
    @ViewState private var copied = false
    @Environment(\.windowShown) private var windowShown

    var summary: StatsSummary { StatsSummary(m.stats, days: period) }

    var bars: [StatsBar] {
        summary.days.flatMap { x in [
            StatsBar(date: x.date, kind: L("In range"), hours: x.d.inRange / 3600),
            StatsBar(date: x.date, kind: L("Near 100%"), hours: x.d.high / 3600),
            StatsBar(date: x.date, kind: L("Other"), hours: x.d.other / 3600),
        ] }
    }

    private struct Shown: Equatable, Sendable {
        let stats: [String: DayStats], period: Int, copied: Bool, lower: Int, upper: Int, health: Int?, cycles: Int?, day: String
        let line: LevelPoint?, points: Int, mac: Int, percent: Int, state: String, about: [String]
    }

    var body: some View {
        // Today's seconds grow with every refresh; the page shows minutes.
        let stats = m.stats.mapValues { d in
            var d = d
            for k in [\DayStats.inRange, \.high, \.other, \.battery] { d[keyPath: k] = (d[keyPath: k] / 60).rounded(.down) }
            d.heat = d.heat.map { ($0 / 60).rounded(.down) }
            return d
        }
        Held(shown: windowShown, key: Shown(stats: stats, period: period, copied: copied, lower: m.settings.lower, upper: m.settings.upper,
                                            health: m.health?.maxCapacity, cycles: m.cycles, day: StatsLog.key(Date()),
                                            line: m.line.last, points: m.line.count, mac: m.macLevels.count,
                                            percent: m.shownPercent, state: m.state, about: m.sublines)) { page }
            .equatable()
    }

    @ViewBuilder private var page: some View {
        let s = summary
        VStack(alignment: .leading, spacing: 12) {
            if let back {
                HStack {
                    Button(action: back) { Label(L("Back"), systemImage: "chevron.left") }
                        .buttonStyle(.borderless).keyboardShortcut(.cancelAction)
                    Spacer()
                    Text(L("Stats")).font(.headline)
                    Spacer()
                    Color.clear.frame(width: 50, height: 1)
                }
            }
            Picker(L("Period"), selection: $period) {
                Text(L("24 hours")).tag(1)
                Text(L("Week")).tag(7)
                Text(L("Month")).tag(30)
            }
            .pickerStyle(.segmented).labelsHidden()

            if period == 1 {
                lastDay
            } else if let share = s.inRangeShare {
                HStack(alignment: .center, spacing: 10) {
                    BigNumber(text: pct(share))
                    Text(L("of plugged-in time between %@ and %@", pct(m.settings.lower), pct(m.settings.upper)))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                let week = period == 7 ? m.lineParts(days: 7) : []
                // The line once it knows a day's worth; until then, and for a month, bars.
                if ChargeLine.totals(week).reduce(0, { $0 + ($1.state == ChargeLine.unknown ? 0 : $1.secs) }) >= 86400 {
                    let now = Date().timeIntervalSince1970
                    ChargeLineChart(parts: week, start: now - 7 * 86400, end: now, lower: m.settings.lower, upper: m.settings.upper, week: true, height: 130)
                    ChargeLineTotals(parts: week, times: false)          // the times are in the rows below
                } else {
                Chart(bars) { b in
                    BarMark(x: .value("Day", b.date, unit: .day), y: .value("Hours", b.hours))
                        .foregroundStyle(by: .value("Kind", b.kind))
                }
                .chartForegroundStyleScale([L("In range"): Color.orbit, L("Near 100%"): Color.primary.opacity(0.6), L("Other"): Color.gray.opacity(0.4)])
                .chartLegend(position: .bottom, spacing: 6)
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                        AxisGridLine()
                        AxisValueLabel { if let h = v.as(Double.self) { DayChart.scale(L("%@ h", Int(h).formatted())) } }
                    }
                }
                .chartXAxis { DayChart.axis(period) }
                .frame(height: 120)
                .accessibilityLabel(L("Plugged-in hours per day"))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Row(title: L("Plugged in")) { Text(hours(s.adapter)).monospacedDigit() }
                    Row(title: L("Near 100%")) { Text(hours(s.high)).monospacedDigit() }
                    Row(title: L("On battery")) { Text(hours(s.battery)).monospacedDigit() }
                }
                Text(L("Without a charge limit, the battery would have sat near 100%% for most of the %@ plugged in.", hours(s.adapter)))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("Stats appear after about half an hour on adapter power. ChargeSurf counts while the app is running."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
            }

            Divider()

            if period != 1 {
                ChargedSection(stats: m.stats, period: period)
                Divider()
            }

            RecordView(stats: m.stats)
            let all = StatsSummary(m.stats, days: 400)
            if let first = all.firstHealth {
                Text(L("Since %@: %@ cycles, health %@ → %@", first.date.formatted(.dateTime.day().month(.abbreviated)),
                       (all.cyclesUsed ?? 0).formatted(), pct(first.value), pct(all.lastHealth ?? first.value)))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            if period != 1, s.inRangeShare != nil {
                Divider()

                let card = ShareCard(summary: s, period: period, lower: m.settings.lower, upper: m.settings.upper,
                                     health: m.health?.maxCapacity)
                HStack(spacing: 8) {
                    if let img = card.image() {
                        ShareLink(item: Image(nsImage: img), preview: SharePreview("ChargeSurf", image: Image(nsImage: img))) {
                            Label(L("Share"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                        }
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.writeObjects([img])
                            copied = true
                        } label: {
                            Label(copied ? L("Copied") : L("Copy image"), systemImage: copied ? "checkmark" : "doc.on.doc")
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .controlSize(.regular)
                .onChange(of: period) { _, _ in copied = false }
            }
        }
    }
}

extension StatsPage {
    /// The level now and since when, over the line of the last 24 hours.
    @ViewBuilder private var lastDay: some View {
        let now = Date().timeIntervalSince1970, parts = m.lineParts(days: 1)
        HStack(alignment: .center, spacing: 10) {
            BigNumber(text: pct(m.shownPercent))
            VStack(alignment: .leading, spacing: 2) {
                let name = Mode.name(m.state)
                Text(parts.last?.state == m.state ? ChargeLine.since(parts).map { L("%@ since %@", name, moment($0)) } ?? name : name)
                    .font(.callout.weight(.semibold))
                if let about = m.sublines.last { Text(about).font(.caption).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        if parts.isEmpty {
            Text(L("Collecting data…")).font(.callout).foregroundStyle(.secondary).padding(.vertical, 8)
        } else {
            ChargeLineChart(parts: parts, start: now - 86400, end: now, lower: m.settings.lower, upper: m.settings.upper)
            ChargeLineTotals(parts: parts)
            if parts.contains(where: { $0.state == ChargeLine.unknown && $0.secs >= 60 }) {
                Text(L("ChargeSurf records while it runs. The dashed parts come from macOS's own battery record."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The time, with the day if it wasn't today.
    private func moment(_ t: Double) -> String {
        let d = Date(timeIntervalSince1970: t)
        return Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

/// What the charts on the History page share, so that a day stands at the same place in each.
enum DayChart {
    static func scale(_ text: String) -> some View { Text(text).frame(width: 34, alignment: .trailing) }

    @AxisContentBuilder static func axis(_ period: Int) -> some AxisContent {
        if period == 7 {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
            }
        } else {
            // One a week, the last one three days before the end so that it has room.
            let today = Calendar.current.startOfDay(for: Date())
            AxisMarks(values: [24, 17, 10, 3].compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            }
        }
    }
}

/// How much was charged into the battery in the chosen period: the total, each day as a bar with
/// its number on top, and how it compares with the period before.
struct ChargedSection: View {
    let stats: [String: DayStats]
    let period: Int

    private func days(before: Int = 0) -> [(date: Date, d: DayStats)] {
        let end = Calendar.current.date(byAdding: .day, value: -before, to: Date()) ?? Date()
        return StatsSummary(stats, days: period, now: end).days
    }

    var body: some View {
        let all = days()
        let known = all.drop { $0.d.charged == nil }          // from the first day with a count
        let total = known.reduce(0) { $0 + ($1.d.charged ?? 0) }
        let charging = known.filter { ($0.d.charged ?? 0) > 0 }
        let top = charging.max { $0.d.charged! < $1.d.charged! }
        let earlier = days(before: period).map(\.d.charged)
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Charged")).font(.callout.weight(.semibold))
            HStack(alignment: .center, spacing: 10) {
                BigNumber(text: pct(total))
                Text(known.count < 2 ? L("counted since today") : total > 0
                     ? L("in the last %d days, as much as %@ full charges", known.count,
                         (Double(total) / 100).formatted(.number.precision(.fractionLength(1))))
                     : L("The battery wasn't charged in the last %d days.", known.count))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if let top {
                let most = top.d.charged!
                Chart(all, id: \.date) { x in
                    let n = x.d.charged ?? 0
                    BarMark(x: .value("Day", x.date, unit: .day), y: .value("Charged", n))
                        .foregroundStyle(Color.green)
                        .annotation(position: .top, spacing: 2) {
                            if n > 0 {
                                // 30 bars leave no room for the percent sign; the scale has it.
                                Text(period == 7 ? pct(n) : "\(n)")
                                    .font(period == 7 ? .caption : .system(size: 9)).monospacedDigit().fixedSize()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityLabel(x.date.formatted(.dateTime.weekday().day().month()))
                        .accessibilityValue(pct(n))
                }
                .chartYScale(domain: 0...max(20, Double(most) * 1.2))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                        if v.as(Double.self) == 0 { AxisGridLine() }       // the numbers stand on the bars
                        AxisValueLabel { if let n = v.as(Double.self) { DayChart.scale(pct(Int(n))) } }
                    }
                }
                .chartXAxis { DayChart.axis(period) }
                .frame(height: 120)

                VStack(alignment: .leading, spacing: 4) {
                    Row(title: L("Days with charging")) { Text(L("%d of %d", charging.count, known.count)).monospacedDigit() }
                    Row(title: L("Average per day")) { Text(pct(Int((Double(total) / Double(max(1, known.count))).rounded()))).monospacedDigit() }
                    Row(title: L("Most in a day")) {
                        Text(top.date.formatted(.dateTime.day().month(.abbreviated)) + " · " + pct(most)).monospacedDigit()
                    }
                }
            }
            if !earlier.contains(nil) {
                Row(title: L("The %d days before", period)) { Text(pct(earlier.reduce(0) { $0 + $1! })).monospacedDigit() }
                    .padding(.top, total > 0 ? -8 : 0)
            }
            Text(L("Charging from %@ to %@ adds %@. Days when ChargeSurf wasn't running come from macOS's own battery record.", pct(45), pct(80), pct(35)))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Full by" on the Battery tab: a time of day and a switch. The top-up starts on its own,
/// as late as possible, so the battery spends the least time at 100%.
/// The pending "Full by" top-up in words, and whether it needs attention.
@MainActor func fullByCaption(_ m: Model) -> (String, Bool)? {
    guard let t = m.fullByTarget else { return nil }
    if !m.daemonSchedules { return (L("ChargeSurf needs a quick update to use this."), true) }
    let clock = t.formatted(date: .omitted, time: .shortened)
    if m.settings.fullCharge { return (L("Charging to 100%% for %@", clock), false) }
    let start = (m.fullByStart ?? t).formatted(date: .omitted, time: .shortened)
    if m.fullByDays != 0 {
        let every = fullByRepeatName(m.fullByDays, clock: clock)
        if Calendar.current.isDateInToday(t) { return (L("%@ · starts charging around %@", every, start), false) }
        return (L("%@ · next: %@", every, t.formatted(.dateTime.weekday(.wide))), false)
    }
    let day = Calendar.current.isDateInToday(t) ? L("Once, today at %@", clock) : L("Once, tomorrow at %@", clock)
    return (L("%@ · starts charging around %@", day, start), false)
}

/// Repeat choices for Full by: weekday bit masks (bit 0 = Sunday).
let fullByRepeats: [(days: Int, name: String)] = [(0, "Once"), (127, "Every day"), (62, "Weekdays"), (65, "Weekends")]

func fullByRepeatName(_ days: Int, clock: String) -> String {
    switch days {
    case 127: return L("Every day at %@", clock)
    case 62: return L("Weekdays at %@", clock)
    case 65: return L("Weekends at %@", clock)
    default: return L("Once, at %@", clock)
    }
}

struct FullByRow: View {
    @EnvironmentObject var m: Model

    var time: Binding<Date> {
        Binding(get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(m.fullByMinutes) * 60) },
                set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    m.setFullByTime((c.hour ?? 8) * 60 + (c.minute ?? 0))
                })
    }

    var caption: (String, Bool)? { fullByCaption(m) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: "alarm").foregroundStyle(m.fullByTarget != nil ? Color.green : Color.secondary).frame(width: 18)
                Text(L("Full by")).font(.callout)
                DatePicker(L("Full by"), selection: time, displayedComponents: .hourAndMinute)
                    .labelsHidden().datePickerStyle(.field).fixedSize()
                Spacer()
                Toggle(L("Full by"), isOn: Binding(get: { m.fullByTarget != nil }, set: { m.setFullBy($0) }))
                    .labelsHidden().toggleStyle(AppSwitchStyle()).controlSize(.small)
            }
            HStack(spacing: 8) {
                Image(systemName: "repeat").foregroundStyle(.secondary).frame(width: 18)
                Text(L("Repeat")).font(.callout)
                Spacer()
                Picker(L("Repeat"), selection: Binding(get: { m.fullByDays }, set: { m.setFullByDays($0) })) {
                    ForEach(fullByRepeats, id: \.days) { Text(L($0.name)).tag($0.days) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            if let (text, warn) = caption {
                Text(text).font(.caption).foregroundStyle(warn ? Color.primary : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if m.fullByDays != 0 {
                Text(L("On the chosen days, tops up as late as possible, so the battery is full on time but sits at 100% only briefly."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("One time only: tops up as late as possible, so the battery is full on time but sits at 100% only briefly. Then it turns itself off."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(m.settings.disabled)
    }
}

/// A tappable row in a settings group: icon, title and a chevron (or an arrow for web links).
struct LinkRow: View {
    let title: String, icon: String
    var external = false
    let action: () -> Void
    @ViewState private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(Color.accentColor).frame(width: 18)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: external ? "arrow.up.forward" : "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(hover ? Color.primary.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: Corner.small))
        .onHover { hover = $0 }
    }
}

/// A row that copies a chargesurf:// link to the clipboard.
struct CopyLinkRow: View {
    let title: String, link: String
    @ViewState private var copied = false
    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).lineLimit(1)
                    Text(link).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(copied ? Color.green : Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("Copy link"))
    }
}

/// Shows the Dock icon while a ChargeSurf window is open, and hides it again when the last one closes.
@MainActor func updateDockIcon(appearing: Bool) {
    if appearing { NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true); return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
        let open = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) && $0.level == .normal }
        if !open { NSApp.setActivationPolicy(.accessory) }
    }
}

// Settings are two pages of the main window (⌘,): General for everyday choices, Advanced for the rest.

struct GeneralSettings: View {
    @EnvironmentObject var m: Model
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Pref.icon) private var showIcon = true
    @AppStorage(Pref.percent) private var showPercent = true
    @AppStorage(Pref.timeOnBattery) private var showTimeOnBattery = true
    @AppStorage(Pref.timeCharging) private var showTimeCharging = false
    @AppStorage(Pref.notifyFull) private var notifyFull = true
    @AppStorage(Pref.lowBattery) private var lowBattery = 0
    @AppStorage(Pref.notifyCalibration) private var notifyCalibration = true
    @AppStorage(Pref.style) private var menuStyle = "icon"
    @AppStorage(Pref.tempUnit) private var tempUnit = ""

    /// One choice for what the menu bar shows, stored in the older separate preferences.
    var shown: Binding<String> {
        Binding(get: {
            if menuStyle == "text" { return "text" }
            if menuStyle == "battery" {
                return (showIcon ? "icon+" : "") + (showPercent ? "batteryPercent" : "battery")
            }
            return showIcon && showPercent ? "iconPercent" : showIcon ? "icon" : "percent"
        }, set: { v in
            switch v {
            case "text": menuStyle = "text"; showPercent = true
            case "icon": menuStyle = "icon"; showIcon = true; showPercent = false
            case "percent": menuStyle = "icon"; showIcon = false; showPercent = true
            case "battery", "batteryPercent", "icon+battery", "icon+batteryPercent":
                menuStyle = "battery"; showIcon = v.hasPrefix("icon+"); showPercent = v.hasSuffix("Percent")
            default: menuStyle = "icon"; showIcon = true; showPercent = true
            }
        })
    }

    var body: some View {
        Form {
            Section(L("Menu bar")) {
                Picker(L("Show"), selection: shown) {
                    Text(L("Icon")).tag("icon")
                    Text(L("Icon and percentage")).tag("iconPercent")
                    Text(L("Percentage")).tag("percent")
                    Divider()
                    Text(L("Battery")).tag("battery")
                    Text(L("Battery with percentage")).tag("batteryPercent")
                    Text(L("Icon and battery")).tag("icon+battery")
                    Text(L("Icon and battery with percentage")).tag("icon+batteryPercent")
                    Divider()
                    Text(L("Status word and percentage")).tag("text")
                }
                Toggle(L("Show the time left"), isOn: Binding(get: { showTimeOnBattery || showTimeCharging },
                                                              set: { showTimeOnBattery = $0; showTimeCharging = $0 }))
                    .toggleStyle(FormSwitch())
                LabeledContent(L("Preview")) {
                    MenuBarLabel(previewOnBattery: true)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .card(.primary, 0.08, radius: Corner.small)
                }
            }
            Section(L("Temperature")) {
                Picker(L("Temperature unit"), selection: $tempUnit) {
                    Text(L("Automatic")).tag("")
                    Text("°C").tag("c")
                    Text("°F").tag("f")
                }
            }
            Section {
                Picker(L("Notify me when the battery is low"), selection: $lowBattery) {
                    Text(L("Never")).tag(0)
                    ForEach([50, 30, 20, 10], id: \.self) { Text(L("At %@ or below", pct($0))).tag($0) }
                }
                .onChange(of: lowBattery) { _, v in if v > 0 { Notifier.shared.setUp() } }
            } footer: {
                Text(L("On battery power, once each time the battery drops to that level."))
            }
            Section {
                Toggle(L("Notify me when macOS calibrates the battery"), isOn: $notifyCalibration)
                    .toggleStyle(FormSwitch())
                    .onChange(of: notifyCalibration) { _, on in if on { Notifier.shared.setUp() } }
            } footer: {
                Text(L("macOS then charges to 100% and ignores the charge limit."))
            }
            Section {
                Toggle(L("Notify me when a device is fully charged"), isOn: $notifyFull)
                    .toggleStyle(FormSwitch())
                    .onChange(of: notifyFull) { _, on in if on { Notifier.shared.setUp() } }
            } footer: {
                Text(L("For iPhone, iPad and AirPods charging from this Mac."))
            }
            UpdateSettings()
            Section(L("Help")) {
                Button(L("Setup guide")) { openWindow(id: "onboarding"); NSApp.activate(ignoringOtherApps: true) }
                Link(L("Project page and bug reports"), destination: URL(string: "https://github.com/mirakoz/ChargeSurf")!)
            }
            Section {
                LabeledContent(L("Protection keeps running when the app is closed.")) {
                    Button(L("Quit ChargeSurf")) { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// The background service in one line, and the button that sets it up, repairs or updates it.
struct ServiceFix: View {
    @EnvironmentObject var m: Model
    var compact = false
    var body: some View {
        if let issue = m.serviceIssue {
            VStack(alignment: .leading, spacing: 6) {
                if !compact {
                    Text(issue.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button(issue.button) { m.fixService() }
                        .buttonStyle(.borderedProminent).disabled(m.helperBusy)
                    if issue.loginItems {
                        Button(L("Open Login Items")) {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                        }
                    }
                    if m.helperBusy { ProgressView().controlSize(.small) }
                }
                if let e = m.helperMessage {
                    Text(e).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct AdvancedSettings: View {
    @EnvironmentObject var m: Model
    @AppStorage(Pref.hardwarePercent) private var hardware = false
    @AppStorage(Pref.tempUnit) private var tempUnit = ""
    @ViewState private var confirmUninstall = false

    var serviceState: String {
        if m.daemonAlive { return m.needsUpdate ? L("Needs an update") : L("Running") }
        return Helper.installed ? L("Not responding") : L("Not installed")
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(L("Pause charging at")) {
                        Text(temp(m.settings.heatStop)).monospacedDigit()
                    }
                    Slider(value: Binding(get: { Double(m.settings.heatStop) }, set: { m.settings.heatStop = Int($0.rounded()) }),
                           in: 28...45) { editing in
                        m.editing = editing
                        if !editing { m.save() }
                    }
                    .labelsHidden()
                    .accessibilityLabel(L("Pause charging at"))
                    .accessibilityValue(temp(m.settings.heatStop))
                }
                .disabled(!m.settings.heatEnabled || m.settings.disabled)
            } header: {
                Text(L("Heat protection"))
            } footer: {
                Text(m.settings.heatEnabled
                     ? L("Pauses at %@ and resumes at %@. The default, 35 °C, suits most people.", temp(m.settings.heatStop), temp(m.settings.heatResume))
                     : L("Heat protection is off. Turn it on in the ChargeSurf window."))
            }

            Section {
                Toggle(L("Don't charge while the Mac is asleep"),
                       isOn: Binding(get: { m.settings.sleepStop }, set: { m.settings.sleepStop = $0; m.save() }))
                    .toggleStyle(FormSwitch())
                    .disabled(m.lacksSleepFeatures || m.settings.disabled)
            } footer: {
                Text(m.lacksSleepFeatures ? L("ChargeSurf needs a quick update to use this.")
                     : L("When the Mac goes to sleep on adapter power, charging pauses where it is and the charge range comes back when it wakes. macOS can take a few minutes to apply it."))
            }

            Section {
                Picker(L("Turn on Low Power Mode automatically"),
                       selection: Binding(get: { m.settings.lowPowerBelow }, set: { m.settings.lowPowerBelow = $0; m.save() })) {
                    Text(L("Never")).tag(0)
                    ForEach([50, 30, 20, 10], id: \.self) { Text(L("At %@ or below", pct($0))).tag($0) }
                }
                .disabled(m.lacksSleepFeatures)
            } footer: {
                Text(m.lacksSleepFeatures ? L("ChargeSurf needs a quick update to use this.")
                     : L("On battery power, at that level. It turns off again when you plug in."))
            }

            Section {
                Toggle(L("Show the battery's own level"), isOn: $hardware).toggleStyle(FormSwitch())
            } footer: {
                Text(L("The battery's own level is the charge it reports itself. macOS rounds and smooths it, so the two can differ by a few percent."))
            }

            Section {
                CopyLinkRow(title: L("Charge to 100%"), link: "chargesurf://topup/on")
                CopyLinkRow(title: L("Back to the charge range"), link: "chargesurf://topup/off")
                CopyLinkRow(title: L("Set the range to 60-80%"), link: "chargesurf://limit?lower=60&upper=80")
                CopyLinkRow(title: L("Pause ChargeSurf"), link: "chargesurf://protection/off")
                Button(L("Open Shortcuts")) {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
                        NSWorkspace.shared.openApplication(at: url, configuration: .init())
                    }
                }
            } header: {
                Text(L("Shortcuts"))
            } footer: {
                Text(L("In the Shortcuts app, add Open URLs with one of these links. Click a row to copy its link."))
            }

            Section(L("Diagnostics")) {
                LabeledContent(L("Background service"), value: serviceState)
                if m.serviceIssue == nil {
                    HStack(spacing: 8) {
                        Button(L("Reinstall Background Service…")) { m.fixService() }
                            .disabled(m.helperBusy || !Helper.bundled)
                        if m.helperBusy { ProgressView().controlSize(.small) }
                    }
                    if let e = m.helperMessage {
                        Text(e).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    ServiceFix(compact: true)
                }
                LabeledContent(L("Charge limit in macOS"), value: m.macosLimit > 0 ? pct(m.macosLimit) : "–")
                Button(L("Open log")) { NSWorkspace.shared.open(URL(fileURLWithPath: logPath)) }
            }

            Section {
                Button(L("Uninstall ChargeSurf…"), role: .destructive) { confirmUninstall = true }
                    .disabled(m.helperBusy || !Helper.bundled)
            } footer: {
                Text(L("Removes the background service and the app. Your Mac goes back to charging normally."))
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(L("Uninstall ChargeSurf?"), isPresented: $confirmUninstall) {
            Button(L("Uninstall"), role: .destructive) { m.uninstallEverything() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Your Mac will go back to charging normally. Your stats will be deleted. You'll be asked for your password."))
        }
    }
}

// MARK: - Power page

struct StatTile: View {
    let title: String, usage: Usage?, window: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            if let u = usage {
                Text(fmt(u.avgW, "W")).font(.title3.weight(.semibold)).monospacedDigit()
                Text(L("%@ used", fmt(u.wh, "Wh"))).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                if u.covered < window * 0.9 {
                    Text(L("over %@", duration(Int(u.covered / 60)))).font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Text(L("Collecting data…")).font(.callout).foregroundStyle(.secondary).padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .card()
        .accessibilityElement(children: .combine)
    }
}

struct UsageChart: View {
    let bars: [UsageBar], start: Date, end: Date

    /// Every third full hour, away from the edges so labels are not clipped.
    var ticks: [Date] {
        let cal = Calendar.current
        guard var t = cal.nextDate(after: start.addingTimeInterval(1800), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) else { return [] }
        while cal.component(.hour, from: t) % 3 != 0 { t.addTimeInterval(3600) }
        var r: [Date] = []
        while t < end.addingTimeInterval(-2700) { r.append(t); t.addTimeInterval(3 * 3600) }
        return r
    }

    var body: some View {
        Chart(bars) { b in
            // A bar rising from zero for each time slot (BarMark with xStart/xEnd drew floating dashes).
            RectangleMark(xStart: .value("Start", b.start), xEnd: .value("End", b.end),
                          yStart: .value("W", 0.0), yEnd: .value("W", b.watts))
                .foregroundStyle(Color.orbit.gradient)
                .clipShape(RoundedRectangle(cornerRadius: 1.5))
        }
        .chartXScale(domain: start...end)
        .chartXAxis {
            AxisMarks(values: ticks) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour())
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine()
                AxisValueLabel { if let w = v.as(Double.self) { Text("\(Int(w)) W") } }
            }
        }
        .frame(height: 78)
        .accessibilityLabel(L("Power use, last 12 hours"))
    }
}

struct Check: Identifiable {
    var id: String { title }
    let ok: Bool?            // true: fine, false: worth a look, nil: information
    let title: String, detail: String
}

struct CheckRow: View {
    let c: Check
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: c.ok == true ? "checkmark.circle.fill" : c.ok == false ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(c.ok == true ? Color.green : c.ok == false ? Color.orange : Color.secondary)
                .frame(width: 14)
                .accessibilityLabel(c.ok == true ? L("OK") : c.ok == false ? L("Worth a look") : L("Note"))
            VStack(alignment: .leading, spacing: 1) {
                Text(c.title).font(.caption.weight(.semibold))
                Text(c.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct PowerPage: View {
    @EnvironmentObject var m: Model
    @Environment(\.windowShown) private var windowShown
    var openSettings: () -> Void

    func flow(_ p: PowerNow) -> (String, String) {
        if p.inMW <= 0 || m.power == .battery { return (L("From the battery"), "battery.75percent") }
        let adapter = fmt(Double(p.inMW) / 1000, "W")
        if p.batteryMW > 300 { return (L("Adapter %@, battery charging %@", adapter, fmt(Double(p.batteryMW) / 1000, "W")), "bolt.fill") }
        if p.batteryMW < -300 { return (L("Adapter %@, battery adding %@", adapter, fmt(Double(-p.batteryMW) / 1000, "W")), "battery.50percent") }
        return (L("All from the adapter"), "powerplug")
    }

    func checks(_ c: ChargerInfo, now: Double) -> [Check] {
        var r: [Check] = []
        if let top = c.profiles.last, let low = c.profiles.first {
            let range = low.mv == top.mv ? fmtV(top.mv) : "\(low.mv / 1000)–\(fmtV(top.mv))"
            let using = L("%@, up to %@", fmtV(c.voltageMV), fmt(Double(c.currentMA) / 1000, "A", digits: 2))
            r.append(c.voltageMV >= top.mv
                ? Check(ok: true, title: L("USB Power Delivery"), detail: L("Offers %@. Your Mac uses %@.", range, using))
                : Check(ok: false, title: L("Not using its highest voltage"),
                        detail: L("Your Mac uses %@ of the charger's %@. Try another cable or port.", fmtV(c.voltageMV), fmtV(top.mv))))
        } else {
            r.append(Check(ok: nil, title: L("No USB-PD details"), detail: L("The charger reports %d W at %@.", c.watts, fmtV(c.voltageMV))))
        }
        let peak = max(m.samples.peakW(last: 12 * 3600, now: now) ?? 0, Double(m.powerNow?.loadMW ?? 0) / 1000)
        if peak <= 0 {
            r.append(Check(ok: nil, title: L("Power headroom"), detail: L("Shown once some use has been recorded.")))
        } else if peak <= Double(c.watts) * 0.8 {
            r.append(Check(ok: true, title: L("Enough power for your use"),
                           detail: L("Highest 1-minute use in 12 h: %@ of %d W.", fmt(peak, "W"), c.watts)))
        } else {
            r.append(Check(ok: false, title: L("Close to its limit"),
                           detail: L("Highest 1-minute use in 12 h: %@ of %d W. Under heavy load the battery may have to help.", fmt(peak, "W"), c.watts)))
        }
        if let v = m.powerNow?.voltageMV, v > 0, (m.powerNow?.inMW ?? 0) > 0, c.voltageMV > 0 {
            let low = min(v, m.samples.minVoltage(watts: c.watts, nominalMV: c.voltageMV, last: 12 * 3600, now: now) ?? v)
            r.append(Double(low) >= Double(c.voltageMV) * 0.93
                ? Check(ok: true, title: L("Steady voltage"), detail: L("At the Mac: %@ now, lowest %@ (nominal %@).", fmtV(v), fmtV(low), fmtV(c.voltageMV)))
                : Check(ok: false, title: L("Voltage drops"), detail: L("Lowest %@ at the Mac against %@ nominal. A worn cable or a weak charger can cause this.", fmtV(low), fmtV(c.voltageMV))))
        }
        if let maker = c.manufacturer, !maker.isEmpty {
            r.append(Check(ok: true, title: L("Identifies itself"),
                           detail: c.firmware.map { L("%@, firmware %@", maker, $0) } ?? maker))
        } else {
            r.append(Check(ok: nil, title: L("No brand information"), detail: L("Normal for non-Apple chargers; it does not mean a problem.")))
        }
        return r
    }

    private struct Shown: Equatable, Sendable {
        let sample: Double?, count: Int, now: PowerNow?, charger: ChargerInfo?, onBattery: Bool, blockers: [SleepBlocker], minute: Int
    }

    var body: some View {
        Held(shown: windowShown, key: Shown(sample: m.samples.last?.ts, count: m.samples.count, now: m.powerNow, charger: m.charger,
                                            onBattery: m.power == .battery, blockers: m.sleepBlockers,
                                            minute: Int(Date().timeIntervalSince1970 / 60))) { page }
            .equatable()
    }

    @ViewBuilder private var page: some View {
        let now = Date().timeIntervalSince1970
        VStack(alignment: .leading, spacing: 14) {
            // Now
            HStack(alignment: .center) {
                BigNumber(text: m.powerNow.map { fmt(Double($0.loadMW) / 1000, "W") } ?? "–")
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Mac is using now")).font(.callout.weight(.medium))
                    if let p = m.powerNow {
                        let (text, icon) = flow(p)
                        Label(text, systemImage: icon).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .accessibilityElement(children: .combine)

            // Averages
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Average use")).font(.callout.weight(.semibold))
                HStack(spacing: 8) {
                    StatTile(title: L("Last hour"), usage: m.samples.usage(last: 3600, now: now), window: 3600)
                    StatTile(title: L("Last 12 hours"), usage: m.samples.usage(last: 12 * 3600, now: now), window: 12 * 3600)
                }
                let bars = m.samples.bars(last: 12 * 3600, now: now)
                if bars.count >= 2 {
                    UsageChart(bars: bars, start: Date(timeIntervalSince1970: now - 12 * 3600), end: Date(timeIntervalSince1970: now))
                }
                Text(L("macOS updates these figures about once a minute. History is kept while ChargeSurf runs."))
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            // Charger
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L("Charger")).font(.callout.weight(.semibold))
                    Spacer()
                    if let c = m.charger { Text(c.title).font(.callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
                }
                if let c = m.charger {
                    ForEach(checks(c, now: now)) { CheckRow(c: $0) }
                    Text(L("These checks use what the charger reports and how steady it is. They cannot test safety or build quality."))
                        .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(L("No charger connected.")).font(.callout).foregroundStyle(.secondary)
                }
            }

            Divider()

            // What keeps the Mac awake
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Keeping your Mac awake")).font(.callout.weight(.semibold))
                if m.sleepBlockers.isEmpty {
                    Text(L("Nothing is keeping your Mac awake.")).font(.callout).foregroundStyle(.secondary)
                } else {
                    ForEach(m.sleepBlockers) { b in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: b.display ? "display" : "moon.zzz").foregroundStyle(.secondary).frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(b.name).font(.callout).lineLimit(1)
                                Text(b.display ? L("Keeps the display on") : L("Stops the Mac from sleeping"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if let since = b.since {
                                Text(L("for %@", duration(max(1, Int(Date().timeIntervalSince(since) / 60)))))
                                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Text(L("Apps and system services that stop your Mac from going to sleep on its own, as macOS reports them. Quitting an app you don't need lets the Mac sleep."))
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            PanelFooter(openSettings: openSettings) { EmptyView() }
        }
    }
}

// MARK: - Devices page

/// The first SF Symbol that exists on this macOS.
func symbol(_ names: String...) -> String { names.first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? "circle" }

/// Charge level bar, drawn in SwiftUI so it looks the same in the menu and in README renders.
/// A battery ring around a device glyph, as in the macOS Batteries widget.
struct LevelRing: View {
    let value: Int?
    let icon: String
    var size: CGFloat = 38
    private let hc = HighContrast()
    var color: Color { (value ?? 100) <= 20 ? .orange : .green }
    var body: some View {
        let line = size * 0.09
        ZStack {
            Circle().stroke(Color.primary.opacity(hc.on ? 0.3 : 0.12), lineWidth: line)
            if let v = value {
                Circle().trim(from: 0, to: CGFloat(min(max(v, 0), 100)) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: icon).font(.system(size: size * 0.42))
                .foregroundStyle(value == nil ? Color.secondary : Color.primary)
        }
        .padding(line / 2)
        .frame(width: size, height: size)
        .accessibilityHidden(true)    // the percentage next to it is read instead
    }
}

struct DeviceCard: View {
    let d: ChargedDevice

    var icon: String {
        switch d.kind {
        case .phone: return symbol("iphone", "iphone.gen3")
        case .tablet: return symbol("ipad", "ipad.landscape")
        case .buds: return symbol("airpods.chargingcase.fill", "airpodspro.chargingcase.wireless.fill", "airpods")
        case .accessory: return symbol("cable.connector", "powerplug")
        case .unknown: return symbol("cable.connector", "powerplug")
        case .other: return symbol("externaldrive.connected.to.line.below", "cable.connector")
        }
    }

    var watts: String { d.power.map { fmt(Double($0.mw) / 1000, "W") } ?? "–" }

    var voltage: String? {
        guard let p = d.power, p.mw >= 250, d.kind != .accessory else { return nil }
        return p.mv > 5600 ? L("%@ fast charging", fmtV(Int((Double(p.mv) / 1000).rounded()) * 1000)) : L("5 V standard")
    }

    var status: String? {
        if d.full { return L("Full") }
        if let m = d.minutesToFull, let t = d.fullAt {
            return L("Full around %@ (in %@)", t.formatted(date: .omitted, time: .shortened), duration(m))
        }
        if d.charging == true { return L("Charging now") }
        return nil
    }

    var details: String? {
        var parts: [String] = []
        if let w = d.batteryMW, d.charging == true { parts.append(L("Battery gets %@", fmt(Double(w) / 1000, "W"))) }
        if let h = d.health { parts.append(L("Health %@", pct(h))) }
        if let c = d.cycles { parts.append(L("%d cycles", c)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        let buds = d.levels.filter { $0.label != L("Case") }
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 10) {
                LevelRing(value: d.percent, icon: icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(d.name).font(.callout.weight(.semibold)).lineLimit(1)
                    Text([L("Port %d", d.port), d.kind == .accessory ? L("accessory") : voltage, d.subtitle].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    if let p = d.percent { Text(pct(p)).font(.callout.weight(.semibold)) }
                    Text(watts).font(d.percent == nil ? .callout.weight(.semibold) : .caption)
                        .foregroundStyle(d.percent == nil ? .primary : .secondary)
                }
                .monospacedDigit().fixedSize()
            }
            Group {
                if !buds.isEmpty {
                    HStack(spacing: 12) {
                        ForEach(buds, id: \.label) { l in
                            HStack(spacing: 5) {
                                LevelRing(value: l.value, icon: l.label == L("Left") ? symbol("airpodpro.left", "airpod.left", "airpods") : symbol("airpodpro.right", "airpod.right", "airpods"), size: 24)
                                Text("\(l.label) \(pct(l.value))").font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                            }
                        }
                    }
                }
                if d.percent != nil, let s = status { Text(s).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
                if let x = details { Text(x).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8) }
                if let n = d.note { Text(n).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.leading, 48)
        }
        .padding(10)
        .card()
        .accessibilityElement(children: .combine)
    }
}

struct DevicesPage: View {
    @EnvironmentObject var m: Model
    var openSettings: () -> Void

    var body: some View {
        let total = m.devices.compactMap { $0.power?.mw }.reduce(0, +)
        let charging = m.devices.filter { $0.kind != .accessory && ($0.power?.mw ?? 0) >= 250 }.count
        let accessories = m.devices.filter { $0.kind == .accessory }.count
        let to = charging == 1 ? L("to 1 device over USB-C") : L("to %d devices over USB-C", charging)
        let extra = accessories == 0 ? nil : accessories == 1 ? L("1 accessory") : L("%d accessories", accessories)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                BigNumber(text: fmt(Double(total) / 1000, "W"))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Mac is giving out")).font(.callout.weight(.medium))
                    Text([to, extra].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .accessibilityElement(children: .combine)
            if m.devices.isEmpty {
                Text(L("Nothing is plugged into the USB-C ports."))
                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 6)
            }
            ForEach(m.devices) { DeviceCard(d: $0) }
            Text(L("Port power comes from macOS and updates about once a minute. iPhone and iPad details need Trust This Computer on the device."))
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            PanelFooter(openSettings: openSettings) { EmptyView() }
        }
    }
}

struct PanelFooter<Leading: View>: View {
    var openSettings: () -> Void
    @ViewBuilder var leading: Leading
    @Environment(\.inWindow) private var inWindow
    var body: some View {
        if !inWindow { HStack(spacing: 10) {
            leading
            Spacer()
            Button(action: openSettings) { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help(L("Settings") + " (⌘,)").accessibilityLabel(L("Settings"))
        } }
    }
}

/// Panel-wide shortcuts. The panel has no menu bar of its own, so these work while it is open.
struct PanelShortcuts: View {
    let openSettings: () -> Void
    let openWindow: () -> Void
    var body: some View {
        ZStack {
            Button("", action: openSettings).keyboardShortcut(",", modifiers: .command)
            Button("", action: openWindow).keyboardShortcut("o", modifiers: .command)
            Button("") { NSApp.terminate(nil) }.keyboardShortcut("q", modifiers: .command)
        }
        .buttonStyle(.plain).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

/// The top of the panel: the percentage and what is happening, in one headline and a line or two.
struct PanelStatus: View {
    @EnvironmentObject var m: Model
    @AppStorage(Pref.tempUnit) private var tempUnit = ""          // redraw when the unit changes
    @AppStorage(Pref.hardwarePercent) private var hardware = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            BigNumber(text: pct(m.shownPercent))
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Group {
                        symbolImage(m.headIcon, size: 15)
                    }
                    .foregroundStyle(m.headColor)
                    Text(m.headline).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(m.sublines, id: \.self) { line in
                    Text(line).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if hardware, let raw = m.rawPercent, raw != m.percent {
                    Text(L("macOS shows %@", pct(m.percent))).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .help(m.macosCalibrating ? L(calibrationExplanation) : m.power == .draining ? L("macOS does this briefly after a limit change.") : "")
    }
}

/// Why the battery goes to 100% during a macOS calibration (window footer and panel tooltip).
let calibrationExplanation = "macOS recalibrates the battery when its last measurement is a few days old, and ignores every charge limit, its own included, until the battery is full. Afterwards ChargeSurf holds the charge without draining it. Letting the Mac sleep unplugged now and then may help macOS take its measurement."

/// Lines that appear only when they matter: warnings, a pending Full by, Low Power Mode and heat.
struct PanelAlerts: View {
    @EnvironmentObject var m: Model
    @AppStorage(Pref.tempUnit) private var tempUnit = ""
    var body: some View {
        Group {
            if let e = m.error {
                InfoLine(icon: "xmark.octagon.fill", text: e, tint: .red)
            }
            if m.daemonAlive && !m.settings.disabled {
                if !m.settings.heatEnabled {
                    InfoLine(icon: "thermometer.medium", text: L("Heat protection is off"), tint: .orange)
                } else if m.mode != "heat_protection", let t = m.temperature, t >= Double(m.settings.heatStop) - 2 {
                    InfoLine(icon: "thermometer.high", text: L("Battery is warm: %@", temp(t)), tint: .orange)
                }
                if let (text, warn) = fullByCaption(m) {
                    HStack(alignment: .firstTextBaseline) {
                        InfoLine(icon: "alarm", text: L("Full by") + ": " + text, tint: warn ? .orange : Color.orbit)
                        Button(m.fullByDays != 0 ? L("Turn Off") : L("Cancel")) { m.setFullBy(false) }.buttonStyle(.link).font(.caption)
                    }
                }
            }
            if m.lowPowerMode {
                InfoLine(icon: "battery.25percent", text: L("Low Power Mode is on"), tint: .yellow)
            }
            if let cond = m.health?.condition, !["Good", "Normal"].contains(cond) {
                InfoLine(icon: "exclamationmark.triangle.fill", text: L("Service recommended"), tint: .orange)
            }
        }
    }
}

// MARK: - Main window

struct WindowSection: Identifiable {
    let id: String, title: String, icon: String
    static var all: [WindowSection] { [
        .init(id: "battery", title: L("Battery"), icon: "battery.75percent"),
        .init(id: "power", title: L("Power"), icon: "powerplug"),
        .init(id: "devices", title: L("Devices"), icon: "cable.connector"),
        .init(id: "history", title: L("History"), icon: "chart.bar.xaxis"),
        .init(id: "temperature", title: L("Temperature"), icon: "thermometer.medium"),
    ] }
    /// The settings, as two more pages under their own heading in the sidebar.
    static var settings: [WindowSection] { [
        .init(id: "general", title: L("General"), icon: "gearshape"),
        .init(id: "advanced", title: L("Advanced"), icon: "gearshape.2"),
    ] }
    /// Page names from older versions and from links, mapped to today's pages.
    static func normalized(_ id: String) -> String {
        switch id {
        case "overview", "charge": return "battery"
        case "energy": return "power"
        case "stats": return "history"
        case "settings": return "general"
        default: return (all + settings).contains { $0.id == id } ? id : "battery"
        }
    }
    static func named(_ id: String) -> WindowSection { (all + settings).first { $0.id == normalized(id) } ?? all[0] }
}

/// The main window: five pages, and the settings (General, Advanced) below them; ⌘, opens General.
///
/// SwiftUI keeps a closed window and goes on updating what is in it, so the pages are taken out
/// while the window is closed: no charts are drawn that nobody sees. While it is open but can't be
/// seen, the pages stay but their charts are not drawn again (`Held`): taking them out would leave an
/// empty window in Mission Control and Stage Manager, and lose the scroll position.
struct MainWindow: View {
    @ViewState private var open = true
    @ViewState private var shown = true

    var body: some View {
        Group { if open { MainWindowContent() } else { Color.clear } }
            .frame(minWidth: 680, minHeight: 560)
            .environment(\.windowShown, shown)
            .background(WindowWatcher(open: $open, shown: $shown))
            .onAppear { updateDockIcon(appearing: true) }
            .onDisappear { updateDockIcon(appearing: false) }
    }
}

/// Tells whether the window it is in is open (a covered or minimized window, or one on another
/// Space, is), and whether any of it can be seen.
struct WindowWatcher: NSViewRepresentable {
    @Binding var open: Bool
    @Binding var shown: Bool

    final class Watcher: NSView {
        var changed: ((_ open: Bool, _ shown: Bool) -> Void)?
        private var visible: NSKeyValueObservation?
        private var tokens: [NSObjectProtocol] = []
        override func viewDidMoveToWindow() {
            tokens.forEach(NotificationCenter.default.removeObserver); tokens = []
            // Ordering in and out, whether or not the app is active or the display is on. The
            // notifications are a second chance, so that an open window is never left empty.
            visible = window?.observe(\.isVisible) { [weak self] _, _ in DispatchQueue.main.async { self?.check() } }
            guard let window else { return }
            for name in [NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.didChangeOcclusionStateNotification] {
                tokens.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    DispatchQueue.main.async { self?.check() }
                })
            }
        }
        private func check() {
            guard let w = window else { return }
            // The key window counts as seen whatever macOS says, so that a window in use never stands still.
            changed?(w.isVisible || w.isMiniaturized, !w.isMiniaturized && (w.isKeyWindow || w.occlusionState.contains(.visible)))
        }
        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ v: Watcher, context: Context) {
        v.changed = { if open != $0 { open = $0 }; if shown != $1 { shown = $1 } }
    }
}

struct MainWindowContent: View {
    @EnvironmentObject var m: Model

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { Optional(WindowSection.normalized(m.section)) },
                                    set: { if let s = $0 { m.section = s } })) {
                ForEach(WindowSection.all) { s in
                    Label(s.title, systemImage: symbol(s.icon, "circle")).tag(s.id)
                }
                Section(L("Settings")) {
                    ForEach(WindowSection.settings) { s in
                        Label(s.title, systemImage: symbol(s.icon, "circle")).tag(s.id)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
        } detail: {
            MainWindowDetail()
        }
    }
}

struct MainWindowDetail: View {
    @EnvironmentObject var m: Model
    var body: some View {
        let section = WindowSection.normalized(m.section)
        Group {
            if section == "battery" {
                BatteryPage()
            } else if section == "general" {
                GeneralSettings()
            } else if section == "advanced" {
                AdvancedSettings()
            } else {
                ScrollView {
                    Group {
                        switch section {
                        case "power": PowerPage(openSettings: {})
                        case "devices": DevicesPage(openSettings: {})
                        case "temperature": ThermalPage()
                        default: StatsPage()
                        }
                    }
                    .frame(maxWidth: 520, alignment: .leading)
                    .padding(.horizontal, 28).padding(.vertical, 22)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .environment(\.inWindow, true)
        .navigationTitle(WindowSection.named(section).title)
        .overlay(alignment: .bottom) {
        }
    }
}

/// The Battery page: what is happening, the charge range, charging to 100%, heat protection, pause.
struct BatteryPage: View {
    @EnvironmentObject var m: Model
    @AppStorage(Pref.tempUnit) private var tempUnit = ""
    @ViewState private var confirmPause = false

    var body: some View {
        Form {
            Section {
                PanelStatus()
                if m.macosCalibrating {
                    Text(L(calibrationExplanation)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ServiceFix()
                let health = [m.health?.maxCapacity.map { L("Health %@", pct($0)) }, m.cycles.map { L("%d cycles", $0) }].compactMap { $0 }
                if !health.isEmpty {
                    LabeledContent(L("Battery health"), value: health.joined(separator: " · "))
                }
                if let cond = m.health?.condition, !["Good", "Normal"].contains(cond) {
                    Label { Text(L("Service recommended")) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }

            Section {
                RangeSlider(color: m.rangeColor).disabled(m.settings.disabled)
            } header: {
                Text(L("Charge range"))
            } footer: {
                Text(L("Recommended: 60–80%. ChargeSurf charges to the upper limit, then holds the charge on adapter power until the battery drops below the lower limit. A new upper limit applies the next time the Mac charges; the battery is never drained to reach it."))
            }

            Section(L("Charge to 100%")) {
                HStack {
                    Button {
                        m.settings.fullCharge.toggle(); m.save()
                    } label: {
                        Label(m.settings.fullCharge ? L("Stop charging to 100%") : L("Charge to 100% now"), systemImage: Mode.toFull)
                    }
                    .disabled(m.settings.disabled || !m.daemonAlive)
                    Spacer()
                    if !m.settings.fullCharge, m.power != .battery, m.percent < 100, let mins = m.minutesToCharge(to: 100) {
                        Text(L("About %@", duration(mins))).foregroundStyle(.secondary)
                    }
                }
                FullByRow()
            }

            Section {
                Toggle(L("Pause charging when the battery is warm"),
                       isOn: Binding(get: { m.settings.heatEnabled }, set: { m.settings.heatEnabled = $0; m.save() }))
                    .toggleStyle(FormSwitch())
                    .disabled(m.settings.disabled)
            } footer: {
                Text(L("Pauses at %@ and resumes at %@. You can change the temperature in Settings > Advanced.",
                       temp(m.settings.heatStop), temp(m.settings.heatResume)))
            }

            Section {
                if m.settings.disabled {
                    Button(L("Resume ChargeSurf")) { m.settings.disabled = false; m.save() }
                } else {
                    Button(L("Pause ChargeSurf…")) { confirmPause = true }
                }
            } footer: {
                Text(L("While ChargeSurf is paused, your Mac charges to 100% as usual."))
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(L("Pause ChargeSurf?"), isPresented: $confirmPause) {
            Button(L("Pause")) { m.settings.disabled = true; m.save() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Your Mac charges to 100% as usual until you resume ChargeSurf."))
        }
    }
}

/// The menu bar's last image. The label is asked for every few seconds; the same image object
/// again tells macOS that there is nothing to draw. An image with colors of its own is made
/// again each minute, in case the menu bar turned light or dark behind it.
@MainActor enum MenuBarImages {
    private static var last: (key: String, minute: Int, image: NSImage)?
    static func image(_ key: String, make: () -> NSImage) -> NSImage {
        let minute = Int(Date().timeIntervalSince1970 / 60)
        if let l = last, l.key == key, l.image.isTemplate || l.minute == minute { return l.image }
        let made = make()
        last = (key, minute, made)
        return made
    }
}

/// What the menu bar shows, according to the user's preferences.
struct MenuBarLabel: View {
    @EnvironmentObject var m: Model
    var previewOnBattery = false
    @AppStorage(Pref.icon) private var showIcon = true
    @AppStorage(Pref.percent) private var showPercent = true
    @AppStorage(Pref.hardwarePercent) private var hardware = false   // redraw when it changes
    @AppStorage(Pref.timeOnBattery) private var showTimeOnBattery = true
    @AppStorage(Pref.timeCharging) private var showTimeCharging = false
    @AppStorage(Pref.style) private var style = "icon"
    @ObservedObject private var updates = Updates.shared

    var text: String {
        var parts: [String] = []
        if showPercent && style != "battery" { parts.append(pct(m.shownPercent)) }
        if showTimeOnBattery {
            if let t = m.timeToEmpty { parts.append(compactDuration(t)) }
            else if previewOnBattery { parts.append("3:25") }
        }
        if showTimeCharging, let target = m.chargeTarget, let mins = m.minutesToCharge(to: target) {
            parts.append("→" + compactDuration(mins))
        }
        return parts.joined(separator: " · ")
    }

    /// The battery style's color and small sign for what is happening. Holding and running on
    /// battery look like any menu bar icon; the rest get a color and a sign, and the battery
    /// turns red at 10% or less on battery. Low Power Mode keeps its yellow, as elsewhere.
    var batteryLook: (color: NSColor?, glyph: String?) {
        let state = m.state, plain = ["sailing", "battery"].contains(state)
        let sign = plain ? nil : Mode.symbol(state)
        if state == "unprotected" { return (.systemRed, sign) }
        if m.lowPowerMode { return (.systemYellow, sign) }
        if state == "battery", m.shownPercent <= 10 { return (.systemRed, nil) }
        return (plain ? nil : NSColor(Mode.color(state)), sign)
    }

    var body: some View {
        let new = updates.shown != nil && !previewOnBattery         // a sign for a new version
        Group {
            if style == "text" {
                let top = previewOnBattery && m.power != .battery && showTimeOnBattery ? Mode.word("battery") : Mode.word(m.state)
                let bottom = text.isEmpty ? pct(m.shownPercent) : text, low = m.lowPowerMode
                Image(nsImage: MenuBarImages.image("text|\(top)|\(bottom)|\(low)|\(new)") {
                    let label = stackedLabel(top: top, bottom: bottom, dot: low ? .systemYellow : nil)
                    return new ? withUpdateSign(label) : label
                })
            } else if style == "battery" {
                // The menu bar shows one image and one text: with the mode icon, icon and battery
                // are drawn into a single image (a second Image would be dropped).
                HStack(spacing: 4) {
                    let look = batteryLook, percent = m.shownPercent, icon = showIcon ? m.headIcon : nil, low = m.lowPowerMode
                    let number = showPercent, key = "battery|\(percent)|\(number)|\(m.state)|\(icon ?? "")|\(low)|\(new)"
                    Image(nsImage: MenuBarImages.image(key) {
                        let battery = batteryLabel(percent: percent, number: number, color: look.color, glyph: icon == nil ? look.glyph : nil)
                        guard let icon, let mark = menuIcon(icon, color: low ? .systemYellow : nil) else { return new ? withUpdateSign(battery) : battery }
                        return new ? withUpdateSign(joinedLabel(mark, battery)) : joinedLabel(mark, battery)
                    })
                    if !text.isEmpty { Text(text).monospacedDigit() }
                }
            } else {
                HStack(spacing: 3) {
                    if showIcon || text.isEmpty {
                        if new, let mark = menuIcon(m.headIcon, color: m.lowPowerMode ? .systemYellow : nil) {
                            Image(nsImage: MenuBarImages.image("icon|\(m.headIcon)|\(m.lowPowerMode)|new") { withUpdateSign(mark) })
                        } else if m.lowPowerMode, let img = coloredSymbol(m.headIcon, .systemYellow) { Image(nsImage: img) }
                        else { symbolImage(m.headIcon, size: 17) }
                    } else if new {
                        Image(nsImage: updateSign())
                    }
                    if !text.isEmpty { Text(text).monospacedDigit() }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("ChargeSurf, \(Mode.name(m.state)), \(pct(m.shownPercent))" + (updates.shown.map { ", " + L("ChargeSurf %@ is available", $0) } ?? ""))
    }
}

/// The text menu bar style: a small capitalized word above the percentage, both centered, drawn
/// as one template image so the menu bar colors it. In Low Power Mode a yellow dot stands before it,
/// and the text is drawn in the menu bar's own color. A MenuBarExtra label cannot stack two lines
/// of text itself.
func stackedLabel(top: String, bottom: String, dot: NSColor?) -> NSImage {
    let cjk = appLanguage.hasPrefix("zh") || appLanguage == "ja" || appLanguage == "ko"   // too fine at 7.5 pt
    let ink: NSColor = dot == nil ? .black : .labelColor       // labelColor resolves when drawn
    let t = NSAttributedString(string: top, attributes: [
        .font: NSFont.systemFont(ofSize: cjk ? 9 : 7.5, weight: .semibold), .kern: cjk ? 0 : 0.5, .foregroundColor: ink])
    let b = NSAttributedString(string: bottom, attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: ink])
    let ts = t.size(), bs = b.size()
    let left: CGFloat = dot == nil ? 0 : 8, w = ceil(max(ts.width, bs.width)) + 2, h: CGFloat = 22
    let img = NSImage(size: NSSize(width: left + w, height: h), flipped: false) { _ in
        if let dot { dot.set(); NSBezierPath(ovalIn: NSRect(x: 0, y: h / 2 - 2.75, width: 5.5, height: 5.5)).fill() }
        b.draw(at: NSPoint(x: left + (w - bs.width) / 2, y: 0))
        t.draw(at: NSPoint(x: left + (w - ts.width) / 2, y: h - ts.height + 0.5))
        return true
    }
    img.isTemplate = dot == nil
    img.accessibilityDescription = "\(top) \(bottom)"
    return img
}

/// The battery menu bar style: a battery outline filled to the charge level, optionally with the
/// number inside, and a small sign after it for what is happening. With the number, the fill is
/// faint and the digits solid, so they read at any level. Without a color it is a template image
/// that the menu bar colors like any icon; with one, the battery and sign take the color and the
/// digits stay black or white to match the menu bar.
func batteryLabel(percent: Int, number: Bool, color: NSColor?, glyph: String? = nil) -> NSImage {
    let p = CGFloat(min(100, max(0, percent))) / 100
    let body = NSRect(x: 0.5, y: 5.5, width: 25, height: 12)      // 22 pt tall menu bar slot
    let sign = glyph.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)) }
    let w: CGFloat = 29 + (sign.map { $0.size.width + 1.5 } ?? 0), h: CGFloat = 22
    let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { _ in
        let ink = color ?? .black
        // Outline and the terminal on the right, faint as in macOS.
        ink.withAlphaComponent(color == nil ? 0.4 : 0.6).set()
        let outline = NSBezierPath(roundedRect: body, xRadius: 3.5, yRadius: 3.5)
        outline.lineWidth = 1
        outline.stroke()
        NSBezierPath(roundedRect: NSRect(x: body.maxX + 1, y: body.midY - 2, width: 1.75, height: 4),
                     xRadius: 0.8, yRadius: 0.8).fill()
        // The charge: inset, rounded, at least a sliver so 1% still shows.
        let inner = body.insetBy(dx: 1.5, dy: 1.5)
        let fill = NSRect(x: inner.minX, y: inner.minY, width: max(1.5, inner.width * p), height: inner.height)
        ink.withAlphaComponent(number ? (color == nil ? 0.35 : 0.55) : 1).set()
        NSBezierPath(roundedRect: fill, xRadius: 2, yRadius: 2).fill()
        if let sign {
            let tinted = NSImage(size: sign.size, flipped: false) { r in
                sign.draw(in: r); ink.set(); r.fill(using: .sourceAtop); return true
            }
            tinted.draw(at: NSPoint(x: 30.5, y: (h - sign.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
        }
        guard number else { return true }
        // Black or white for the menu bar the image is drawn in (labelColor resolves when drawn).
        let digits: NSColor = color == nil ? .black : .labelColor
        let s = NSAttributedString(string: "\(percent)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: percent >= 100 ? 8.5 : 9.5, weight: .bold),
            .foregroundColor: digits])
        let size = s.size()
        s.draw(at: NSPoint(x: body.midX - size.width / 2, y: body.midY - size.height / 2 + 0.25))
        return true
    }
    img.isTemplate = color == nil
    img.accessibilityDescription = pct(percent)
    return img
}

/// A non-template SF Symbol, so the menu bar draws it in color (Low Power Mode is yellow, as in macOS).
/// The mode icon as the menu bar draws it: a template image, or in `color` (Low Power Mode).
func menuIcon(_ name: String, color: NSColor?) -> NSImage? {
    if let color { return coloredSymbol(name, color) }
    if name == SailMark.name { return SailMark.image(size: 17) }
    let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
    img?.isTemplate = true
    return img
}

/// Black or white like the menu bar's own icons; labelColor is a little see-through and looks dim there.
let menuBarInk = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white : .black }

/// Two menu bar images side by side, as one image, centred on a 22 pt tall slot. It stays a
/// template when both parts are; otherwise the template part is drawn in the menu bar's text
/// color (menuBarInk, resolved when the image is drawn, so it is right on light and dark bars).
func joinedLabel(_ a: NSImage, _ b: NSImage, gap: CGFloat = 4) -> NSImage {
    let h = max(22, a.size.height, b.size.height), w = a.size.width + gap + b.size.width
    let template = a.isTemplate && b.isTemplate
    let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { _ in
        func draw(_ part: NSImage, x: CGFloat) {
            let origin = NSPoint(x: x, y: ((h - part.size.height) / 2).rounded())
            if part.isTemplate && !template {
                let tinted = NSImage(size: part.size, flipped: false) { r in
                    part.draw(in: r); menuBarInk.set(); r.fill(using: .sourceAtop); return true
                }
                tinted.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
            } else {
                part.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
            }
        }
        draw(a, x: 0)
        draw(b, x: a.size.width + gap)
        return true
    }
    img.isTemplate = template
    img.accessibilityDescription = [a.accessibilityDescription, b.accessibilityDescription].compactMap { $0 }.joined(separator: " ")
    return img
}

func coloredSymbol(_ name: String, _ color: NSColor) -> NSImage? {
    if name == SailMark.name { return SailMark.image(size: 17, color: color) }
    let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: L("Low Power Mode"))?
        .withSymbolConfiguration(config) else { return nil }
    img.isTemplate = false
    return img
}

// MARK: - Background service setup, without Terminal

/// Installs, repairs, updates or removes the background service with the scripts inside the app
/// (Contents/Resources/helper). macOS asks for an administrator password first.
enum Helper {
    static let label = "io.github.mirakoz.chargesurf"
    static var folder: URL? { Bundle.main.resourceURL?.appendingPathComponent("helper") }
    static var bundled: Bool {
        folder.map { FileManager.default.isExecutableFile(atPath: $0.appendingPathComponent("build/chargesurfd").path) } ?? false
    }
    static var installed: Bool { FileManager.default.fileExists(atPath: "/Library/LaunchDaemons/\(label).plist") }

    enum Outcome { case done, cancelled, failed(String) }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Runs a shell command as root through osascript, which shows macOS's own password dialog.
    static func runAsAdmin(_ command: String) async -> Outcome {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-e", "do shell script \"\(escaped)\" with administrator privileges"]
                let err = Pipe(), out = Pipe()
                p.standardError = err; p.standardOutput = out
                do { try p.run() } catch { cont.resume(returning: .failed(error.localizedDescription)); return }
                p.waitUntilExit()
                let e = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                if p.terminationStatus == 0 { cont.resume(returning: .done) }
                else if e.contains("-128") { cont.resume(returning: .cancelled) }
                else {
                    // osascript adds "execution error: ... (n)"; keep the script's own last line.
                    let line = e.components(separatedBy: "execution error: ").last ?? e
                    cont.resume(returning: .failed(line.replacingOccurrences(of: #"\s*\(-?\d+\)\s*$"#, with: "", options: .regularExpression)
                                                   .trimmingCharacters(in: .whitespacesAndNewlines)))
                }
            }
        }
    }

    static func install() async -> Outcome {
        guard let f = folder, bundled else { return .failed(L("This copy of ChargeSurf has no background service inside. Download it again from the project page.")) }
        return await runAsAdmin(quote(f.appendingPathComponent("install.sh").path))
    }

    /// Removes the service (releasing the macOS limit), the app, its login item and the user's stats.
    static func uninstall() async -> Outcome {
        guard let f = folder, bundled else { return .failed(L("This copy of ChargeSurf has no background service inside. Download it again from the project page.")) }
        let data = NSHomeDirectory() + "/Library/Application Support/ChargeSurf"
        return await runAsAdmin("rm -rf \(quote(data)); SUDO_USER=\(quote(NSUserName())) \(quote(f.appendingPathComponent("uninstall.sh").path))")
    }
}

// MARK: - Setup guide

/// Other charge limiters that change the same macOS setting: running apps named AlDente,
/// and the batt daemon.
func otherChargeLimiters() -> [String] {
    var found: [String] = []
    if NSWorkspace.shared.runningApplications.contains(where: {
        ($0.bundleIdentifier ?? "").lowercased().contains("aldente") || ($0.localizedName ?? "").lowercased().contains("aldente")
    }) { found.append("AlDente") }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    p.arguments = ["-x", "batt"]
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    if (try? p.run()) != nil { p.waitUntilExit(); if p.terminationStatus == 0 { found.append("batt") } }
    return found
}

struct OnboardingView: View {
    @EnvironmentObject var m: Model
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Pref.onboardingDone) private var done = false
    @AppStorage(Pref.style) private var style = "icon"
    @AppStorage(Pref.tempUnit) private var tempUnit = ""
    @ViewState private var others: [String] = []

    /// The first check that fails, as one sentence and the button that fixes it. Checks run quietly.
    var issue: (text: String, button: String, action: () -> Void)? {
        if !m.daemonAlive && !Helper.installed {
            return (L("ChargeSurf needs to finish setting up. You'll be asked for your password."), L("Finish Setup…"), m.fixService)
        }
        if !m.daemonAlive {
            return (L("ChargeSurf needs to run in the background. Turn on ChargeSurf in Login Items."), L("Open Login Items"), {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
            })
        }
        if m.needsUpdate {
            return (L("ChargeSurf needs a quick update to use all features. You'll be asked for your password."), L("Update…"), m.fixService)
        }
        if let other = others.first {
            return (L("%@ is also limiting charging. Quit it so the two don't conflict.", other), L("Show %@", other), {
                NSWorkspace.shared.runningApplications.first { ($0.localizedName ?? "").lowercased().contains(other.lowercased()) }?
                    .activate()
            })
        }
        let target = Int(m.status["target_limit"] ?? "") ?? -1
        if target > 0, target < 100, !m.settings.disabled, m.macosLimit > 0, m.macosLimit != target {
            return (L("macOS is using a different charge limit. Leave Battery > Charge Limit as it is while ChargeSurf runs."), L("Open Battery Settings"), {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!)
            })
        }
        return nil
    }

    func finish() { done = true; dismissWindow(id: "onboarding") }

    /// A state as the menu bar shows it, in the style the user has, with its name and what it means.
    private func sign(_ state: String, _ about: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Group {
                if style == "text" { Text(Mode.word(state)).font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6) }
                else { symbolImage(Mode.symbol(state), size: 17).font(.system(size: 15)) }
            }
            .frame(width: style == "text" ? 74 : 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(Mode.name(state)).font(.callout.weight(.medium))
                Text(about).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        let issue = issue
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                symbolImage(issue == nil ? m.headIcon : SailMark.name, size: 34).font(.system(size: 28)).foregroundStyle(issue == nil ? m.headColor : Color.orbit)
                VStack(alignment: .leading, spacing: 2) {
                    Text(issue == nil ? m.headline : L("Welcome to ChargeSurf"))
                        .font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    if issue == nil { Text(L("ChargeSurf is protecting your battery")).foregroundStyle(.secondary) }
                }
            }

            if let issue {
                VStack(alignment: .leading, spacing: 8) {
                    Label { Text(issue.text).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    HStack(spacing: 8) {
                        Button(issue.button, action: issue.action).buttonStyle(.borderedProminent).disabled(m.helperBusy)
                        if m.helperBusy { ProgressView().controlSize(.small) }
                    }
                    if let e = m.helperMessage {
                        Text(e).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(.orange, 0.08)
            }

            RangeSlider(color: .orbit, editable: false)
            Text(L("While your Mac is plugged in, ChargeSurf keeps the battery between %@ and %@. Batteries last longer when they don't sit at 100%%.",
                   pct(m.settings.lower), pct(m.settings.upper)))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                Text(L("What the menu bar will show")).font(.callout.weight(.semibold))
                sign("sailing", L("Runs on the adapter. Charges again below %@.", pct(m.settings.lower)))
                sign("charging", L("Charges up to %@.", pct(m.settings.upper)))
                sign("heat_protection", L("The battery is at %@ or more. Charging resumes at %@.", temp(m.settings.heatStop), temp(m.settings.heatResume)))
                sign("calibrating", L("It charges to 100% once. ChargeSurf can't stop this."))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()

            Text(L("Need a full battery for a trip? Click ChargeSurf in the menu bar and choose Charge to 100%."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            HStack {
                Button(L("Change Range…")) {
                    m.section = "battery"
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                if issue != nil {
                    Button(L("Continue Anyway"), action: finish)
                } else {
                    Button(L("Done"), action: finish).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 460)
        .task {
            while !Task.isCancelled {
                others = otherChargeLimiters()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}

// MARK: - App

/// Offscreen window that draws its controls in the active (key) state, for --preview.
final class PreviewWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

extension Notification.Name {
    static let chargeSurfOpen = Notification.Name("io.github.mirakoz.chargesurf.open")   // object: page name or nil
    static let chargeSurfLink = Notification.Name("io.github.mirakoz.chargesurf.link")   // object: URL
}

/// Links (chargesurf://...) and opening the app again from Finder or Spotlight.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Links that arrive before the menu bar item is ready (a cold launch from a link).
    @MainActor static var pendingLinks: [URL] = []
    @MainActor static var ready = false

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for u in urls {
                if AppDelegate.ready { NotificationCenter.default.post(name: .chargeSurfLink, object: u) }
                else { AppDelegate.pendingLinks.append(u) }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NotificationCenter.default.post(name: .chargeSurfOpen, object: nil)
        return false
    }
}

@main
struct ChargeSurfApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var m = Model(live: !CommandLine.arguments.contains("--preview"))

    init() {
        // --preview out.png [--page main|battery|power|devices|history|temperature|settings|advanced|onboarding|menubar] [--dark] [--demo sailing|charging|topup|heat|calibrating|battery|lowpower|paused|noservice [--no-fan]] [--update ask|new|current|failed|updating|updatefailed [--brew]]: render to PNG and exit.
        let args = CommandLine.arguments
        // --notify-test [calibration|update]: ask for permission if needed and show a sample notification.
        if args.contains("--notify-test") {
            Notifier.shared.setUp()
            if args.contains("calibration") { Notifier.shared.calibrating() } else if args.contains("update") { Notifier.shared.newVersion("0.0.1") } else { Notifier.shared.deviceFull("iPhone", id: "test") }
            RunLoop.main.run(until: Date().addingTimeInterval(4))
            exit(0)
        }
        if let i = args.firstIndex(of: "--preview"), i + 1 < args.count {
            let path = args[i + 1]
            let dark = args.contains("--dark")
            let page = args.firstIndex(of: "--page").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "main"
            MainActor.assumeIsolated {
                let model = Model(live: false)
                if let d = args.firstIndex(of: "--demo"), d + 1 < args.count { model.applyDemo(args[d + 1]) }
                if let u = args.firstIndex(of: "--update"), u + 1 < args.count { Updates.shared.demo(args[u + 1]) }
                if args.contains("--live-devices") { model.loadDevicesNow() }
                let content: AnyView
                switch page {
                case "menubar": content = AnyView(MenuBarLabel().font(.system(size: 13)).padding(.horizontal, 8).padding(.vertical, 3))
                case "settings": content = AnyView(GeneralSettings().frame(width: 520, height: args.contains("--tall") ? 980 : 560))
                case "advanced": content = AnyView(AdvancedSettings().frame(width: 520, height: 1180))
                case "battery", "history", "temperature", "stats", "charge", "overview":
                    model.section = WindowSection.normalized(page)
                    content = AnyView(MainWindowDetail().frame(width: 560, height: model.section == "battery" ? 860 : model.section == "temperature" ? (model.hasFan ? 1080 : 760) : 750))
                case "achievements":        // the four cards to share
                    let r = BatteryRecord(model.stats)
                    content = AnyView(HStack(spacing: 12) { ForEach(r.achievements) { AchievementCard(a: $0).clipShape(RoundedRectangle(cornerRadius: 18)) } }.padding(12))
                case "achievementshare":    // what a click on an achievement opens, and the picture it hands over
                    let card = BatteryRecord(model.stats).achievements.first.map { AchievementCard(a: $0) }
                    if let t = card?.image()?.tiffRepresentation, let rep = NSBitmapImageRep(data: t) { print("shared picture: \(rep.pixelsWide)x\(rep.pixelsHigh)") }
                    content = AnyView(Group { if let card { AchievementShare(card: card) } })
                case "sharecard":
                    let s = StatsSummary(model.stats, days: 7)
                    let range = args.firstIndex(of: "--range").map { args[$0 + 1].split(separator: "-").compactMap { Int($0) } } ?? [60, 80]
                    content = AnyView(ShareCard(summary: s, period: 7, lower: range[0], upper: range[1], health: 96))
                case "power": content = AnyView(PowerPage(openSettings: {}).padding(16).frame(width: 320).environment(\.inWindow, true))
                case "devices": content = AnyView(DevicesPage(openSettings: {}).padding(16).frame(width: 320).environment(\.inWindow, true))
                case "onboarding": content = AnyView(OnboardingView())
                default: content = AnyView(Panel())
                }
                let v = content.environmentObject(model)
                    .background(page == "menubar" ? Color.clear : Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, dark ? .dark : .light)
                    .environment(\.controlActiveState, .key)
                    .environment(\.forceHighContrast, args.contains("--contrast"))
                // Render through a real (offscreen) window so AppKit-backed controls
                // (switches, icon buttons) are drawn; ImageRenderer leaves placeholders.
                _ = NSApplication.shared
                let host = NSHostingView(rootView: v)
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let size = host.fittingSize
                let win = PreviewWindow(contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
                                   styleMask: .borderless, backing: .buffered, defer: false)
                win.appearance = host.appearance
                win.contentView = host
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                host.display()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
            }
            exit(0)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            Panel().environmentObject(m)
        } label: {
            FirstLaunch(m: m) { MenuBarLabel().environmentObject(m) }
        }
        .menuBarExtraStyle(.window)

        Window("ChargeSurf", id: "main") {
            MainWindow().environmentObject(m)
        }
        .defaultSize(width: 780, height: 660)
        .defaultLaunchBehavior(.suppressed)
        .handlesExternalEvents(matching: [])
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button(L("Settings…")) { NotificationCenter.default.post(name: .chargeSurfOpen, object: "settings") }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(before: .sidebar) {
                ForEach(Array(WindowSection.all.enumerated()), id: \.element.id) { i, s in
                    Button(s.title) { m.section = s.id }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                }
                Divider()
            }
        }

        Window(L("ChargeSurf Setup"), id: "onboarding") {
            OnboardingView().environmentObject(m)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(.suppressed)
        .handlesExternalEvents(matching: [])
    }
}

/// Lives in the menu bar item, which is always there: opens the setup guide the first time the
/// app runs, opens the main window when asked, and carries out chargesurf:// links.
struct FirstLaunch<Content: View>: View {
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Pref.onboardingDone) private var done = false
    let m: Model
    @ViewBuilder var content: Content

    func open(_ section: String?) {
        if let section { m.section = WindowSection.normalized(section) }
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    func run(_ url: URL) { if let page = m.handle(url: url) { open(page) } }

    var body: some View {
        content
        .onReceive(NotificationCenter.default.publisher(for: .chargeSurfOpen)) { open($0.object as? String) }
        .onReceive(NotificationCenter.default.publisher(for: .chargeSurfLink)) { n in if let u = n.object as? URL { run(u) } }
        .task {
            AppDelegate.ready = true
            AppDelegate.pendingLinks.forEach(run)
            AppDelegate.pendingLinks = []
        }
        .task {
            guard !done else { return }
            try? await Task.sleep(nanoseconds: 800_000_000)
            openWindow(id: "onboarding")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
