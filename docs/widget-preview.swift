// Renders the widget's small and medium sizes to PNG for the README (see docs/make-images.sh).
// Compiled with src/Shared.swift and a copy of src/ChargeSurfWidget.swift without its @main.
// usage: widget-preview <out dir> [--dark]
import AppKit
import SwiftUI

@MainActor func render<V: View>(_ v: V, _ size: CGSize, dark: Bool, _ path: String) {
    let host = NSHostingView(rootView: v.frame(width: size.width, height: size.height)
        .environment(\.colorScheme, dark ? .dark : .light))
    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let win = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: size.width, height: size.height),
                       styleMask: .borderless, backing: .buffered, defer: false)
    win.contentView = host
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    host.display()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

/// The widget as macOS draws it: rounded, with its background and the system's 16 pt margins.
struct Tile<C: View>: View {
    let color: Color
    @ViewBuilder var content: C
    var body: some View {
        content.padding(16).background(SeaBackground(color: color))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

@main struct WidgetPreview {
    static func main() {
        let args = CommandLine.arguments
        let out = args.count > 1 ? args[1] : "."
        let dark = args.contains("--dark"), theme = dark ? "dark" : "light"
        _ = NSApplication.shared
        MainActor.assumeIsolated {
            let e = BatteryEntry.sample
            render(Tile(color: e.color) { SmallView(e: e) }, CGSize(width: 170, height: 170), dark: dark, "\(out)/widget-small-\(theme).png")
            render(Tile(color: e.color) { MediumView(e: e) }, CGSize(width: 364, height: 170), dark: dark, "\(out)/widget-medium-\(theme).png")
        }
    }
}
