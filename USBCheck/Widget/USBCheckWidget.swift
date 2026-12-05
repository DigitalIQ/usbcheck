import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: Snapshot?

    /// Kein Lebenszeichen seit 10 Minuten heißt: die App läuft nicht.
    var stale: Bool { (snapshot?.date ?? .distantPast) < date.addingTimeInterval(-10 * 60) }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snapshot: .preview) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snapshot: context.isPreview ? .preview : (SnapshotStore.read() ?? .preview)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = Entry(date: .now, snapshot: SnapshotStore.read())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(5 * 60))))
    }
}

struct WidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        Group {
            if let s = entry.snapshot, !entry.stale {
                switch family {
                case .systemSmall: small(s)
                default: medium(s)
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "cable.connector").font(.title2).foregroundStyle(.secondary)
                    Text("USBCheck öffnen").font(.caption.weight(.semibold))
                    Text("USBCheck läuft gerade nicht.").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "usbcheck://open"))
    }

    private func small(_ s: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: s.summaryRating.symbol)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(s.summaryRating.color)
                Spacer()
                Text("USB")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            Text(s.summary)
                .font(.headline)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            ForEach(s.ports.filter { $0.connected }.prefix(3)) { p in
                HStack(spacing: 5) {
                    Image(systemName: p.rating.symbol)
                        .font(.caption2)
                        .foregroundStyle(p.rating.color)
                    Text(p.isMagSafe ? "MagSafe" : "Port \(p.number)")
                        .font(.caption2.weight(.semibold))
                    Spacer(minLength: 2)
                    Text(p.isMagSafe ? (s.chargerWatts.map { "\($0) W" } ?? "") : formatBps(p.linkBps))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func medium(_ s: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: s.summaryRating.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(s.summaryRating.color)
                Text(s.summary).font(.headline)
                Spacer()
                Text(s.date, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ForEach(s.ports.prefix(3)) { p in
                HStack(spacing: 8) {
                    Image(systemName: p.isMagSafe ? "bolt.fill" : (p.mainDevice?.symbol ?? "cable.connector"))
                        .font(.caption)
                        .frame(width: 16)
                        .foregroundStyle(p.connected ? Color.primary : Color.secondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(p.mainDevice?.name ?? p.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text(p.headline)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    StatusPill(rating: p.rating, label: p.connected && p.rating == .idle ? "Kein Gerät" : nil)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct USBCheckWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "USBCheckWidget", provider: Provider()) { entry in
            WidgetView(entry: entry)
        }
        .configurationDisplayName("USBCheck")
        .description("Zeigt, ob Kabel und Geräte an deinen USB-C-Ports zusammenpassen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct USBCheckWidgets: WidgetBundle {
    var body: some Widget { USBCheckWidget() }
}

extension Snapshot {
    static let preview = Snapshot(date: .now, chargerWatts: 45, chargerOnMagSafe: true, ports: [
        PortInfo(id: "m", number: 1, kind: "MagSafe 3", connected: true, portMaxBps: 0, supportsThunderbolt: false,
                 cable: nil, devices: [], transports: [], rating: .ok, headline: "Lädt mit 45-W-Netzteil"),
        PortInfo(id: "1", number: 1, kind: "USB-C", connected: true, portMaxBps: 40 * kGbps, supportsThunderbolt: true,
                 cable: nil, devices: [DeviceInfo(id: "d", name: "Externe SSD", vendor: "", vendorID: 0, productID: 0, bcdUSB: 0x320,
                                                  linkBps: 10 * kGbps, maxBps: 10 * kGbps, maxSource: nil, isHub: false, serial: nil)],
                 transports: [], rating: .ok, headline: "Läuft mit 10 Gb/s", linkBps: 10 * kGbps),
        PortInfo(id: "2", number: 2, kind: "USB-C", connected: false, portMaxBps: 40 * kGbps, supportsThunderbolt: true,
                 cable: nil, devices: [], transports: [], rating: .idle, headline: "Frei"),
    ])
}
