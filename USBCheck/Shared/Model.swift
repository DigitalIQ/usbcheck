import Foundation

let appGroupID = "JHQMRMNX4Q.de.bissinger.usbcheck"

let kMbps: Int64 = 1_000_000
let kGbps: Int64 = 1_000_000_000

/// Bewertung einer Verbindung.
enum Rating: String, Codable, Comparable {
    case idle, overkill, ok, check, bad

    /// Höher ist schlimmer. "Zu gut" zählt nicht als Problem.
    var severity: Int {
        switch self {
        case .idle: 0
        case .overkill: 1
        case .ok: 1
        case .check: 2
        case .bad: 3
        }
    }

    static func < (a: Rating, b: Rating) -> Bool { a.severity < b.severity }
}

/// Wo eine Verbindung ausgebremst wird.
enum Bottleneck: String, Codable {
    case none, cable, device, hub, mac, unknown
}

/// Zustand eines Glieds in der Kette Mac -> Kabel -> Gerät.
enum LinkState: String, Codable {
    case fine, limiting, surplus, unknown
}

struct CableInfo: Codable, Equatable {
    var hasEmarker: Bool
    var kind: String            // "Passives Kabel", "Aktives Kabel"
    var vendorID: Int?
    var productID: Int?
    var speedName: String?
    var speedBps: Int64?
    var amps: Int?
    var watts: Int?
    var epr: Bool
    var length: String?
    var rawVDOs: [String]

    static let unmarked = CableInfo(hasEmarker: false, kind: "Ohne E-Marker", vendorID: nil, productID: nil,
                                    speedName: nil, speedBps: nil, amps: 3, watts: 60, epr: false,
                                    length: nil, rawVDOs: [])
}

struct DeviceInfo: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var vendor: String
    var vendorID: Int
    var productID: Int
    var bcdUSB: Int
    var linkBps: Int64?
    var maxBps: Int64?
    var maxSource: String?
    var isHub: Bool
    var serial: String?

    var key: String { String(format: "%04x:%04x", vendorID, productID) }

    var symbol: String {
        let n = name.lowercased()
        if isHub { return "point.3.connected.trianglepath.dotted" }
        if n.contains("storage") || n.contains("ssd") || n.contains("disk") || n.contains("drive") || n.contains("nvme") { return "externaldrive.fill" }
        if n.contains("keyboard") || n.contains("tastatur") { return "keyboard" }
        if n.contains("mouse") || n.contains("maus") { return "computermouse" }
        if n.contains("display") || n.contains("monitor") { return "display" }
        if n.contains("audio") || n.contains("headset") || n.contains("dac") { return "headphones" }
        if n.contains("camera") || n.contains("webcam") { return "web.camera" }
        if n.contains("iphone") || n.contains("ipad") { return "iphone" }
        if n.contains("ethernet") || n.contains("lan") { return "network" }
        return "cable.connector"
    }
}

struct TransportInfo: Codable, Equatable {
    var type: String
    var rate: String?
    var rateBps: Int64?
}

struct PortInfo: Codable, Equatable, Identifiable {
    var id: String
    var number: Int
    var kind: String                 // "USB-C" oder "MagSafe 3"
    var connected: Bool
    var portMaxBps: Int64
    var supportsThunderbolt: Bool
    var cable: CableInfo?
    var devices: [DeviceInfo]
    var transports: [TransportInfo]

    // Bewertung
    var rating: Rating = .idle
    var headline: String = ""
    var reasons: [String] = []
    var linkBps: Int64?
    var targetBps: Int64?
    var bottleneck: Bottleneck = .none
    var chainMac: LinkState = .unknown
    var chainCable: LinkState = .unknown
    var chainDevice: LinkState = .unknown

    var isMagSafe: Bool { kind.lowercased().contains("magsafe") }
    var title: String { isMagSafe ? kind : "\(kind) \(number)" }

    var mainDevice: DeviceInfo? {
        devices.first(where: { !$0.isHub }) ?? devices.first
    }
}

struct Snapshot: Codable, Equatable {
    var date: Date
    var chargerWatts: Int?
    var chargerOnMagSafe: Bool
    var ports: [PortInfo]

    static let empty = Snapshot(date: .distantPast, chargerWatts: nil, chargerOnMagSafe: false, ports: [])

    var worst: Rating { ports.map(\.rating).max() ?? .idle }
    var problems: Int { ports.filter { $0.rating == .bad }.count }
    var hints: Int { ports.filter { $0.rating == .overkill || $0.rating == .check }.count }

    /// Vergleich ohne Zeitstempel.
    func sameContent(as other: Snapshot) -> Bool {
        var a = self, b = other
        a.date = .distantPast; b.date = .distantPast
        return a == b
    }
}

struct PlugEvent: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var port: String
    var text: String
    var rating: Rating
}

func formatBps(_ bps: Int64?) -> String {
    guard let bps, bps > 0 else { return "?" }
    if bps >= kGbps {
        let v = Double(bps) / Double(kGbps)
        return v.rounded() == v ? "\(Int(v)) Gb/s" : String(format: "%.1f Gb/s", v)
    }
    return "\(bps / kMbps) Mb/s"
}

/// Kurzname der USB-Generation zu einer Rate.
func generationName(_ bps: Int64?) -> String {
    guard let bps else { return "unbekannt" }
    switch bps {
    case ..<(13 * kMbps): return "USB 1.1"
    case ..<(500 * kMbps): return "USB 2.0"
    case ..<(6 * kGbps): return "USB 3.2 Gen 1"
    case ..<(11 * kGbps): return "USB 3.2 Gen 2"
    case ..<(21 * kGbps): return "USB 3.2 Gen 2x2 / USB4 20"
    case ..<(41 * kGbps): return "USB4 / Thunderbolt 40"
    default: return "USB4 80 / Thunderbolt 5"
    }
}

enum SnapshotStore {
    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("snapshot.json")
    }

    static func write(_ s: Snapshot) {
        guard let url else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: url, options: .atomic) }
    }

    static func read() -> Snapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }
}
