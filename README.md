# Fingerweg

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
- **TV-Modus** lässt dich vor dem Start 1 bis 4 Zuschauer und den Bildschirm
  wählen. Verbinde den Fernseher als Bildschirm mit dem Mac. Unter
  **Automatisch** verwendet Fingerweg den ersten externen Bildschirm, sonst
  den Hauptbildschirm. Richte die Kamera so aus, dass alle Gesichter zu sehen
  sind.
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

Im **TV-Modus** bleibt der gewählte Bildschirm beim Start schwarz. Das Bild
wird nach rund 0,6 Sekunden freigegeben, wenn genau die eingestellte Anzahl
an Gesichtern im Kamerabild ist, alle Mundbereiche erkennbar sind und kein
Fingerpunkt darin liegt. Erkennt die Kamera einen Finger am Mund, zu viele
oder zu wenige Gesichter oder liefert sie keine frischen Bilder, wird der
Bildschirm wieder abgedeckt. Beenden kannst du den Modus auf dem Schwarzbild
oder im Menü. Die Erkennung läuft wie im Standardmodus lokal.
