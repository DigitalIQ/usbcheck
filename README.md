# usbcheck

Zeigt pro USB-C-Port am Mac, ob Kabel, Gerät und Port zusammenpassen. Liest den E-Marker des Kabels (Tempo, Watt, Länge) aus ioreg.

- `usbcheck` einmal prüfen
- `usbcheck -w` live
- `usbcheck -b /Volumes/NAME` Tempo-Test
- Eigene Geräte-Maxima: `~/.config/usbcheck/devices.json`, z.B. `{"152d:0583": {"max_gbps": 10}}`

## USBCheck.app

Grafische Mac-App mit Fenster, Menüleiste und Widget (klein und mittel). Aktualisiert sich bei jedem Einstecken über IOKit-Meldungen, dazu alle 3 Sekunden. Meldet sich mit einer Mitteilung, wenn ein Kabel bremst.

Bauen und installieren:

    cd USBCheck
    xcodegen generate
    xcodebuild -project USBCheck.xcodeproj -scheme USBCheck -configuration Release -derivedDataPath .tmp/dd build
    ditto .tmp/dd/Build/Products/Release/USBCheck.app /Applications/USBCheck.app

Signiert mit dem Apple-Development-Zertifikat, Team JHQMRMNX4Q. Das Widget liest den letzten Stand aus der App Group `JHQMRMNX4Q.de.bissinger.usbcheck`, die App muss dafür laufen.
