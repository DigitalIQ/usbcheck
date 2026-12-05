# usbcheck

Zeigt pro USB-C-Port am Mac, ob Kabel, Gerät und Port zusammenpassen. Liest den E-Marker des Kabels (Tempo, Watt, Länge) aus ioreg.

- `usbcheck` einmal prüfen
- `usbcheck -w` live
- `usbcheck -b /Volumes/NAME` Tempo-Test
- Eigene Geräte-Maxima: `~/.config/usbcheck/devices.json`, z.B. `{"152d:0583": {"max_gbps": 10}}`
