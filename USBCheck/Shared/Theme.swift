import SwiftUI

extension Rating {
    var color: Color {
        switch self {
        case .bad: .red
        case .check: .orange
        case .ok: .green
        case .overkill: .blue
        case .idle: .secondary
        }
    }

    var title: String {
        switch self {
        case .bad: "Zu schlecht"
        case .check: "Prüfen"
        case .ok: "Passt"
        case .overkill: "Zu gut"
        case .idle: "Frei"
        }
    }

    var symbol: String {
        switch self {
        case .bad: "xmark.octagon.fill"
        case .check: "questionmark.circle.fill"
        case .ok: "checkmark.circle.fill"
        case .overkill: "arrow.up.circle.fill"
        case .idle: "circle.dashed"
        }
    }
}

extension LinkState {
    var color: Color {
        switch self {
        case .fine: .green
        case .limiting: .red
        case .surplus: .blue
        case .unknown: .secondary
        }
    }
}

extension Snapshot {
    var summary: String {
        if ports.isEmpty { return "Keine Daten" }
        if problems > 0 { return problems == 1 ? "1 Verbindung bremst" : "\(problems) Verbindungen bremsen" }
        if ports.contains(where: { $0.rating == .check }) { return "Bitte prüfen" }
        if ports.allSatisfy({ $0.rating == .idle }) { return "Nichts angeschlossen" }
        return "Alles passt"
    }

    var summaryRating: Rating {
        let w = worst
        return w == .overkill ? .ok : w
    }
}

struct StatusPill: View {
    let rating: Rating
    var compact = false
    var label: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: rating.symbol)
                .imageScale(.small)
            if !compact {
                Text(label ?? rating.title)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(rating == .idle ? Color.secondary : rating.color)
        .padding(.horizontal, compact ? 5 : 8)
        .padding(.vertical, 3)
        .background(
            Capsule().fill((rating == .idle ? Color.secondary : rating.color).opacity(0.14))
        )
        .accessibilityLabel(rating.title)
    }
}

/// Kette Mac -> Kabel -> Gerät mit Engpass-Markierung.
struct ChainView: View {
    let port: PortInfo
    var compact = false

    var body: some View {
        HStack(spacing: 0) {
            node(symbol: "laptopcomputer", title: "Mac", value: formatBps(port.portMaxBps), state: port.chainMac)
            connector(port.chainCable)
            node(symbol: "cable.connector.horizontal", title: "Kabel", value: cableValue, state: port.chainCable)
            connector(port.chainDevice == .unknown ? port.chainDevice : port.chainCable)
            node(symbol: port.mainDevice?.symbol ?? "questionmark", title: deviceTitle, value: formatBps(port.mainDevice?.maxBps), state: port.chainDevice)
        }
    }

    private var cableValue: String {
        guard let c = port.cable else { return "?" }
        if let s = c.speedBps { return formatBps(s) }
        return c.hasEmarker ? "?" : "kein Chip"
    }

    private var deviceTitle: String {
        guard let d = port.mainDevice else { return "Gerät" }
        let n = d.name.replacingOccurrences(of: "USB 3.2 Gen2x1 ", with: "")
        return n.count > 18 ? String(n.prefix(17)) + "…" : n
    }

    private func node(symbol: String, title: String, value: String, state: LinkState) -> some View {
        let size: CGFloat = compact ? 30 : 44
        return VStack(spacing: compact ? 3 : 6) {
            ZStack {
                Circle()
                    .fill(state.color.opacity(state == .unknown ? 0.08 : 0.14))
                Circle()
                    .strokeBorder(state.color.opacity(state == .limiting ? 1 : 0.35), lineWidth: state == .limiting ? 2.5 : 1)
                Image(systemName: symbol)
                    .font(.system(size: size * 0.4, weight: .medium))
                    .foregroundStyle(state == .unknown ? Color.secondary : state.color)
            }
            .frame(width: size, height: size)
            if !compact {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font((compact ? Font.caption2 : Font.callout).monospacedDigit().weight(.semibold))
                .foregroundStyle(state == .limiting ? Color.red : Color.primary)
                .lineLimit(1)
        }
        .frame(minWidth: compact ? 50 : 84)
    }

    private func connector(_ state: LinkState) -> some View {
        Capsule()
            .fill(state.color.opacity(state == .unknown ? 0.25 : 0.55))
            .frame(height: state == .limiting ? 3 : 2)
            .frame(maxWidth: .infinity)
            .padding(.bottom, compact ? 16 : 38)
    }
}

/// Logarithmische Tempo-Skala von USB 2.0 bis 80 Gb/s.
struct SpeedScale: View {
    let port: PortInfo

    private let lo = log(Double(480 * kMbps))
    private let hi = log(Double(80 * kGbps))
    private let ticks: [(Int64, String)] = [
        (480 * kMbps, "USB 2"), (5 * kGbps, "5"), (10 * kGbps, "10"),
        (20 * kGbps, "20"), (40 * kGbps, "40"), (80 * kGbps, "80 Gb/s")]

    private func x(_ bps: Int64, _ w: CGFloat) -> CGFloat {
        let v = (log(Double(max(bps, 480 * kMbps))) - lo) / (hi - lo)
        return CGFloat(min(max(v, 0), 1)) * w
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.12))
                    if let c = port.cable?.speedBps {
                        Capsule().fill(Color.blue.opacity(0.16)).frame(width: max(x(c, w), 8))
                    }
                    if let l = port.linkBps, l > 0 {
                        Capsule().fill(port.rating.color.gradient).frame(width: max(x(l, w), 8))
                    }
                    if let t = port.targetBps {
                        Rectangle().fill(Color.primary.opacity(0.7))
                            .frame(width: 2, height: 14)
                            .offset(x: x(t, w) - 1)
                    }
                }
                .frame(height: 8)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 14)
            GeometryReader { g in
                ForEach(ticks, id: \.0) { t in
                    Text(t.1)
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                        .position(x: min(max(x(t.0, g.size.width), 14), g.size.width - 20), y: 5)
                }
            }
            .frame(height: 10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tempo \(formatBps(port.linkBps)), Ziel \(formatBps(port.targetBps))")
    }
}
