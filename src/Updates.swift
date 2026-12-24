import CryptoKit
import SwiftUI
import UserNotifications

// Tells the user when a newer ChargeSurf is out. This is the only thing in the app that uses the
// network, so it stays off until the user says yes. It then asks GitHub for the number of the latest
// release once a day. It sends no cookies, no identifier, and nothing about the Mac or the battery.
// Nothing is downloaded or installed until the user clicks Update Now (SelfUpdate below).

@MainActor final class Updates: ObservableObject {
    static let shared = Updates()
    enum Outcome { case none, checking, current, failed, updating, updateFailed, updated }

    /// nil until the user has answered.
    @Published private(set) var wanted: Bool?
    /// The newer version, if one is known.
    @Published private(set) var available: String?
    /// The version whose line in the panel was closed.
    @Published private(set) var hidden: String?
    @Published private(set) var outcome = Outcome.none
    let current: String
    private let store: UserDefaults

    nonisolated static let api = URL(string: "https://api.github.com/repos/mirakoz/ChargeSurf/releases/latest")!
    nonisolated static let day = 24 * 3600.0, retry = 3600.0

    init(store: UserDefaults = .standard,
         current: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") {
        self.store = store
        self.current = current
        guard !isPreview else { return }
        wanted = store.object(forKey: Pref.updateNotice) as? Bool
        hidden = store.string(forKey: Pref.updateHidden)
        if wanted == true, let v = store.string(forKey: Pref.updateAvailable), Updates.isNewer(v, than: current) { available = v }
        // The first start after Update Now: did the new version arrive?
        if let v = store.string(forKey: Pref.updateInstalling) {
            store.removeObject(forKey: Pref.updateInstalling)
            outcome = v == current ? .updated : .updateFailed
            if v == current { Notifier.shared.updated(v) }
            Task.detached { try? await Task.sleep(for: .seconds(30)); SelfUpdate.clean() }
        }
    }

    /// The version to point out in the menu bar and the panel.
    var shown: String? { available == hidden ? nil : available }

    // MARK: Pure parts

    /// "0.7.0" or "v0.7.0" as numbers; nil for anything else (a beta, an empty or odd tag).
    nonisolated static func parts(_ version: String) -> [Int]? {
        let v = version.hasPrefix("v") ? String(version.dropFirst()) : version
        let p = v.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(p.count), p.allSatisfy({ (1...5).contains($0.count) && $0.allSatisfy { ("0"..."9").contains($0) } }) else { return nil }
        return p.compactMap { Int($0) }
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        guard let x = parts(a), let y = parts(b) else { return false }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    /// The version in GitHub's answer; nil if it is not a finished release with a plain number.
    nonisolated static func version(in data: Data) -> String? {
        struct Release: Decodable { var tag_name: String, draft: Bool?, prerelease: Bool? }
        guard data.count < 1_000_000, let r = try? JSONDecoder().decode(Release.self, from: data),
              r.draft != true, r.prerelease != true, let p = parts(r.tag_name) else { return nil }
        return p.map(String.init).joined(separator: ".")
    }

    /// Once a day; an hour after a check that failed; at once if the clock was set back.
    nonisolated static func due(last: Double, failed: Bool, now: Double) -> Bool {
        last > now || now - last >= (failed ? retry : day)
    }

    /// Built here from the number, so nothing in the answer decides which page opens.
    nonisolated static func page(_ version: String) -> URL {
        URL(string: "https://github.com/mirakoz/ChargeSurf/releases/tag/v\(version)")!
    }

    nonisolated static func latest(from url: URL = api) async -> String? { await get(url).flatMap(version(in:)) }

    /// A plain request without cookies, cache or stored passwords.
    nonisolated static func get(_ url: URL, seconds: Double = 30) async -> Data? {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil; c.urlCache = nil; c.urlCredentialStorage = nil
        c.timeoutIntervalForRequest = 15; c.timeoutIntervalForResource = seconds
        // GitHub wants a user agent. The usual ones would name the macOS version and the language.
        c.httpAdditionalHeaders = ["User-Agent": "ChargeSurf", "Accept": "application/vnd.github+json", "Accept-Language": "en"]
        let session = URLSession(configuration: c)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, answer) = try? await session.data(from: url), (answer as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Homebrew has its own way to update. Its folder is a good enough sign.
    nonisolated static var usesHomebrew: Bool {
        if isPreview { return CommandLine.arguments.contains("--brew") }
        return FileManager.default.fileExists(atPath: "/opt/homebrew/opt/chargesurf")
    }

    // MARK: Checking

    func answer(_ yes: Bool) {
        wanted = yes
        store.set(yes, forKey: Pref.updateNotice)
        outcome = .none
        if yes { Notifier.shared.setUp(); check() }
        else { available = nil; store.removeObject(forKey: Pref.updateAvailable) }
    }

    /// Called with every refresh of the app; does nothing most of the time.
    func tick() {
        guard wanted == true, outcome != .checking, outcome != .updating,
              Updates.due(last: store.double(forKey: Pref.updateChecked), failed: store.bool(forKey: Pref.updateFailed),
                          now: Date().timeIntervalSince1970) else { return }
        check()
    }

    func check() {
        guard wanted == true, outcome != .checking, outcome != .updating else { return }
        outcome = .checking
        Task { finish(await Updates.latest()) }
    }

    func finish(_ found: String?) {
        // Turned off while the answer was on its way.
        guard wanted == true else { outcome = .none; return }
        store.set(Date().timeIntervalSince1970, forKey: Pref.updateChecked)
        store.set(found == nil, forKey: Pref.updateFailed)
        guard let found else { outcome = .failed; return }
        guard Updates.isNewer(found, than: current) else {
            available = nil; store.removeObject(forKey: Pref.updateAvailable)
            outcome = .current
            return
        }
        available = found; store.set(found, forKey: Pref.updateAvailable)
        outcome = .none
        // One notification for each version.
        if store.string(forKey: Pref.updateNotified) != found {
            store.set(found, forKey: Pref.updateNotified)
            Notifier.shared.newVersion(found)
        }
    }

    /// Update Now. With Homebrew, Terminal opens with its commands; otherwise ChargeSurf replaces itself.
    func update() {
        guard let v = available, outcome != .updating else { return }
        if Updates.usesHomebrew {
            if !SelfUpdate.openHomebrew() { outcome = .updateFailed }
            return
        }
        outcome = .updating
        Task {
            guard let folder = await SelfUpdate.prepare(v) else { outcome = .updateFailed; return }
            store.set(v, forKey: Pref.updateInstalling)
            guard SelfUpdate.install(folder) else { stopped(); return }
            // The installer quits this copy within seconds. Still here: it did not work.
            try? await Task.sleep(for: .seconds(60))
            stopped()
        }
    }

    private func stopped() { store.removeObject(forKey: Pref.updateInstalling); outcome = .updateFailed }

    func hide() { hidden = available; store.set(available, forKey: Pref.updateHidden) }

    /// Sample states for --preview: --update ask|new|current|failed|updating|updatefailed
    func demo(_ name: String) {
        wanted = name == "ask" ? nil : true
        available = ["new", "updating", "updatefailed"].contains(name) ? "0.8.0" : nil
        outcome = name == "current" ? .current : name == "failed" ? .failed : name == "updating" ? .updating : name == "updatefailed" ? .updateFailed : .none
    }
}

/// Downloads a release, checks it and puts it in place of this copy.
///
/// The download must carry a signature made with the developer's key. That key is on the developer's
/// Mac, not on GitHub, so a changed file is refused even if it sits on the release page.
enum SelfUpdate {
    static let publicKey = "MUx1Wf9zXTZHgLSLP6bgDOVPAw0XgfFBR/1W5cJ56N0="
    static let downloads = "https://github.com/mirakoz/ChargeSurf/releases/download"
    static let appID = "io.github.mirakoz.ChargeSurf"

    static var folder: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ChargeSurf-update") }
    static func clean() { try? FileManager.default.removeItem(at: folder) }

    static func signed(_ data: Data, signature: Data, key: String = publicKey) -> Bool {
        guard let k = Data(base64Encoded: key), let p = try? Curve25519.Signing.PublicKey(rawRepresentation: k),
              let text = String(data: signature, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let s = Data(base64Encoded: text) else { return false }
        return p.isValidSignature(s, for: data)
    }

    /// The unpacked, checked release; nil if anything about it is not as expected.
    static func prepare(_ version: String, from base: String = downloads) async -> URL? {
        guard Updates.parts(version) != nil, let zip = URL(string: "\(base)/v\(version)/ChargeSurf-\(version).zip"),
              let sig = URL(string: zip.absoluteString + ".sig"),
              let signature = await Updates.get(sig), signature.count < 1000,
              let data = await Updates.get(zip, seconds: 300), data.count < 100_000_000,
              signed(data, signature: signature) else { return nil }
        clean()
        let file = folder.appendingPathComponent("download.zip"), out = folder.appendingPathComponent("ChargeSurf-\(version)")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: file)
        } catch { return nil }
        let app = out.appendingPathComponent("build/ChargeSurf.app")
        // The version inside must be the one asked for, so an older signed release can't pose as a new one.
        guard await run("/usr/bin/ditto", ["-x", "-k", file.path, folder.path]),
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == appID, info["CFBundleShortVersionString"] as? String == version,
              FileManager.default.isExecutableFile(atPath: out.appendingPathComponent("install-app.sh").path),
              await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) else { clean(); return nil }
        return out
    }

    private static func run(_ tool: String, _ arguments: [String]) async -> Bool {
        await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: tool); p.arguments = arguments
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { c.resume(returning: false); return }
                p.waitUntilExit()
                c.resume(returning: p.terminationStatus == 0)
            }
        }
    }

    /// Keeps a copy of the app, runs the release's own install-app.sh, and puts the copy back if that fails.
    private static let script = """
    #!/bin/bash
    app="$1"; new="$2"; old="$(dirname "$new")/previous.app"
    exec >"$(dirname "$new")/update.log" 2>&1
    /usr/bin/ditto "$app" "$old" || exit 1
    cd "$new" && ./install-app.sh && exit 0
    echo "failed, putting the previous version back"
    rm -rf "$app"; /usr/bin/ditto "$old" "$app"
    launchctl bootstrap "gui/$(id -u)" ~/Library/LaunchAgents/io.github.mirakoz.chargesurf.ui.plist || open "$app"
    """

    /// Starts the installer in a session of its own, so that it outlives this copy of the app.
    static func install(_ release: URL) -> Bool {
        let app = Bundle.main.bundlePath, files = FileManager.default
        guard ["/Applications/ChargeSurf.app", NSHomeDirectory() + "/Applications/ChargeSurf.app"].contains(app),
              files.isDeletableFile(atPath: app), files.isWritableFile(atPath: app) else { return false }
        let helper = folder.appendingPathComponent("update.sh")
        guard (try? script.write(to: helper, atomically: true, encoding: .utf8)) != nil else { return false }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
        // Written out step by step: the Swift 6.2 compiler gives up on this as one expression.
        let words: [String] = ["/bin/bash", helper.path, app, release.path]
        var arguments: [UnsafeMutablePointer<CChar>?] = []
        for word in words { arguments.append(strdup(word)) }
        arguments.append(nil)
        defer { for argument in arguments { free(argument) } }
        var pid: pid_t = 0
        return posix_spawn(&pid, "/bin/bash", nil, &attributes, &arguments, environ) == 0
    }

    /// Homebrew builds from source and asks for the password itself, in a Terminal window the user can follow.
    @MainActor static func openHomebrew() -> Bool {
        let file = folder.appendingPathComponent("Update ChargeSurf.command")
        let text = """
        #!/bin/bash
        export PATH="/opt/homebrew/bin:$PATH"
        echo "Updating ChargeSurf with Homebrew: brew update, brew upgrade chargesurf, chargesurf-setup"
        brew update && brew upgrade chargesurf && chargesurf-setup
        """
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        } catch { return false }
        return NSWorkspace.shared.open(file)
    }
}

/// Update Now and the page of the version.
struct UpdateButtons: View {
    let version: String
    @ObservedObject var updates = Updates.shared
    var body: some View {
        if updates.outcome == .updating {
            ProgressView().controlSize(.small)
            Text(L("Updating…")).font(.callout).foregroundStyle(.secondary)
        } else {
            Button(Updates.usesHomebrew ? L("Update in Terminal") : L("Update Now")) { updates.update() }.buttonStyle(.borderedProminent)
            Button(L("What's New")) { NSWorkspace.shared.open(Updates.page(version)) }
        }
    }
}

/// The sign of a new version in the menu bar, next to whatever the user shows there.
@MainActor func withUpdateSign(_ image: NSImage) -> NSImage { joinedLabel(image, updateSign(), gap: 3) }

func updateSign() -> NSImage {
    let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white, NSColor(Color.orbit)]))
    let img = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) ?? NSImage()
    img.isTemplate = false
    return img
}

/// In the panel: the question, once, and later the line about a new version.
struct UpdateNotice: View {
    @ObservedObject var updates = Updates.shared
    @AppStorage(Pref.onboardingDone) private var setUp = false

    var body: some View {
        if let v = updates.shown {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.orbit)
                    Text(L("ChargeSurf %@ is available", v)).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Button { updates.hide() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).controlSize(.small)
                        .help(L("Hide")).accessibilityLabel(L("Hide"))
                }
                if updates.outcome == .updateFailed { UpdateTrouble() }
                HStack(spacing: 8) { UpdateButtons(version: v) }.controlSize(.small)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).card(.orbit, 0.12)
        } else if updates.wanted == nil, isPreview ? CommandLine.arguments.contains("--update") : setUp {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Tell you about new versions?")).font(.callout.weight(.medium))
                Text(L("ChargeSurf would ask GitHub for the latest version number once a day. It sends nothing about you or your battery."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(L("Yes, Tell Me")) { updates.answer(true) }.buttonStyle(.borderedProminent)
                    Button(L("No Thanks")) { updates.answer(false) }
                }
                .controlSize(.small)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).card()
        }
    }
}

struct UpdateTrouble: View {
    var body: some View {
        Text(L("The update didn't work. ChargeSurf is unchanged. You can update by hand from the What's New page."))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// In Settings > General.
struct UpdateSettings: View {
    @ObservedObject var updates = Updates.shared

    private var state: String {
        if let v = updates.available { return L("ChargeSurf %@ is available", v) }
        switch updates.outcome {
        case .checking: return L("Checking…")
        case .current: return L("You have the latest version.")
        case .failed: return L("Couldn't reach GitHub. ChargeSurf will try again later.")
        case .none, .updating, .updateFailed, .updated: return L("Version %@", updates.current)
        }
    }

    var body: some View {
        Section {
            Toggle(L("Tell me about new versions"), isOn: Binding(get: { updates.wanted == true }, set: { updates.answer($0) }))
                .toggleStyle(FormSwitch())
            LabeledContent {
                HStack(spacing: 8) {
                    if let v = updates.available { UpdateButtons(version: v) }
                    else if updates.wanted == true { Button(L("Check Now")) { updates.check() }.disabled(updates.outcome == .checking) }
                }
            } label: { Text(state) }
            if updates.available != nil, updates.outcome == .updateFailed { UpdateTrouble() }
        } footer: {
            Text(L("Asks GitHub for the latest version number once a day. As with any website, GitHub sees your IP address. Nothing about your Mac or battery is sent, and nothing is installed on its own."))
        }
    }
}
