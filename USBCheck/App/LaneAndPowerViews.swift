import SwiftUI

// MARK: Adern im Stecker

/// Zeigt, welche Leitungen im USB-C-Stecker gerade arbeiten.
struct LaneStrip: View {
    let port: PortInfo
    let lanes: LaneInfo

    private struct Lane: Identifiable {
        let id: String
        let name: String
        let detail: String
        let on: Bool
        let help: String
    }

    private var fastName: String {
        if lanes.uses("CIO") { return "USB4/TB" }
        if lanes.uses("DisplayPort") && !lanes.uses("USB3") { return "Display" }
        if lanes.uses("USB3") { return "USB 3" }
        return "aktiv"
    }

    /// Die Pin-Belegung ist nur die Schaltung im Mac. Daten fließen erst mit aktivem schnellen Transport.
    private var fastActive: Bool { lanes.uses("USB3") || lanes.uses("CIO") || lanes.uses("DisplayPort") }

    private var items: [Lane] {
        let pair1 = fastActive && (lanes.pin("tx1") || lanes.pin("rx1"))
        let pair2 = fastActive && (lanes.pin("tx2") || lanes.pin("rx2"))
        let sbu = (lanes.uses("CIO") || lanes.uses("DisplayPort")) && (lanes.pin("sbu1") || lanes.pin("sbu2"))
        let hasDevice = !port.devices.isEmpty
        return [
            Lane(id: "vbus", name: "Strom", detail: lanes.powerIn ? "lädt Mac" : (hasDevice ? "versorgt" : "bereit"),
                 on: lanes.powerIn || hasDevice, help: "VBUS: die Stromader. Sie lädt den Mac oder versorgt das Gerät."),
            Lane(id: "cc", name: "CC", detail: lanes.uses("CC") ? "spricht" : "still",
                 on: lanes.uses("CC"), help: "CC: Steuerader. Mac und Gegenseite handeln hier Strom und Modus aus."),
            Lane(id: "emk", name: "E-Marker", detail: port.cable?.hasEmarker == true ? "antwortet" : "keiner",
                 on: port.cable?.hasEmarker == true, help: "Der Chip im Kabelstecker. Er meldet Tempo, Watt und Länge."),
            Lane(id: "usb2", name: "USB 2", detail: lanes.uses("USB2") ? "aktiv" : "frei",
                 on: lanes.uses("USB2"), help: "D+ und D−: die langsame USB-2-Ader mit 480 Mb/s."),
            Lane(id: "p1", name: "Paar 1", detail: pair1 ? fastName : "frei",
                 on: pair1, help: "TX1 und RX1: erstes schnelles Adernpaar."),
            Lane(id: "p2", name: "Paar 2", detail: pair2 ? fastName : "frei",
                 on: pair2, help: "TX2 und RX2: zweites schnelles Adernpaar."),
            Lane(id: "sbu", name: "SBU", detail: sbu ? "aktiv" : "frei",
                 on: sbu, help: "SBU: Zusatzadern für Display und Thunderbolt."),
        ]
    }

    /// Schnelles Gerät, aber keine schnelle Ader arbeitet.
    private var fastLanesMissing: Bool {
        let pairs = fastActive
        let canFast = (port.mainDevice?.maxBps ?? 0) >= 5 * kGbps
        return !pairs && lanes.uses("USB2") && canFast
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(items) { l in
                    VStack(spacing: 3) {
                        Capsule()
                            .fill(l.on ? Color.green.gradient : Color.secondary.opacity(0.18).gradient)
                            .frame(height: 6)
                        Text(l.name)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(l.on ? Color.primary : Color.secondary)
                        Text(l.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .help(l.help)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(l.name): \(l.detail)")
                }
            }
            HStack(spacing: 12) {
                if let o = lanes.orientation {
                    Label(o == 2 ? "gedreht gesteckt" : "normal gesteckt", systemImage: "arrow.triangle.2.circlepath")
                }
                if let n = lanes.plugEvents {
                    Label("\(n)× gesteckt", systemImage: "number")
                }
                if lanes.optical == true {
                    Label("optisches Kabel", systemImage: "light.beacon.max")
                } else if lanes.activeCable == true {
                    Label("aktives Kabel", systemImage: "bolt.horizontal")
                }
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
            .labelStyle(.titleAndIcon)
            if fastLanesMissing {
                note("Die schnellen Adern arbeiten nicht. Das Kabel kann nur USB 2, oder eine Ader ist defekt.", .orange)
            }
            if fastActive && port.devices.isEmpty {
                note("Die schnelle Verbindung steht, aber das Gerät meldet sich nicht. Es hängt wohl. Einmal abziehen und neu stecken.", .orange)
            }
            if let oc = lanes.overcurrent, oc > 0 {
                note("Überstrom erkannt: \(oc)-mal seit dem Start. Kabel oder Gerät prüfen.", .red)
            }
        }
    }

    private func note(_ text: String, _ color: Color) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Ladeleistung live

struct PowerPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Panel(title: "Strom live", symbol: "bolt.fill") {
            if let p = model.power {
                content(p)
            } else {
                Text("Keine Stromdaten.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func content(_ p: PowerLive) -> some View {
        if p.external, let mw = p.inMilliwatts {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(watts(mw))
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    Text("fließen in den Mac")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let cap = p.adapterWatts, cap > 0 {
                    let share = min(1, Double(mw) / 1000 / Double(cap))
                    VStack(alignment: .leading, spacing: 4) {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.secondary.opacity(0.12))
                                Capsule().fill(Color.green.gradient)
                                    .frame(width: max(6, g.size.width * share))
                            }
                        }
                        .frame(height: 8)
                        Text("\(Int((share * 100).rounded())) % von \(cap) W Netzteil")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 14) {
                    if let v = p.inMillivolts { stat("Spannung", String(format: "%.1f V", locale: .current, Double(v) / 1000)) }
                    if let a = p.inMilliamps { stat("Strom", String(format: "%.2f A", locale: .current, Double(a) / 1000)) }
                    if let s = p.systemMilliwatts { stat("Mac braucht", watts(s)) }
                }
                if !p.profiles.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Netzteil bietet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(Array(p.profiles.enumerated()), id: \.offset) { i, pr in
                                let active = i == p.activeProfile
                                Text("\(pr.millivolts / 1000) V · \(String(format: "%.1f", locale: .current, Double(pr.milliamps) / 1000)) A")
                                    .font(.caption.monospacedDigit().weight(active ? .semibold : .regular))
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(Capsule().fill(active ? Color.green.opacity(0.18) : Color.secondary.opacity(0.1)))
                                    .foregroundStyle(active ? Color.green : Color.secondary)
                                    .help(active ? "Wird gerade genutzt" : "Möglich")
                            }
                        }
                    }
                }
                battery(p)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Kein Netzteil angeschlossen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                battery(p)
            }
        }
    }

    @ViewBuilder private func battery(_ p: PowerLive) -> some View {
        if let pct = p.batteryPercent {
            HStack(spacing: 6) {
                Image(systemName: p.charging ? "battery.100percent.bolt" : "battery.75percent")
                    .foregroundStyle(.secondary)
                Text("Akku \(pct) %")
                    .font(.callout.weight(.medium))
                Text(batteryText(p))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func batteryText(_ p: PowerLive) -> String {
        let w = p.batteryMilliwatts.map { abs($0) } ?? 0
        if p.charging, w > 300 { return "· lädt mit \(watts(w))" }
        if p.fullyCharged { return "· voll" }
        if p.external { return "· lädt gerade nicht, macOS schont den Akku" }
        return w > 300 ? "· gibt \(watts(w)) ab" : ""
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.monospacedDigit().weight(.semibold))
        }
    }

    private func watts(_ mw: Int) -> String {
        String(format: "%.1f W", locale: .current, Double(mw) / 1000)
    }
}
