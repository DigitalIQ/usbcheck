import AppKit
import SwiftUI

@main
struct USBCheckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("USBCheck", id: "main") {
            MainView()
                .environment(model)
        }
        .defaultSize(width: 980, height: 760)
        .windowToolbarStyle(.unifiedCompact)

        MenuBarExtra {
            MenuView()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Nach dem Anmelden still in der Menüleiste starten, sonst Fenster zeigen.
        if ProcessInfo.processInfo.systemUptime > 180 {
            Task { @MainActor in AppModel.shared.windowRequest += 1 }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in AppModel.shared.windowRequest += 1 }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in AppModel.shared.windowRequest += 1 }
        return true
    }
}

/// Symbol in der Menüleiste. Lebt immer und öffnet auf Wunsch das Fenster.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(nsImage: Self.icon(for: model.snapshot.summaryRating))
            .onChange(of: model.windowRequest) {
                openWindow(id: "main")
                NSApp.activate()
            }
            .accessibilityLabel("USBCheck: \(model.snapshot.summary)")
    }

    static func icon(for rating: Rating) -> NSImage {
        let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let base = NSImage(systemSymbolName: "cable.connector", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) ?? NSImage()
        let dot: NSColor? = switch rating {
        case .bad: .systemRed
        case .check: .systemOrange
        default: nil
        }
        guard let dot else {
            base.isTemplate = true
            return base
        }
        let size = NSSize(width: base.size.width + 4, height: max(base.size.height, 16))
        let img = NSImage(size: size, flipped: false) { rect in
            let tinted = base.copy() as! NSImage
            tinted.lockFocus()
            NSColor.labelColor.set()
            NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
            tinted.unlockFocus()
            tinted.draw(in: NSRect(x: 0, y: (rect.height - base.size.height) / 2, width: base.size.width, height: base.size.height))
            let d = NSRect(x: rect.width - 7, y: 0, width: 7, height: 7)
            dot.setFill()
            NSBezierPath(ovalIn: d).fill()
            return true
        }
        img.isTemplate = false
        return img
    }
}
