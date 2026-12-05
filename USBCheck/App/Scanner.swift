import Foundation
import IOKit
import IOKit.ps

/// Liest Ports, Kabel und Geräte direkt aus der IORegistry. Ändert nichts.
enum Scanner {

    static func scan(overrides: [String: Int64]) -> Snapshot {
        let usb = usbDevicesByPort(overrides: overrides)
        let charger = chargerWatts()
        var ports = readPorts()
        let magsafeConnected = ports.contains { $0.isMagSafe && $0.connected }
        for i in ports.indices {
            ports[i].devices = usb[ports[i].number, default: []].filter { _ in !ports[i].isMagSafe }
            Analyzer.rate(&ports[i], chargerWatts: charger, chargerOnMagSafe: magsafeConnected)
        }
        // MagSafe zuerst, dann USB-C nach Nummer
        ports.sort { a, b in
            if a.isMagSafe != b.isMagSafe { return !a.isMagSafe }
            return a.number < b.number
        }
        return Snapshot(date: Date(), chargerWatts: charger, chargerOnMagSafe: magsafeConnected, ports: ports)
    }

    // MARK: IORegistry-Helfer

    static func props(_ e: io_registry_entry_t) -> [String: Any] {
        var ref: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(e, &ref, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let d = ref?.takeRetainedValue() as? [String: Any] else { return [:] }
        return d
    }

    static func className(_ e: io_object_t) -> String {
        var buf = [CChar](repeating: 0, count: 128)
        IOObjectGetClass(e, &buf)
        return String(cString: buf)
    }

    static func children(_ e: io_registry_entry_t) -> [io_registry_entry_t] {
        var it: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(e, kIOServicePlane, &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var out: [io_registry_entry_t] = []
        while true {
            let c = IOIteratorNext(it)
            if c == 0 { break }
            out.append(c)
        }
        return out
    }

    static func services(_ matching: [String: Any]) -> [io_object_t] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching as CFDictionary, &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var out: [io_object_t] = []
        while true {
            let s = IOIteratorNext(it)
            if s == 0 { break }
            out.append(s)
        }
        return out
    }

    static func uint(_ v: Any?) -> Int? {
        if let n = v as? Int { return n }
        if let n = v as? NSNumber { return n.intValue }
        if let d = v as? Data, !d.isEmpty {
            var x = 0
            for (i, b) in d.prefix(8).enumerated() { x |= Int(b) << (8 * i) }
            return x
        }
        return nil
    }

    static func parseRate(_ s: String?) -> Int64? {
        guard let s, let m = s.firstMatch(of: /([0-9.]+)\s*([GM])bps/) else { return nil }
        let v = Double(m.1) ?? 0
        return Int64(v * Double(m.2 == "G" ? kGbps : kMbps))
    }

    // MARK: Ports

    /// Klassennamen der Port-Knoten. Einmal teuer suchen, danach direkt abfragen.
    nonisolated(unsafe) static var portClasses: [String]?

    static func portServices() -> [io_object_t] {
        if let classes = portClasses {
            return classes.flatMap { services(["IOProviderClass": $0]) }
        }
        var found = services(["IOProviderClass": "IOService", "IOPropertyExistsMatch": "PortTypeDescription"])
        if found.isEmpty { found = (8...14).flatMap { services(["IOProviderClass": "AppleHPMInterfaceType\($0)"]) } }
        let names = Array(Set(found.map(className))).sorted()
        if !names.isEmpty { portClasses = names }
        return found
    }

    static func readPorts() -> [PortInfo] {
        var result: [PortInfo] = []
        for s in portServices() {
            defer { IOObjectRelease(s) }
            let p = props(s)
            guard let kind = p["PortTypeDescription"] as? String else { continue }
            let num = uint(p["PortNumber"]) ?? 0
            let supported = p["TransportsSupported"] as? [String] ?? []
            let tb = supported.contains("CIO")
            var port = PortInfo(id: "\(kind)@\(num)", number: num, kind: kind,
                                connected: p["ConnectionActive"] as? Bool ?? false,
                                portMaxBps: tb ? 40 * kGbps : (supported.contains("USB3") ? 10 * kGbps : 480 * kMbps),
                                supportsThunderbolt: tb, cable: nil, devices: [], transports: [])
            collectTransports(s, into: &port)
            if port.connected && !port.isMagSafe {
                var lanes = LaneInfo(orientation: uint(p["PlugOrientation"]),
                                     pins: (p["Pin Configuration"] as? [String: Any])?.compactMapValues { uint($0) } ?? [:],
                                     active: p["TransportsActive"] as? [String] ?? [],
                                     provisioned: p["TransportsProvisioned"] as? [String] ?? [],
                                     powerIn: false,
                                     plugEvents: uint(p["Plug Event Count"]),
                                     overcurrent: uint(p["Overcurrent Count"]),
                                     optical: p["OpticalCable"] as? Bool,
                                     activeCable: p["ActiveCable"] as? Bool)
                lanes.powerIn = powerInActive(s)
                port.lanes = lanes
            }
            if port.connected && port.cable == nil && !port.isMagSafe { port.cable = .unmarked }
            result.append(port)
        }
        // Doppelte Treffer vermeiden
        var seen = Set<String>()
        return result.filter { seen.insert($0.id).inserted }
    }

    static func collectTransports(_ entry: io_registry_entry_t, into port: inout PortInfo) {
        for c in children(entry) {
            defer { IOObjectRelease(c) }
            let cls = className(c)
            let p = props(c)
            if cls.hasPrefix("IOPortTransportState"), p["Active"] as? Bool == true {
                let type = p["TransportTypeDescription"] as? String ?? cls
                let rate = p["DataRateDescription"] as? String
                port.transports.append(TransportInfo(type: type, rate: rate, rateBps: parseRate(rate)))
            }
            if (p["AddressDescription"] as? String) == "SOP'" || cls.hasSuffix("SOPp") {
                if let md = p["Metadata"] as? [String: Any] {
                    port.cable = decodeCable(md)
                    port.cable?.pdRevision = uint(p["Specification Revision"])
                }
            }
            collectTransports(c, into: &port)
        }
    }

    static func powerInActive(_ entry: io_registry_entry_t) -> Bool {
        var on = false
        for c in children(entry) {
            defer { IOObjectRelease(c) }
            if className(c) == "IOPortFeaturePowerIn", props(c)["Active"] as? Bool == true { on = true }
        }
        return on
    }

    // MARK: Kabel (E-Marker, USB-PD Cable VDO)

    /// Nur Hersteller-IDs, die sicher bekannt sind. Sonst zeigt die App die Nummer.
    static let cableVendors: [Int: String] = [
        0x05AC: "Apple", 0x8087: "Intel", 0x050D: "Belkin", 0x291A: "Anker",
    ]

    static func decodeCable(_ md: [String: Any]) -> CableInfo {
        let vdos = (md["VDOs"] as? [Data]) ?? []
        let words = vdos.map { d -> UInt32 in
            var x: UInt32 = 0
            for (i, b) in d.prefix(4).enumerated() { x |= UInt32(b) << (8 * UInt32(i)) }
            return x
        }
        let typeDesc = md["Product Type Description"] as? String ?? "Kabel"
        let kind = typeDesc.contains("Active") ? "Aktives Kabel" : (typeDesc.contains("Passive") ? "Passives Kabel" : typeDesc)
        var info = CableInfo(hasEmarker: true, kind: kind, vendorID: uint(md["Vendor ID"]), productID: uint(md["Product ID"]),
                             speedName: nil, speedBps: nil, amps: nil, watts: nil, epr: false, length: nil,
                             rawVDOs: words.map { String(format: "0x%08X", $0) })
        guard words.count >= 4 else { return info }
        let cab = words[3]
        let speeds: [UInt32: (String, Int64)] = [
            0: ("USB 2.0", 480 * kMbps), 1: ("USB 3.2 Gen 1", 5 * kGbps),
            2: ("USB 3.2 Gen 2 / USB4 20", 10 * kGbps), 3: ("USB4 / Thunderbolt 40", 40 * kGbps),
            4: ("USB4 80 / Thunderbolt 5", 80 * kGbps)]
        if let s = speeds[cab & 0x7] { info.speedName = s.0; info.speedBps = s.1 }
        let amps = ((cab >> 5) & 0x3) == 2 ? 5 : 3
        info.amps = amps
        info.epr = ((cab >> 17) & 1) == 1
        info.watts = amps * (info.epr ? 48 : 20)
        let lat = Int((cab >> 13) & 0xF)
        info.length = lat >= 1 && lat <= 7 ? "ca. \(lat) m" : (lat == 8 ? "über 7 m" : nil)
        info.latency = lat >= 1 && lat <= 7 ? "unter \(lat * 10) ns" : (lat == 8 ? "über 70 ns" : nil)
        info.hwVersion = Int(cab >> 28)
        info.fwVersion = Int((cab >> 24) & 0xF)
        info.maxVolts = [20, 30, 40, 50][Int((cab >> 9) & 0x3)]
        info.vconnRequired = ((cab >> 11) & 0x3) == 1
        info.plug = ((cab >> 18) & 0x3) == 3 ? "fest verbaut" : "USB-C"
        info.certID = words[1] == 0 ? nil : Int(words[1])
        info.thunderboltMode = ((words[0] >> 26) & 1) == 1
        info.bcdDevice = uint(md["bcdDevice"]) ?? Int(words[2] & 0xFFFF)
        if let v = info.vendorID { info.vendorName = cableVendors[v] }
        // Bei EPR-Kabeln gilt die Spannungsangabe, nicht pauschal 48 V.
        if info.epr { info.watts = amps * min(48, info.maxVolts ?? 48) }
        return info
    }

    // MARK: USB-Geräte

    static let knownDevices: [String: (Int64, String)] = [
        "152d:0583": (10 * kGbps, "JMicron JMS583, NVMe-Gehäuse"),
        "152d:0580": (10 * kGbps, "JMicron JMS580"),
        "174c:2362": (10 * kGbps, "ASMedia ASM2362, NVMe-Gehäuse"),
        "174c:2364": (20 * kGbps, "ASMedia ASM2364, Gen 2x2"),
        "0bda:9210": (10 * kGbps, "Realtek RTL9210, NVMe-Gehäuse"),
        "0bda:9220": (10 * kGbps, "Realtek RTL9220"),
        "04e8:4001": (10 * kGbps, "Samsung T7"),
        "04e8:61fb": (10 * kGbps, "Samsung T5/T7"),
        "0781:55af": (10 * kGbps, "SanDisk Extreme SSD"),
    ]

    static func usbDevicesByPort(overrides: [String: Int64]) -> [Int: [DeviceInfo]] {
        var out: [Int: [DeviceInfo]] = [:]
        for d in services(["IOProviderClass": "IOUSBHostDevice"]) {
            defer { IOObjectRelease(d) }
            let p = props(d)
            guard let vid = uint(p["idVendor"]), let pid = uint(p["idProduct"]) else { continue }
            guard let portNum = usbCPort(of: d) else { continue }
            let name = (p["USB Product Name"] as? String) ?? (p["kUSBProductString"] as? String) ?? "USB-Gerät"
            let vendor = (p["USB Vendor Name"] as? String) ?? (p["kUSBVendorString"] as? String) ?? ""
            let bcd = uint(p["bcdUSB"]) ?? 0
            var dev = DeviceInfo(id: "\(uint(p["locationID"]) ?? 0)", name: name, vendor: vendor, vendorID: vid, productID: pid,
                                 bcdUSB: bcd, linkBps: (p["UsbLinkSpeed"] as? NSNumber)?.int64Value,
                                 maxBps: nil, maxSource: nil, isHub: uint(p["bDeviceClass"]) == 9,
                                 serial: p["kUSBSerialNumberString"] as? String)
            (dev.maxBps, dev.maxSource) = deviceMax(dev, overrides: overrides)
            out[portNum, default: []].append(dev)
        }
        return out
    }

    /// Läuft vom Gerät nach oben bis zum Root-Port mit "usb-c-port-number".
    static func usbCPort(of entry: io_registry_entry_t) -> Int? {
        var current = entry
        IOObjectRetain(current)
        for _ in 0..<12 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { break }
            IOObjectRelease(current)
            current = parent
            let p = props(current)
            if let n = uint(p["usb-c-port-number"]) { IOObjectRelease(current); return n }
        }
        IOObjectRelease(current)
        return nil
    }

    static func deviceMax(_ d: DeviceInfo, overrides: [String: Int64]) -> (Int64?, String?) {
        if let o = overrides[d.key] { return (o, "von dir festgelegt") }
        if let k = knownDevices[d.key] { return (k.0, k.1) }
        let n = d.name.lowercased()
        let rules: [(String, Int64)] = [
            (#"gen\s?2\s?x\s?2|20\s?gbps"#, 20 * kGbps), (#"usb4|thunderbolt|40\s?gbps"#, 40 * kGbps),
            (#"gen\s?2|10\s?gbps"#, 10 * kGbps), (#"gen\s?1|usb\s?3\.0|5\s?gbps|superspeed"#, 5 * kGbps)]
        for (pat, bps) in rules where n.range(of: pat, options: .regularExpression) != nil {
            return (bps, "aus dem Gerätenamen")
        }
        if d.bcdUSB > 0 && d.bcdUSB < 0x0210 { return (480 * kMbps, "USB-2.0-Gerät") }
        if let l = d.linkBps, l >= 10 * kGbps { return (l, "läuft bereits so schnell") }
        return (nil, nil)
    }

    // MARK: Strom live

    static func powerLive() -> PowerLive? {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        let p = props(s)
        let ad = p["AdapterDetails"] as? [String: Any] ?? [:]
        let tel = p["PowerTelemetryData"] as? [String: Any] ?? [:]
        let menu = (ad["UsbHvcMenu"] as? [[String: Any]] ?? []).compactMap { e -> PowerProfile? in
            guard let v = uint(e["MaxVoltage"]), let a = uint(e["MaxCurrent"]) else { return nil }
            return PowerProfile(millivolts: v, milliamps: a)
        }
        let external = p["ExternalConnected"] as? Bool ?? false
        // Amperage kommt als vorzeichenlose 64-Bit-Zahl, negativ heißt Entladen.
        var batt: Int?
        if let mv = uint(p["Voltage"]), let raw = (p["Amperage"] as? NSNumber)?.int64Value {
            batt = Int(Int64(mv) * raw / 1000)
        }
        return PowerLive(external: external,
                         adapterName: ad["Name"] as? String ?? ad["Description"] as? String,
                         adapterWatts: uint(ad["Watts"]),
                         profiles: menu,
                         activeProfile: uint(ad["UsbHvcHvcIndex"]),
                         inMillivolts: external ? uint(tel["SystemVoltageIn"]) : nil,
                         inMilliamps: external ? uint(tel["SystemCurrentIn"]) : nil,
                         inMilliwatts: external ? uint(tel["SystemPowerIn"]) : nil,
                         systemMilliwatts: uint(tel["SystemLoad"]),
                         batteryPercent: uint(p["CurrentCapacity"]),
                         batteryMilliwatts: batt,
                         charging: p["IsCharging"] as? Bool ?? false,
                         fullyCharged: p["FullyCharged"] as? Bool ?? false)
    }

    // MARK: Ladegerät

    static func chargerWatts() -> Int? {
        guard let d = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] else { return nil }
        return uint(d[kIOPSPowerAdapterWattsKey])
    }
}
