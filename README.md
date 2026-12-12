# Fingerweg

*English: a macOS menu bar app that blacks out every screen while your hand
touches your face, hair or mouth. It watches you through the camera; frames
are analysed locally with Apple's Vision framework and never stored. Build it
with `./macOS/build-app.sh` on macOS 14+. License: 0BSD (do anything, no attribution required),
no warranty.*

Fingerweg ist eine macOS-Menüleisten-App, die dir abgewöhnt, mit den Händen an
Gesicht, Haare, Hinterkopf oder Mund zu gehen. Sie beobachtet dich über die
Kamera. Bleibt eine Hand gut 0,3 Sekunden am Kopf, werden alle Bildschirme
schwarz und zeigen einen von 50 Sprüchen. Nimmst du die Hand weg, kommt das Bild nach 0,8 Sekunden zurück.
Die Bilder werden nur lokal mit Apples Vision-Framework ausgewertet und nie
gespeichert.

## Lokal bauen und starten

Voraussetzungen sind macOS 14 oder neuer und die Xcode Command Line Tools mit
Swift 5.9 oder neuer.

```sh
./macOS/build-app.sh
open .build/Fingerweg.app
```

Mit `./macOS/build-app.sh --install` landet die App zusätzlich in
`/Applications` und kann von dort mit `open /Applications/Fingerweg.app`
gestartet werden. Ein laufendes Fingerweg wird dabei beendet.

Beim ersten Start fragt macOS nach dem Kamerazugriff. Weil die App nur ad hoc
signiert ist, kann macOS nach einem Neubau erneut fragen.

## Menü

- **Heute ertappt** zählt, wie oft der Bildschirm heute schwarz wurde.
- **Aktiv** schaltet die Erkennung an und aus. Ausgeschaltet läuft die Kamera
  nur, solange der Monitor offen ist.
- **Monitor öffnen** zeigt das gespiegelte Kamerabild mit allem, was erkannt
  wird: Gesicht (weiß), Kopfzone (grün, rot bei Berührung), Körperpunkte
  (türkis), Handpunkte (gelb) und die auslösenden Punkte (rot). Das Fenster
  liegt über dem Schwarz, damit du auch während einer Auslösung siehst, was
  passiert.
- **Schwarzbild testen** zeigt das Schwarzbild drei Sekunden lang.
- **TV-Modus** ist für mehrere Leute vor einem Fernseher. Fingerweg merkt sich,
  wie viele Personen im Bild sind. Kommt jemand dazu, gilt die größere Zahl nach
  zwei Sekunden. Fehlt jemand länger als 1,5 Sekunden, wird der Bildschirm
  schwarz und zeigt einen Countdown. Er wird wieder frei, sobald alle zurück
  sind, spätestens nach der unter **Sperre, wenn wer fehlt** gewählten Zeit
  (10 Sekunden bis 5 Minuten, voreingestellt 30 Sekunden). Danach gilt die
  kleinere Zahl. **Neu zählen** setzt die erwartete Zahl auf die aktuelle. Eine
  Hand am Kopf macht den Bildschirm auch im TV-Modus schwarz. Die Kamera läuft
  im TV-Modus in 1280×720, damit auch weiter entfernte Gesichter erkannt werden.
- **Bei Anmeldung starten** trägt Fingerweg als Anmeldeobjekt ein. Verlangt
  macOS eine Bestätigung, öffnen sich die Systemeinstellungen unter
  Allgemein → Anmeldeobjekte. Richte den Autostart aus der installierten App in
  `/Applications` ein, damit er nicht an `.build` hängt.
- **Kamera** wählt die Kamera.
- **Kopfzone** legt fest, wie weit die Zone über das Gesicht hinaus für Haare,
  Ohren und Kinn reicht.
- **Hand hinterm Kopf (Ellbogen)** wertet einen bis auf Kopfhöhe gehobenen
  Ellbogen als Hand am Hinterkopf, denn die Hand selbst sieht die Kamera dort
  nicht.

## Erkennung

Pro Bild laufen etwa zehnmal pro Sekunde drei Vision-Anfragen: alle Gesichter,
bis zu acht Hände mit je 21 Punkten und die Körperhaltung aller Personen. Jede
Person bekommt eine eigene Kopfzone, und es reicht, wenn eine Hand an irgendeinen
Kopf geht. Hände werden keiner Person zugeordnet, also zählt es auch, wenn jemand
einer anderen Person an den Kopf fasst. Die Kopfzone ist das
Gesichtsrechteck, erweitert um Haare, Ohren und Kinn. Wenn die Hand das Gesicht
verdeckt, schätzt die App die Zone aus Nase, Augen und Ohren der Körperhaltung.
Ausgelöst wird, sobald ein Handpunkt oder ein Handgelenk in der Zone liegt oder
ein Ellbogen über Schulter- und Kopfhöhe steht.

## Datenschutz

Fingerweg hat keinen Netzwerkcode. Kamerabilder werden im Speicher ausgewertet
und verworfen; gespeichert werden nur die Einstellungen und der Tageszähler in
den macOS-Benutzereinstellungen.

## Lizenz und Haftung

[0BSD](LICENSE): Du darfst mit dem Code machen, was du willst, auch ohne
Namensnennung. Die Software kommt ohne Gewähr. Fingerweg ist ein Spaßprojekt,
kein Medizinprodukt und keine Therapie.
