#!/usr/bin/env python3
"""usbcheck: zeigt pro USB-C-Port, ob Kabel, Gerät und Port zusammenpassen.

Liest nur Systemdaten (ioreg, system_profiler). Ändert nichts am System.

Aufruf:
  usbcheck              einmal prüfen
  usbcheck -w           live, aktualisiert jede Sekunde (Kabel umstecken und zusehen)
  usbcheck -b /Volumes/X  Tempo-Test auf einem Laufwerk (schreibt 1 GB Testdatei, löscht sie)
  usbcheck --json       Rohdaten als JSON
"""
import argparse, fcntl, json, os, plistlib, re, subprocess, sys, time

CONFIG = os.path.expanduser("~/.config/usbcheck/devices.json")

G = 1_000_000_000
M = 1_000_000

C = {"rot": "\033[41;97;1m", "gelb": "\033[43;30;1m", "gruen": "\033[42;30;1m",
     "blau": "\033[44;97;1m", "grau": "\033[100;97m", "dim": "\033[2m",
     "b": "\033[1m", "x": "\033[0m"}
if not sys.stdout.isatty() or os.environ.get("NO_COLOR"):
    C = {k: "" for k in C}

LABEL = {"rot": " ZU SCHLECHT ", "gelb": " PRÜFEN ", "gruen": " PASST ",
         "blau": " ZU GUT ", "grau": " FREI "}


def fmt(bps):
    if bps is None:
        return "?"
    if bps >= G:
        v = bps / G
        return f"{v:.0f} Gb/s" if v == int(v) else f"{v:.1f} Gb/s"
    return f"{bps / M:.0f} Mb/s"


def ioreg(cls):
    out = subprocess.run(["ioreg", "-a", "-l", "-r", "-c", cls], capture_output=True).stdout
    return plistlib.loads(out) if out.strip() else []


def sp(kind):
    out = subprocess.run(["system_profiler", kind, "-json"], capture_output=True).stdout
    try:
        return json.loads(out).get(kind, [])
    except Exception:
        return []


def children(node):
    return node.get("IORegistryEntryChildren", [])


def walk(node):
    yield node
    for c in children(node):
        yield from walk(c)


# ---------- Kabel (E-Marker) ----------

CABLE_SPEED = {0: ("USB 2.0", 480 * M), 1: ("USB 3.2 Gen1", 5 * G),
               2: ("USB 3.2 Gen2 / USB4 20G", 10 * G), 3: ("USB4 / TB 40G", 40 * G),
               4: ("USB4 80G", 80 * G)}
LATENCY_M = {1: "ca. 1 m", 2: "ca. 2 m", 3: "ca. 3 m", 4: "ca. 4 m", 5: "ca. 5 m",
             6: "ca. 6 m", 7: "ca. 7 m", 8: "über 7 m"}


def vdo(b):
    return int.from_bytes(bytes(b), "little") if b else 0


def decode_cable(meta):
    vdos = meta.get("VDOs") or []
    if len(vdos) < 4:
        return {"emarker": True, "typ": meta.get("Product Type Description", "?")}
    cab = vdo(vdos[3])
    sp_code = cab & 0x7
    amps = {1: 3, 2: 5}.get((cab >> 5) & 0x3, 3)
    epr = bool((cab >> 17) & 1)
    name, bps = CABLE_SPEED.get(sp_code, (f"Code {sp_code}", None))
    return {
        "emarker": True,
        "typ": meta.get("Product Type Description", "Kabel"),
        "hersteller_vid": f"0x{meta.get('Vendor ID', 0):04x}",
        "daten": name,
        "daten_bps": bps,
        "strom_a": amps,
        "watt": amps * (48 if epr else 20),
        "epr": epr,
        "laenge": LATENCY_M.get((cab >> 13) & 0xF, "?"),
    }


# ---------- Geräte ----------

def load_overrides():
    try:
        with open(CONFIG) as f:
            return json.load(f)
    except Exception:
        return {}


def device_max(name, vid, pid, bcd, overrides):
    key = f"{vid:04x}:{pid:04x}"
    if key in overrides:
        o = overrides[key]
        return int(float(o["max_gbps"]) * G), o.get("quelle", "eigene Liste")
    n = (name or "").lower()
    for pat, bps in [(r"gen\s?2x2|20\s?gb", 20 * G), (r"usb4|thunderbolt|40\s?gb", 40 * G),
                     (r"gen\s?2|10\s?gb|3\.1 gen 2", 10 * G),
                     (r"gen\s?1|usb\s?3\.0|5\s?gb|superspeed", 5 * G)]:
        if re.search(pat, n):
            return bps, "aus dem Gerätenamen"
    if bcd >= 0x0320:
        return 10 * G, "USB-Version im Gerät (vermutet)"
    if bcd >= 0x0300:
        return 5 * G, "USB-Version im Gerät (vermutet)"
    return None, None


def usb_devices():
    """USB-Geräte je USB-C-Portnummer, inklusive Geräten hinter Hubs."""
    per_port = {}
    for ctrl in ioreg("AppleUSBXHCI"):
        for port in children(ctrl):
            raw = port.get("usb-c-port-number")
            if not raw:
                continue
            pnum = int.from_bytes(bytes(raw), "little")
            for n in walk(port):
                if "idVendor" not in n or "bcdUSB" not in n:
                    continue
                per_port.setdefault(pnum, []).append({
                    "name": n.get("USB Product Name") or n.get("kUSBProductString") or "USB-Gerät",
                    "hersteller": n.get("USB Vendor Name") or n.get("kUSBVendorString") or "",
                    "vid": n.get("idVendor", 0), "pid": n.get("idProduct", 0),
                    "bcd": n.get("bcdUSB", 0),
                    "link_bps": n.get("UsbLinkSpeed"),
                    "hub": n.get("bDeviceClass") == 9,
                    "strom_ma": n.get("UsbPowerSinkAllocation") or n.get("kUSBCurrentConfiguration"),
                })
    return per_port


def tb_info():
    ports, devices = {}, []
    for bus in sp("SPThunderboltDataType"):
        rec = bus.get("receptacle_1_tag") or {}
        num = rec.get("receptacle_id_key")
        speed = rec.get("current_speed_key") or ""
        m = re.search(r"(\d+)\s*Gb", speed)
        if num:
            ports[int(num)] = {"max_bps": int(m.group(1)) * G if m else 40 * G}
        for d in bus.get("_items", []) or []:
            devices.append(d)
    return ports, devices


def charger_watts():
    for s in sp("SPPowerDataType"):
        ac = s.get("sppower_ac_charger_watts")
        if ac:
            try:
                return int(ac)
            except ValueError:
                pass
    return None


# ---------- Bewertung ----------

def analyse():
    overrides = load_overrides()
    usb = usb_devices()
    tb_ports, tb_devs = tb_info()
    result = {"ladegeraet_w": charger_watts(), "ports": []}

    for port in ioreg("AppleHPMInterfaceType10"):
        num = port.get("PortNumber")
        p = {"port": num, "name": port.get("PortDescription", f"Port {num}"),
             "verbunden": port.get("ConnectionActive", False),
             "transports": [], "kabel": None, "partner": None, "geraete": []}
        p["port_max_bps"] = tb_ports.get(num, {}).get("max_bps", 10 * G)
        for t in children(port):
            if t.get("IOObjectClass", "").startswith("IOPortTransportState") and t.get("Active"):
                p["transports"].append({"typ": t.get("TransportTypeDescription"),
                                        "rate": t.get("DataRateDescription"),
                                        "produkt": t.get("Product")})
            for comp in walk(t):
                desc = comp.get("AddressDescription")
                if desc == "SOP'":
                    p["kabel"] = decode_cable(comp.get("Metadata", {}))
                elif desc == "SOP":
                    md = comp.get("Metadata", {})
                    p["partner"] = md.get("Product Type Description")
        for d in usb.get(num, []):
            mx, quelle = device_max(d["name"], d["vid"], d["pid"], d["bcd"], overrides)
            d["max_bps"], d["max_quelle"] = mx, quelle
            p["geraete"].append(d)
        if any(t["typ"] == "CIO" for t in p["transports"]):
            for d in tb_devs:
                p["geraete"].append({"name": d.get("device_name_key", "Thunderbolt-Gerät"),
                                     "hersteller": d.get("vendor_name_key", ""),
                                     "link_bps": _tb_speed(d), "max_bps": 40 * G,
                                     "max_quelle": "Thunderbolt", "hub": False, "bcd": 0})
        p.update(verdict(p, result["ladegeraet_w"]))
        result["ports"].append(p)
    result["ports"].sort(key=lambda x: x["port"] or 0)
    return result


def _tb_speed(d):
    s = str(d.get("mode_key", "")) + str(d.get("current_speed_key", ""))
    m = re.search(r"(\d+)\s*Gb", s)
    return int(m.group(1)) * G if m else None


def verdict(p, charger_w):
    if not p["verbunden"]:
        return {"status": "grau", "grund": ["Nichts angeschlossen."]}
    kab = p["kabel"]
    devs = [d for d in p["geraete"] if not d.get("hub")] or p["geraete"]
    grund = []

    if not devs:
        # Nur Strom oder Display, kein Datengerät
        if kab and charger_w and kab.get("watt") and charger_w > kab["watt"]:
            return {"status": "rot", "grund": [f"Ladegerät liefert {charger_w} W, Kabel schafft nur {kab['watt']} W."]}
        watt = kab.get("watt", 60) if kab else 60
        if charger_w:
            if charger_w > watt:
                return {"status": "rot", "grund": [f"Ladegerät liefert {charger_w} W, Kabel schafft nur {watt} W. Laden bremst."]}
            g = [f"Kein Datengerät. Vermutlich Ladekabel: Ladegerät {charger_w} W, Kabel schafft {watt} W."]
            if watt >= 100 and charger_w <= 60:
                g.append("Fürs Laden passt jedes Kabel ab 60 W. Dieses darf auch mehr.")
            return {"status": "gruen", "grund": g}
        txt = "Kein Datengerät erkannt (nur Strom oder Display)."
        return {"status": "gruen" if kab else "gelb", "grund": [txt] + ([] if kab else ["Kabel hat keinen E-Marker: höchstens 60 W, Datentempo unbekannt."])}

    link = max((d.get("link_bps") or 0) for d in devs)
    dmax = max((d.get("max_bps") or 0) for d in devs) or None
    usb_cap = 10 * G  # USB-Controller des Mac ohne Tunnel
    need = min(dmax, max(usb_cap, p["port_max_bps"]) if dmax and dmax > usb_cap else usb_cap) if dmax else None
    cab_bps = kab.get("daten_bps") if kab else None

    if need and link < need:
        if cab_bps is not None and cab_bps < need:
            grund.append(f"Das Kabel ist der Engpass: es kann nur {kab['daten']} ({fmt(cab_bps)}).")
        elif kab is None and link <= 480 * M:
            grund.append("Kabel ohne E-Marker und nur USB 2.0 aktiv: sehr wahrscheinlich ein reines Lade- oder USB-2-Kabel.")
        elif any(d.get("hub") for d in p["geraete"]):
            grund.append("Ein Hub oder Adapter sitzt dazwischen und bremst vermutlich.")
        else:
            grund.append("Kabel meldet genug Tempo. Stecker neu einstecken, anderen Port oder Gerät prüfen.")
        grund.insert(0, f"Läuft mit {fmt(link)}, möglich wären {fmt(need)}.")
        return {"status": "rot", "grund": grund, "link_bps": link, "ziel_bps": need}

    if not need:
        st = "gelb"
        grund.append(f"Läuft mit {fmt(link)}. Höchsttempo des Geräts unbekannt.")
        if link <= 480 * M:
            grund.append("Ist es eine SSD oder ein Dock? Dann ist das zu langsam. Maus, Tastatur, Stick: passt.")
            grund.append(f"Gerät dauerhaft eintragen: {CONFIG}")
        return {"status": st, "grund": grund, "link_bps": link}

    grund.append(f"Läuft mit {fmt(link)}, das ist das Maximum dieser Kombination.")
    if cab_bps and cab_bps >= 4 * need and cab_bps >= 10 * G:
        grund.append(f"Das Kabel kann {fmt(cab_bps)}. Hier reicht ein einfacheres. Das gute Kabel lieber für SSD oder Dock nehmen.")
        return {"status": "blau", "grund": grund, "link_bps": link, "ziel_bps": need}
    return {"status": "gruen", "grund": grund, "link_bps": link, "ziel_bps": need}


# ---------- Ausgabe ----------

def show(res):
    lines = []
    w = res.get("ladegeraet_w")
    lines.append(f"{C['b']}usbcheck{C['x']}  {time.strftime('%H:%M:%S')}" + (f"   Ladegerät: {w} W" if w else ""))
    lines.append("")
    for p in res["ports"]:
        st = p["status"]
        lines.append(f"{C[st]}{LABEL[st]}{C['x']}  {C['b']}USB-C Port {p['port']}{C['x']}  {C['dim']}(Port kann bis {fmt(p['port_max_bps'])}){C['x']}")
        for g in p["grund"]:
            lines.append(f"    {g}")
        if p["verbunden"]:
            for d in p["geraete"]:
                tag = " [Hub]" if d.get("hub") else ""
                mx = f", Gerät kann {fmt(d['max_bps'])} ({d['max_quelle']})" if d.get("max_bps") else ", Gerät-Maximum unbekannt"
                lines.append(f"    {C['dim']}Gerät:{C['x']}  {d['hersteller']} {d['name']}{tag}: {fmt(d.get('link_bps'))}{mx}")
            k = p["kabel"]
            if k and "daten" in k:
                lines.append(f"    {C['dim']}Kabel:{C['x']}  {k['typ']}, Daten {k['daten']}, {k['strom_a']} A / bis {k['watt']} W, {k['laenge']}")
            elif k:
                lines.append(f"    {C['dim']}Kabel:{C['x']}  {k['typ']} (Details nicht lesbar)")
            else:
                lines.append(f"    {C['dim']}Kabel:{C['x']}  ohne E-Marker (Chip im Stecker). Typisch: billiges, USB-2- oder USB-A-Kabel. Max. 3 A / 60 W.")
            tr = ", ".join(f"{t['typ']}{' ' + t['rate'] if t.get('rate') else ''}" for t in p["transports"])
            if tr:
                lines.append(f"    {C['dim']}Aktiv:{C['x']}  {tr}")
        lines.append("")
    lines.append(f"{C['dim']}Rot: zu schlecht  Grün: passt  Blau: Kabel ist besser als nötig  Gelb: selbst prüfen{C['x']}")
    return "\n".join(lines)


# ---------- Tempo-Test ----------

def bench(path, mb=1024):
    F_NOCACHE = 48
    f = os.path.join(path, ".usbcheck-test.tmp")
    blk = 8 * 1024 * 1024
    buf = os.urandom(blk)
    size = mb * 1024 * 1024
    try:
        fd = os.open(f, os.O_CREAT | os.O_WRONLY | os.O_TRUNC)
        fcntl.fcntl(fd, F_NOCACHE, 1)
        t = time.time(); n = 0
        while n < size:
            os.write(fd, buf); n += blk
        os.fsync(fd); os.close(fd)
        wr = size / (time.time() - t) / 1e6
        fd = os.open(f, os.O_RDONLY); fcntl.fcntl(fd, F_NOCACHE, 1)
        t = time.time()
        while os.read(fd, blk):
            pass
        os.close(fd)
        rd = size / (time.time() - t) / 1e6
    finally:
        if os.path.exists(f):
            os.remove(f)
    print(f"{C['b']}Tempo-Test{C['x']} {path} ({mb} MB, ohne Cache)")
    print(f"  Schreiben: {wr:7.0f} MB/s")
    print(f"  Lesen:     {rd:7.0f} MB/s")
    best = max(wr, rd)
    for lim, txt in [(45, "USB 2.0 (Grenze ca. 40 MB/s)"), (450, "USB 3.2 Gen1 (Grenze ca. 450 MB/s)"),
                     (1050, "USB 3.2 Gen2 (Grenze ca. 1000 MB/s)"), (2100, "USB 3.2 Gen2x2 (Grenze ca. 2000 MB/s)"),
                     (10**9, "USB4 / Thunderbolt")]:
        if best <= lim:
            print(f"  Passt zu:  {txt}")
            break


def main():
    ap = argparse.ArgumentParser(description="USB-C Kabel, Gerät und Port prüfen")
    ap.add_argument("-w", "--watch", action="store_true", help="live aktualisieren")
    ap.add_argument("-b", "--bench", metavar="PFAD", help="Tempo-Test auf Laufwerk")
    ap.add_argument("--mb", type=int, default=1024, help="Testgröße in MB")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()
    if a.bench:
        print(show(analyse())); print()
        bench(a.bench, a.mb)
        return
    if a.json:
        print(json.dumps(analyse(), indent=1, default=str))
        return
    if a.watch:
        try:
            while True:
                out = show(analyse())
                sys.stdout.write("\033[H\033[2J" + out + "\n\nStrg+C beendet.\n")
                sys.stdout.flush()
                time.sleep(1)
        except KeyboardInterrupt:
            print()
        return
    print(show(analyse()))


if __name__ == "__main__":
    main()
