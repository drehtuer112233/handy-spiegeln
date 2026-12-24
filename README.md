# Handy spiegeln

Zeigt den Bildschirm eines Android-Handys per **WLAN-Debugging** am Windows-PC an – mit Maus- und Tastatursteuerung, Ton, Drehen und Screenshots. Unter der Haube arbeitet [scrcpy](https://github.com/Genymobile/scrcpy).

## Installation

1. Rechts oben auf **Code › Download ZIP** klicken und das ZIP entpacken (oder `git clone`).
2. **`Handy spiegeln.cmd`** doppelklicken.
3. Beim ersten Start lädt die App scrcpy (inklusive adb) von GitHub herunter. Das passiert nur einmal und braucht Internet.
4. In der App unter *Optionen* auf **Desktop-Verknüpfung** klicken, dann reicht künftig ein Doppelklick auf dem Desktop.

Voraussetzungen: Windows 10 oder 11 und ein Android-Handy ab Android 11. Installieren musst du nichts.

> Warnt Windows beim ersten Öffnen („Der Computer wurde geschützt“), auf *Weitere Informationen › Trotzdem ausführen* klicken. Oder vorher: Rechtsklick auf das ZIP › *Eigenschaften* › *Zulassen*.

## Handy vorbereiten (einmalig)

1. **Entwickleroptionen freischalten:** *Einstellungen › Über das Telefon* › 7× auf *Build-Nummer* tippen.
2. **WLAN-Debugging einschalten:** *Einstellungen › System › Entwickleroptionen › Debugging über WLAN*.
3. **Koppeln:** In der App *Neu koppeln …* › **Mit QR-Code koppeln** und am Handy *Gerät über einen QR-Code koppeln* antippen, dann den Code scannen.
   Alternativ geht es mit dem 6-stelligen Kopplungscode.

Handy und PC müssen im selben WLAN sein, nicht im Gast-WLAN. Android schaltet WLAN-Debugging nach einem Neustart oder WLAN-Wechsel oft ab. Dann einfach wieder einschalten.

## Funktionen

- Findet das Handy selbst im WLAN, den wechselnden Port musst du nicht eintippen
- Verständliche Fehlermeldungen mit konkreten nächsten Schritten
- **Neu starten** setzt die Verbindung komplett zurück
- Bild am PC drehen (0°, 90°, 180°, 270°) und das Handy selbst auf Hoch-, Querformat oder automatisch stellen
- Qualität: Hoch, Mittel oder Sparsam
- Handybildschirm aus, Handy wach halten, Ton am PC, Fenster immer im Vordergrund
- Automatisch neu verbinden, wenn die Verbindung abreißt
- Screenshots (landen in *Bilder\Handy-Screenshots*)

### Tasten im Spiegelfenster (linke Alt-Taste)

| Tasten | Wirkung |
|---|---|
| Alt + F | Vollbild |
| Alt + R | Handy drehen |
| Alt + ← / → | Bild drehen |
| Alt + O | Handybildschirm aus |
| Alt + H / B | Home / Zurück |

## Dateien

- `Handy spiegeln.cmd` – Startdatei
- `HandySpiegeln.ps1` – die App (PowerShell + WPF)
- Einstellungen, Protokoll und heruntergeladene Werkzeuge liegen unter `%LOCALAPPDATA%\HandySpiegel`

Läuft auf einem Firmen-PC nichts, kann eine Gruppenrichtlinie PowerShell-Skripte sperren. Das kann nur die IT freigeben.

## Fremde Software

- [scrcpy](https://github.com/Genymobile/scrcpy) (Apache-2.0), wird beim ersten Start von den offiziellen GitHub-Releases geladen und per SHA-256 geprüft
- [QRCoder](https://github.com/codebude/QRCoder) (MIT), wird beim ersten QR-Koppeln von NuGet geladen
