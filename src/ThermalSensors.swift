// Reads the temperature sensors and the fans from the SMC. Reading needs no privileges, and
// nothing here writes: macOS keeps controlling the fans.

import Foundation

final class ThermalSensors: @unchecked Sendable {       // everything below runs on `queue`
    private let queue = DispatchQueue(label: "io.github.mirakoz.ChargeSurf.thermal", qos: .utility)
    private var open = false, listed = false
    private var chip: [String] = [], battery: [String] = [], ssd: [String] = []
    private var range: ClosedRange<Double>?
    private var fans: [String]?               // speed keys; empty on a Mac without a fan, nil until that is known

    /// `fans` is nil when the Mac didn't say. `range`: the speeds ChargeSurf can set, nil when it can't;
    /// the service only controls fans that need no unlock step (fan.c).
    struct Result { var reading: ThermalReading, fans: Int?, range: ClosedRange<Double>? }

    func read(_ done: @escaping @Sendable @MainActor (Result) -> Void) {
        queue.async { [self] in
            let r = readNow()
            Task { @MainActor in done(r) }
        }
    }

    func readNow() -> Result {
        prepare()
        var r = ThermalReading()
        r.chip = hottest(chip); r.battery = hottest(battery); r.ssd = hottest(ssd)
        if let fans, !fans.isEmpty { r.fan = fans.compactMap(value).filter { (0...20_000).contains($0) }.max() }
        switch ProcessInfo.processInfo.thermalState {
        case .fair: r.level = 1
        case .serious: r.level = 2
        case .critical: r.level = 3
        default: r.level = 0
        }
        return Result(reading: r, fans: fans?.count, range: range)
    }

    /// Finds this Mac's sensors once; their names differ between chips. CPU and GPU sensors are
    /// Tp, Te, Tg and Tf on Apple Silicon (TfC is something else), batteries TB0T to TB2T, SSD TH0.
    private func prepare() {
        if !open { open = smc_open() == 0 }
        guard open else { return }
        if !listed {
            let n = smc_key_count()
            guard n > 0 else { return }
            listed = true
            var buffer = [CChar](repeating: 0, count: 5)
            for i in 0..<n where smc_key_at(i, &buffer) == 0 {
                let k = String(cString: buffer)
                guard k.hasPrefix("T"), value(k) != nil else { continue }
                if ["Tp", "Te", "Tg"].contains(k.prefix(2)) || (k.hasPrefix("Tf") && !k.hasPrefix("TfC")) { chip.append(k) }
                else if ["TB0T", "TB1T", "TB2T"].contains(k) { battery.append(k) }
                else if k.hasPrefix("TH0") { ssd.append(k) }
            }
        }
        // A fan is only there if the Mac counts it and gives it a top speed. Not being able to
        // read the count is not the same as having none: ask again next time.
        if fans == nil {
            var v = SMCVal()
            let r = smc_read("FNum", &v)
            guard r == SMC_NO_KEY || (r == 0 && v.size == 1) else { return }
            fans = (0..<(r == 0 ? min(Int(v.bytes.0), 10) : 0)).filter { (value("F\($0)Mx") ?? 0) > 0 }.map { "F\($0)Ac" }
            var x = SMCVal()
            let numbers = fans!.map { String($0.dropFirst().prefix(1)) }
            if !numbers.isEmpty, smc_read("Ftst", &x) == SMC_NO_KEY, numbers.allSatisfy({ smc_read("F\($0)md", &x) == 0 }) {
                let low = numbers.compactMap { value("F\($0)Mn") }.min() ?? 0, high = numbers.compactMap { value("F\($0)Mx") }.max() ?? 0
                if low > 300, high > low, high < 15_000 { range = low...high }
            }
        }
    }

    private func value(_ key: String) -> Double? {
        var f: Float = 0
        return smc_float(key, &f) == 0 && f.isFinite ? Double(f) : nil
    }

    /// Sensors that are switched off read 0 or less; anything from 130 °C is not a temperature.
    private func hottest(_ keys: [String]) -> Double? { keys.compactMap(value).filter { $0 > 1 && $0 < 130 }.max() }
}
