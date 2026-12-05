import AppKit
import Foundation
import IOKit
import IOKit.ps
import Observation
import ServiceManagement
import UserNotifications
import WidgetKit

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var snapshot: Snapshot = .empty
    var events: [PlugEvent] = []
    var power: PowerLive?
    var windowRequest = 0
    var launchAtLogin = SMAppService.mainApp.status == .enabled
    let bench = BenchModel()

    @ObservationIgnored private var watcher: HardwareWatcher?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var lastWrite = Date.distantPast
    @ObservationIgnored private var powerTimer: Timer?
    private let defaults = UserDefaults(suiteName: appGroupID) ?? .standard

    private init() {
        if let data = defaults.data(forKey: "events"), let e = try? JSONDecoder().decode([PlugEvent].self, from: data) {
            events = e
        }
        refresh(initial: true)
        watcher = HardwareWatcher { [weak self] in
            Task { @MainActor in self?.scheduleRefresh() }
        }
        // Sicherheitsnetz für Änderungen ohne IOKit-Meldung, etwa ein Kabel ohne E-Marker.
        let t = Timer(timeInterval: 10, repeats: true) { _ in
            Task { @MainActor in AppModel.shared.refresh() }
        }
        t.tolerance = 3
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in AppModel.shared.bench.reloadVolumes() }
            }
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in AppModel.shared.scheduleRefresh() }
        }
        bench.reloadVolumes()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // MARK: Geräte-Maxima, die Manuel selbst setzt

    @ObservationIgnored private lazy var overrides: [String: Int64] =
        (defaults.dictionary(forKey: "deviceMax") as? [String: NSNumber])?.mapValues(\.int64Value) ?? [:]

    func setOverride(_ key: String, bps: Int64?) {
        overrides[key] = bps
        defaults.set(overrides.mapValues { NSNumber(value: $0) }, forKey: "deviceMax")
        refresh()
    }

    // MARK: Aktualisieren

    func scheduleRefresh() {
        pending?.cancel()
        pending = Task {
            // Kurz warten: Kabel und Gerät melden sich nacheinander.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            refresh()
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            refresh()
        }
    }

    func refresh(initial: Bool = false) {
        let new = Scanner.scan(overrides: overrides)
        let old = snapshot
        if !initial { diff(old: old, new: new) }
        let changed = !new.sameContent(as: old)
        // Nur bei echter Änderung zuweisen, sonst zeichnet SwiftUI alles neu.
        if changed || initial { snapshot = new }
        // Bei Änderung sofort, sonst jede Minute als Lebenszeichen fürs Widget.
        if changed || initial || Date().timeIntervalSince(lastWrite) > 60 {
            SnapshotStore.write(new)
            lastWrite = Date()
        }
        if changed || initial {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func diff(old: Snapshot, new: Snapshot) {
        for p in new.ports {
            let before = old.ports.first { $0.id == p.id }
            let deviceNames = p.devices.map(\.name)
            if before?.connected == true && !p.connected {
                log(PlugEvent(date: .now, port: p.title, text: "Getrennt", rating: .idle))
            } else if before?.connected != true && p.connected {
                log(PlugEvent(date: .now, port: p.title, text: describe(p), rating: p.rating))
                notifyIfBad(p)
            } else if let before, before.rating != p.rating || before.devices.map(\.name) != deviceNames || before.cable != p.cable {
                log(PlugEvent(date: .now, port: p.title, text: describe(p), rating: p.rating))
                if before.rating != .bad { notifyIfBad(p) }
            }
        }
    }

    private func describe(_ p: PortInfo) -> String {
        if let d = p.mainDevice { return "\(d.name): \(p.headline)" }
        return p.headline
    }

    private func log(_ e: PlugEvent) {
        events.insert(e, at: 0)
        if events.count > 60 { events.removeLast(events.count - 60) }
        if let data = try? JSONEncoder().encode(events) { defaults.set(data, forKey: "events") }
    }

    func clearEvents() {
        events = []
        defaults.removeObject(forKey: "events")
    }

    private func notifyIfBad(_ p: PortInfo) {
        guard p.rating == .bad else { return }
        let c = UNMutableNotificationContent()
        c.title = "\(p.title): Kabel zu schlecht"
        c.body = [p.headline, p.reasons.first].compactMap { $0 }.joined(separator: ". ")
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    // MARK: Strom live, nur solange das Fenster offen ist

    func startPowerLive() {
        refreshPower()
        guard powerTimer == nil else { return }
        let t = Timer(timeInterval: 2, repeats: true) { _ in
            Task { @MainActor in AppModel.shared.refreshPower() }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        powerTimer = t
    }

    func stopPowerLive() {
        powerTimer?.invalidate()
        powerTimer = nil
    }

    private func refreshPower() {
        let new = Scanner.powerLive()
        if new != power { power = new }
    }

    // MARK: Anmeldeobjekt

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("USBCheck Anmeldeobjekt: \(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

/// Meldet sich, sobald USB-Geräte, Transporte oder Kabel auftauchen oder verschwinden.
final class HardwareWatcher {
    private let port: IONotificationPortRef
    private var iterators: [io_iterator_t] = []
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        port = IONotificationPortCreate(kIOMainPortDefault)
        IONotificationPortSetDispatchQueue(port, .main)
        // Netzteil an oder ab
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<HardwareWatcher>.fromOpaque(ctx).takeUnretainedValue().onChange()
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }
        let classes = ["IOUSBHostDevice", "IOPortTransportStateUSB2", "IOPortTransportStateUSB3",
                       "IOPortTransportStateCIO", "IOPortTransportStateDisplayPort",
                       "IOPortTransportComponentCCUSBPDSOPp", "IOPortTransportComponentCCUSBPDSOP"]
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { refcon, iterator in
            while true {
                let o = IOIteratorNext(iterator)
                if o == 0 { break }
                IOObjectRelease(o)
            }
            guard let refcon else { return }
            Unmanaged<HardwareWatcher>.fromOpaque(refcon).takeUnretainedValue().onChange()
        }
        for cls in classes {
            for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
                var it: io_iterator_t = 0
                let match = IOServiceMatching(cls)
                if IOServiceAddMatchingNotification(port, type, match, callback, refcon, &it) == KERN_SUCCESS {
                    while true {
                        let o = IOIteratorNext(it)
                        if o == 0 { break }
                        IOObjectRelease(o)
                    }
                    iterators.append(it)
                }
            }
        }
    }

    deinit {
        iterators.forEach { IOObjectRelease($0) }
        IONotificationPortDestroy(port)
    }
}
