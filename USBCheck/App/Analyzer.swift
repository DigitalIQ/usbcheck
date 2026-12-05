import Foundation

/// Bewertet einen Port: Mac, Kabel und Gerät im Vergleich.
enum Analyzer {

    /// USB-Geräte ohne Thunderbolt-Tunnel laufen am Mac höchstens mit 10 Gb/s.
    static let macUSBLimit: Int64 = 10 * kGbps

    static func rate(_ p: inout PortInfo, chargerWatts: Int?, chargerOnMagSafe: Bool) {
        p.reasons = []
        p.bottleneck = .none
        p.chainMac = .unknown; p.chainCable = .unknown; p.chainDevice = .unknown

        guard p.connected else {
            p.rating = .idle
            p.headline = "Frei"
            return
        }

        if p.isMagSafe {
            p.rating = .ok
            p.headline = chargerWatts.map { "Lädt mit \($0)-W-Netzteil" } ?? "Netzteil verbunden"
            p.reasons = ["MagSafe ist nur zum Laden da. Das Kabel ist fest vom Netzteil."]
            return
        }

        let cable = p.cable ?? .unmarked
        let cableBps = cable.speedBps
        let dataDevices = p.devices.filter { !$0.isHub }
        let hasHub = p.devices.contains { $0.isHub }
        let cio = p.transports.first { $0.type == "CIO" }
        let dp = p.transports.contains { $0.type.contains("DisplayPort") }

        // Thunderbolt-Gerät oder Dock
        if let cio {
            p.linkBps = cio.rateBps ?? 40 * kGbps
            p.targetBps = p.portMaxBps
            p.chainMac = .fine; p.chainDevice = .fine
            if let c = cableBps, c < 40 * kGbps {
                p.rating = .bad; p.bottleneck = .cable; p.chainCable = .limiting
                p.headline = "Thunderbolt mit zu schwachem Kabel"
                p.reasons = ["Das Kabel kann nur \(formatBps(c)). Für Thunderbolt braucht es 40 Gb/s."]
            } else {
                p.rating = .ok; p.chainCable = cableBps == nil ? .unknown : .fine
                p.headline = "Thunderbolt mit \(formatBps(p.linkBps))"
                p.reasons = ["Thunderbolt-Verbindung steht. Das ist das Maximum dieses Ports."]
            }
            return
        }

        // Kein Datengerät
        if dataDevices.isEmpty {
            if dp {
                p.rating = .ok; p.headline = "Bildschirm verbunden"
                p.reasons = ["Bildsignal läuft über DisplayPort im USB-C-Kabel."]
                p.chainMac = .fine; p.chainCable = .fine; p.chainDevice = .fine
                return
            }
            if let w = chargerWatts, !chargerOnMagSafe {
                let cw = cable.watts ?? 60
                if w > cw {
                    p.rating = .bad; p.bottleneck = .cable; p.chainCable = .limiting
                    p.headline = "Kabel bremst das Laden"
                    p.reasons = ["Das Netzteil liefert \(w) W. Das Kabel schafft nur \(cw) W."]
                } else {
                    p.rating = .ok; p.chainCable = .fine
                    p.headline = "Lädt mit \(w)-W-Netzteil"
                    p.reasons = ["Das Kabel schafft bis \(cw) W. Das reicht."]
                }
                return
            }
            p.rating = .idle
            p.headline = "Kabel steckt, kein Gerät aktiv"
            p.reasons = ["Es läuft gerade keine Datenverbindung. Vielleicht nur Strom, oder das andere Ende ist frei."]
            return
        }

        // USB-Datenverbindung
        let link = dataDevices.compactMap(\.linkBps).max() ?? 0
        p.linkBps = link
        let devMax = dataDevices.compactMap(\.maxBps).max()
        let need: Int64? = devMax.map { min($0, macUSBLimit) }
        p.targetBps = need

        if let devMax, devMax > macUSBLimit {
            p.reasons.append("Das Gerät kann \(formatBps(devMax)). Der Mac schafft bei USB-Geräten höchstens 10 Gb/s. USB 3.2 Gen 2x2 gibt es am Mac nicht.")
        }

        guard let need else {
            if link >= 5 * kGbps {
                p.rating = .ok; p.chainMac = .fine; p.chainCable = .fine; p.chainDevice = .unknown
                p.headline = "Läuft mit \(formatBps(link))"
                p.reasons.insert("SuperSpeed-Verbindung steht. Das Höchsttempo des Geräts ist nicht bekannt.", at: 0)
            } else {
                p.rating = .check; p.chainDevice = .unknown
                p.chainCable = cableBps.map { $0 <= 480 * kMbps ? .limiting : .fine } ?? .unknown
                p.headline = "Läuft mit \(formatBps(link)), bitte prüfen"
                p.reasons.insert("Das Höchsttempo des Geräts ist nicht bekannt.", at: 0)
                p.reasons.append("SSD, Dock oder Kamera? Dann ist das zu langsam. Maus, Tastatur, Stick oder Ladegerät: passt.")
                p.reasons.append("Trag unten unter Details ein, was das Gerät kann. Dann bewertet USBCheck es sicher.")
            }
            return
        }

        p.chainMac = .fine
        p.chainDevice = .fine

        if link < need {
            p.rating = .bad
            p.headline = "Läuft mit \(formatBps(link)) statt \(formatBps(need))"
            if let c = cableBps, c < need {
                p.bottleneck = .cable; p.chainCable = .limiting
                p.reasons.insert("Das Kabel ist der Engpass. Es kann nur \(cable.speedName ?? formatBps(c)).", at: 0)
                p.reasons.append("Nimm ein Kabel mit mindestens \(formatBps(need)). Ein Thunderbolt-4- oder USB4-Kabel passt immer.")
            } else if !cable.hasEmarker && link <= 480 * kMbps {
                p.bottleneck = .cable; p.chainCable = .limiting
                p.reasons.insert("Das Kabel hat keinen E-Marker und es läuft nur USB 2.0. Das ist fast sicher ein reines Ladekabel oder ein USB-2-Kabel.", at: 0)
            } else if hasHub {
                p.bottleneck = .hub; p.chainCable = .fine
                p.reasons.insert("Ein Hub oder Adapter sitzt dazwischen und bremst vermutlich.", at: 0)
            } else {
                p.bottleneck = .unknown; p.chainCable = cableBps == nil ? .unknown : .fine
                p.reasons.insert("Das Kabel meldet genug Tempo. Steck den Stecker neu ein oder prüf den anderen Port.", at: 0)
            }
            return
        }

        p.headline = "Läuft mit \(formatBps(link))"
        p.chainCable = cableBps == nil ? .unknown : .fine
        if let c = cableBps, c >= 4 * need, c >= 10 * kGbps {
            p.rating = .overkill; p.chainCable = .surplus
            p.reasons.insert("Das ist das Maximum. Das Kabel kann aber \(formatBps(c)), das Gerät braucht nur \(formatBps(need)).", at: 0)
            p.reasons.append("Ein einfacheres Kabel reicht hier. Das gute Kabel lieber für Dock, Monitor oder Thunderbolt-SSD nehmen.")
        } else {
            p.rating = .ok
            p.reasons.insert("Das ist das Maximum dieser Kombination.", at: 0)
        }
    }
}
