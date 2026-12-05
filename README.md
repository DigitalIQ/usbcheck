# usbcheck

Zeigt pro USB-C-Port am Mac, ob Kabel, Gerät und Port zusammenpassen. Liest den E-Marker des Kabels (Tempo, Watt, Länge) aus ioreg.

- `usbcheck` einmal prüfen
- `usbcheck -w` live
- `usbcheck -b /Volumes/NAME` Tempo-Test
- Eigene Geräte-Maxima: `~/.config/usbcheck/devices.json`, z.B. `{"152d:0583": {"max_gbps": 10}}`

## USBCheck.app

Grafische Mac-App mit Fenster, Menüleiste und Widget (klein und mittel). Aktualisiert sich bei jedem Einstecken über IOKit-Meldungen, dazu alle 10 Sekunden. Meldet sich mit einer Mitteilung, wenn ein Kabel bremst.

- Pro Port die Kette Mac, Kabel, Gerät mit Ampel: zu schlecht, passt, zu gut, selbst prüfen
- E-Marker im Detail: Tempo, Strom, Spannung, Länge, Versionen, Thunderbolt-Modus, USB-IF-Nummer
- Adern-Leiste: welche Leitungen im Stecker arbeiten (Strom, CC, E-Marker, USB 2, beide schnellen Paare, SBU), Steckrichtung, Steckzähler, Überstrom
- Strom live: Watt in den Mac, Spannung, Strom, Profile des Netzteils, Akku
- Tempo-Test für externe Laufwerke und Verlauf aller Steckvorgänge

Braucht macOS 15 oder neuer und einen Mac mit Apple-Chip. Liest nur, ändert nichts am System.

Bauen und installieren:

    cd USBCheck
    xcodegen generate
    xcodebuild -project USBCheck.xcodeproj -scheme USBCheck -configuration Release -derivedDataPath .tmp/dd build
    ditto .tmp/dd/Build/Products/Release/USBCheck.app /Applications/USBCheck.app

Zum Selbstbauen in `project.yml` das eigene Team (`DEVELOPMENT_TEAM`), die Signatur (`CODE_SIGN_IDENTITY`) und die App Group anpassen, auch in `Shared/Model.swift` und den beiden `.entitlements`. Das Widget liest den letzten Stand aus der App Group, die App muss dafür laufen.

## Lizenz

MIT
