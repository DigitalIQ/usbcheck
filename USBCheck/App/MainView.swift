import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Hero(snapshot: model.snapshot)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 16, alignment: .top)], spacing: 16) {
                    ForEach(model.snapshot.ports) { port in
                        PortCard(port: port)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], spacing: 16) {
                    PowerPanel()
                    BenchPanel()
                    EventsPanel()
                }
                Legend()
            }
            .padding(24)
            .frame(maxWidth: 1200)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 520, minHeight: 520)
        .navigationTitle("USBCheck")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.refresh()
                } label: {
                    Label("Neu prüfen", systemImage: "arrow.clockwise")
                }
                .help("Neu prüfen (passiert sonst automatisch)")
            }
        }
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            model.startPowerLive()
        }
        .onDisappear {
            NSApp.setActivationPolicy(.accessory)
            model.stopPowerLive()
        }
    }
}

// MARK: Kopf

struct Hero: View {
    let snapshot: Snapshot

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            ZStack {
                Circle().fill(snapshot.summaryRating.color.opacity(0.14))
                Image(systemName: snapshot.summaryRating.symbol)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(snapshot.summaryRating.color)
            }
            .frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(snapshot.summary)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                HStack(spacing: 14) {
                    Label("Live, prüft bei jedem Einstecken", systemImage: "dot.radiowaves.left.and.right")
                    if let w = snapshot.chargerWatts {
                        Label("Netzteil \(w) W\(snapshot.chargerOnMagSafe ? " an MagSafe" : "")", systemImage: "bolt.fill")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            }
            Spacer()
        }
    }
}

// MARK: Port-Karte

struct PortCard: View {
    @Environment(AppModel.self) private var model
    let port: PortInfo
    @State private var showDetails = false
    @State private var detailsHover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(port.title)
                        .font(.title3.weight(.semibold))
                    Text(portSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusPill(rating: port.rating, label: port.connected && port.rating == .idle ? "Kein Gerät" : nil)
            }

            Text(port.headline)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(port.connected ? Color.primary : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if showsChain {
                ChainView(port: port)
                SpeedScale(port: port)
            }

            if let lanes = port.lanes {
                LaneStrip(port: port, lanes: lanes)
            }

            if !port.reasons.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(port.reasons, id: \.self) { r in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Circle().fill(port.rating.color).frame(width: 5, height: 5)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                            Text(r)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if port.connected && !port.isMagSafe {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(.snappy) { showDetails.toggle() }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .rotationEffect(.degrees(showDetails ? 90 : 0))
                                .foregroundStyle(.secondary)
                            Text("Details zu Kabel und Gerät")
                                .font(.body.weight(.semibold))
                            Spacer()
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 10)
                        .contentShape(Rectangle())
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(detailsHover ? 0.07 : 0.035))
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { detailsHover = $0 }
                    .accessibilityLabel(showDetails ? "Details ausblenden" : "Details zu Kabel und Gerät zeigen")
                    if showDetails {
                        details
                            .padding(.top, 12)
                            .padding(.horizontal, 4)
                            .transition(.opacity)
                    }
                }
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(port.rating == .bad ? Color.red.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: port.rating == .bad ? 1.5 : 1)
        )
        .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
        .animation(.snappy, value: port)
    }

    private var showsChain: Bool {
        port.connected && !port.isMagSafe && (port.mainDevice != nil || port.linkBps != nil)
    }

    private var portSubtitle: String {
        if port.isMagSafe { return "Nur Laden" }
        return port.supportsThunderbolt ? "Thunderbolt / USB4 · bis \(formatBps(port.portMaxBps))" : "USB · bis \(formatBps(port.portMaxBps))"
    }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let c = port.cable {
                DetailSection(title: "Kabel", symbol: "cable.connector.horizontal") {
                    if c.hasEmarker {
                        DetailRow("Typ", c.kind)
                        DetailRow("Daten", c.speedName.map { "\($0) (\(formatBps(c.speedBps)))" } ?? "unbekannt")
                        DetailRow("Strom", c.watts.map { "\(c.amps ?? 3) A, bis \($0) W\(c.epr ? " (EPR)" : "")" } ?? "unbekannt")
                        DetailRow("Länge", [c.length, c.latency.map { "Laufzeit \($0)" }].compactMap { $0 }.joined(separator: " · ").ifEmpty("unbekannt"))
                        if let v = c.maxVolts { DetailRow("Spannung", "bis \(v) V") }
                        DetailRow("Hersteller", cableVendor(c))
                        if let pid = c.productID { DetailRow("Produkt", String(format: "0x%04X", pid) + (c.bcdDevice.map { String(format: " · Rev. %X.%02X", $0 >> 8, $0 & 0xFF) } ?? ""), mono: true) }
                        if let hw = c.hwVersion, let fw = c.fwVersion { DetailRow("Version", "Hardware \(hw) · Firmware \(fw)") }
                        if let tb = c.thunderboltMode { DetailRow("Thunderbolt", tb ? "Modus wird unterstützt" : "nein") }
                        if let x = c.certID { DetailRow("USB-IF-Test", "Zertifikat-Nr. \(x)") } else { DetailRow("USB-IF-Test", "keine Nummer") }
                        if let pl = c.plug { DetailRow("Stecker", pl) }
                        DetailRow("E-Marker roh", c.rawVDOs.joined(separator: " "), mono: true)
                    } else {
                        Text("Kein E-Marker im Stecker. Das sind meist billige Kabel, USB-2-Kabel oder Kabel mit USB-A. Strom höchstens 3 A, also 60 W. Das Datentempo meldet das Kabel nicht.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            ForEach(port.devices) { d in
                DetailSection(title: d.isHub ? "Hub" : "Gerät", symbol: d.symbol) {
                    DetailRow("Name", [d.vendor, d.name].filter { !$0.isEmpty }.joined(separator: " "))
                    DetailRow("Läuft mit", "\(formatBps(d.linkBps)) · \(generationName(d.linkBps))")
                    DetailRow("Kann", d.maxBps.map { "\(formatBps($0)) · \(d.maxSource ?? "")" } ?? "unbekannt")
                    DetailRow("Kennung", String(format: "%04X:%04X · USB %X.%02X", d.vendorID, d.productID, d.bcdUSB >> 8, d.bcdUSB & 0xFF), mono: true)
                    if !d.isHub {
                        HStack {
                            Text("Gerät kann")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(width: 110, alignment: .leading)
                            Menu(d.maxSource == "von dir festgelegt" ? formatBps(d.maxBps) : "ändern") {
                                ForEach([480 * kMbps, 5 * kGbps, 10 * kGbps, 20 * kGbps, 40 * kGbps], id: \.self) { b in
                                    Button("\(formatBps(b)) · \(generationName(b))") { model.setOverride(d.key, bps: b) }
                                }
                                Divider()
                                Button("Automatisch erkennen") { model.setOverride(d.key, bps: nil) }
                            }
                            .fixedSize()
                        }
                    }
                }
            }
            if !port.transports.isEmpty {
                DetailSection(title: "Aktive Leitungen", symbol: "point.topleft.down.to.point.bottomright.curvepath") {
                    ForEach(port.transports, id: \.type) { t in
                        DetailRow(t.type, t.rate ?? "aktiv")
                    }
                }
            }
        }
    }
}

private func cableVendor(_ c: CableInfo) -> String {
    let id = c.vendorID.map { String(format: "0x%04X", $0) } ?? "?"
    if let n = c.vendorName { return "\(n) (\(id))" }
    return "ID \(id)"
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

struct DetailSection<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.callout.weight(.semibold))
            content
        }
    }
}

struct DetailRow: View {
    let label: String
    let value: String
    var mono = false

    init(_ label: String, _ value: String, mono: Bool = false) {
        self.label = label
        self.value = value
        self.mono = mono
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .font(mono ? .callout.monospaced() : .callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.callout)
    }
}

// MARK: Tempo-Test

struct BenchPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let bench = model.bench
        Panel(title: "Tempo-Test", symbol: "speedometer") {
            if bench.volumes.isEmpty {
                Text("Kein externes Laufwerk angeschlossen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(bench.volumes) { v in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "externaldrive.fill").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(v.name).font(.callout.weight(.semibold))
                            Text("\(v.format) · \(ByteCountFormatter.string(fromByteCount: v.free, countStyle: .file)) frei")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if bench.running == v.url {
                            ProgressView(value: bench.progress) {
                                Text(bench.phase).font(.caption)
                            }
                            .frame(width: 120)
                        } else {
                            Button("Testen") { bench.run(v) }
                                .disabled(bench.running != nil)
                        }
                    }
                    if let r = bench.results[v.url] {
                        BenchResultView(result: r)
                    }
                }
                .padding(.vertical, 4)
            }
            if let e = bench.error {
                Text(e).font(.caption).foregroundStyle(.red)
            }
            Text("Schreibt 1 GB Testdatei ohne Cache und löscht sie danach.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}

struct BenchResultView: View {
    let result: BenchResult

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            bar("Schreiben", result.writeMBs)
            bar("Lesen", result.readMBs)
            HStack(spacing: 6) {
                StatusPill(rating: result.rating, compact: true)
                Text("Passt zu \(result.matches)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func bar(_ label: String, _ v: Double) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.12))
                    Capsule().fill(result.rating.color.gradient)
                        .frame(width: max(6, g.size.width * min(1, log10(max(v, 1)) / log10(4000))))
                }
            }
            .frame(height: 8)
            Text("\(Int(v)) MB/s")
                .font(.caption.monospacedDigit().weight(.semibold))
                .frame(width: 80, alignment: .trailing)
        }
    }
}

// MARK: Verlauf

struct EventsPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Panel(title: "Verlauf", symbol: "clock.arrow.circlepath", trailing: {
            if !model.events.isEmpty {
                Button("Leeren") { model.clearEvents() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }) {
            if model.events.isEmpty {
                Text("Steck ein Kabel ein. Jede Änderung erscheint hier.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.events.prefix(12)) { e in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(e.date.formatted(date: .omitted, time: .shortened))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(width: 42, alignment: .leading)
                    Image(systemName: e.rating.symbol)
                        .font(.caption)
                        .foregroundStyle(e.rating.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(e.port).font(.caption.weight(.semibold))
                        Text(e.text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
        }
    }
}

struct Panel<Content: View, Trailing: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(title: String, symbol: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: symbol)
                    .font(.headline)
                Spacer()
                trailing
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }
}

struct Legend: View {
    var body: some View {
        HStack(spacing: 16) {
            ForEach([Rating.bad, .ok, .overkill, .check], id: \.self) { r in
                HStack(spacing: 5) {
                    StatusPill(rating: r, compact: true)
                    Text(legendText(r)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private func legendText(_ r: Rating) -> String {
        switch r {
        case .bad: "Kabel oder Adapter bremst"
        case .ok: "Volles Tempo"
        case .overkill: "Kabel ist besser als nötig"
        case .check: "Gerät unbekannt, selbst prüfen"
        case .idle: ""
        }
    }
}
