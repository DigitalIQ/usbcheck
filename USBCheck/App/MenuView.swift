import SwiftUI

struct MenuView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(14)
            Divider()
            VStack(spacing: 2) {
                ForEach(model.snapshot.ports) { port in
                    row(port)
                }
            }
            .padding(6)
            Divider()
            footer
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
        .frame(width: 360)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: model.snapshot.summaryRating.symbol)
                .font(.system(size: 26))
                .foregroundStyle(model.snapshot.summaryRating.color)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.snapshot.summary)
                    .font(.headline)
                Text(model.snapshot.chargerWatts.map { "Netzteil \($0) W · live" } ?? "live")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func row(_ p: PortInfo) -> some View {
        Button {
            open()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: p.isMagSafe ? "bolt.fill" : (p.mainDevice?.symbol ?? "cable.connector"))
                    .frame(width: 22)
                    .foregroundStyle(p.connected ? Color.primary : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(p.title).font(.callout.weight(.semibold))
                        if let d = p.mainDevice {
                            Text(d.name).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Text(p.headline)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                StatusPill(rating: p.rating, label: p.connected && p.rating == .idle ? "Kein Gerät" : nil)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
    }

    private var footer: some View {
        HStack {
            Button("USBCheck öffnen") { open() }
                .keyboardShortcut("o")
            Spacer()
            Toggle("Beim Anmelden", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                .toggleStyle(.checkbox)
                .font(.caption)
            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .help("USBCheck beenden")
        }
    }

    private func open() {
        openWindow(id: "main")
        NSApp.activate()
    }
}

struct MenuRowStyle: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : (hover ? 0.06 : 0)))
            )
            .onHover { hover = $0 }
    }
}
