# Tunerfenster

[English](README.md) · [Deutsch](README.de.md)

<img src="docs/icon.png" width="96" height="96" alt="Tunerfenster-Symbol">

Tunerfenster ist eine native macOS-App für TVHeadend. Im Mosaik siehst du,
welche Tuner belegt sind. Du kannst live fernsehen, im Programmführer (EPG)
Aufnahmen planen und Aufnahmen vom Server oder vom Mac abspielen.

## Download

Benötigt macOS 14 oder neuer. VLC ist enthalten.

Die signierte Installationsdatei findest du beim [aktuellen Release](https://github.com/NemoN/Tunerfenster/releases/latest).
Wähle die `arm64`-DMG für Apple Silicon oder die `x86_64`-DMG für Intel-Macs.

[Alle Releases und SHA-256-Prüfsummen](https://github.com/NemoN/Tunerfenster/releases)

1. Die DMG öffnen und **Tunerfenster** in **Applications / Programme** ziehen.
2. Die App starten und **Tunerfenster → Einstellungen → Server** öffnen.
3. TVHeadend-Adresse, Benutzername und Passwort eingeben und auf **Speichern** klicken.

Deine Einstellungen bleiben bei Updates erhalten. Die App startet stumm.

Für Live-TV und den Programmführer unterwegs kannst du in den
Servereinstellungen eine externe HTTPS-Adresse hinterlegen. Tunerfenster
versucht zuerst die interne Adresse und wechselt bei Bedarf automatisch.
Mit dem optionalen HLS-Gateway wählt **Standard (h264-nvenc)** je nach Bandbreite eine Qualitätsstufe
bis zur Quellauflösung. Du kannst die HLS-Bildqualität auch fest einstellen.
Die [Anleitung zum Fernzugriff](docs/REMOTE_ACCESS.de.md) zeigt die
Einrichtung mit TVHeadend und Apache.

## Screenshots

Tunerfenster 3.0.0 mit fiktiven Sendern, Sendungen und Aufnahmen.

| Ansicht | Hellmodus | Dunkelmodus |
| --- | --- | --- |
| Mosaik | [![Mosaik, Hellmodus](docs/screenshots/3.0.0/mosaic-light.png)](docs/screenshots/3.0.0/mosaic-light.png) | [![Mosaik, Dunkelmodus](docs/screenshots/3.0.0/mosaic-dark.png)](docs/screenshots/3.0.0/mosaic-dark.png) |
| Live-TV | [![Live-TV, Hellmodus](docs/screenshots/3.0.0/tv-light.png)](docs/screenshots/3.0.0/tv-light.png) | [![Live-TV, Dunkelmodus](docs/screenshots/3.0.0/tv-dark.png)](docs/screenshots/3.0.0/tv-dark.png) |
| EPG | [![EPG, Hellmodus](docs/screenshots/3.0.0/epg-light.png)](docs/screenshots/3.0.0/epg-light.png) | [![EPG, Dunkelmodus](docs/screenshots/3.0.0/epg-dark.png)](docs/screenshots/3.0.0/epg-dark.png) |
| Aufnahmen | [![Aufnahmen, Hellmodus](docs/screenshots/3.0.0/recordings-light.png)](docs/screenshots/3.0.0/recordings-light.png) | [![Aufnahmen, Dunkelmodus](docs/screenshots/3.0.0/recordings-dark.png)](docs/screenshots/3.0.0/recordings-dark.png) |

## Funktionen

### Live-TV

In den Einstellungen kannst du mehrere TVHeadend-Server hinterlegen. Das
Mosaik gruppiert die Tuner nach Server. Oben rechts wählst du den Server für
TV und EPG. Die Aufnahmeliste hat einen eigenen Filter und zeigt zunächst
**Alle Server**.

Im TV-Modus läuft der gewählte Tuner, die übrigen Streams stoppen. Die
Sendungsinfos zeigen, was gerade läuft, wie viel Zeit noch bleibt und was
danach kommt. Das Senderlogo stammt von TVHeadend, auch bei SRP-Picons.
Ein roter Punkt in der Mosaikkachel oder in der TV-Steuerleiste zeigt eine
laufende Aufnahme auf dem zugehörigen Eingang an.

Das TV-Symbol in der macOS-Menüleiste zeigt laufende Aufnahmen und für jeden
Sender die aktuelle Sendung mit Restzeit. Bei mehreren Servern stehen die
Einträge unter dem jeweiligen Servernamen. Klicke auf einen Sender, um ihn
direkt im TV-Fenster abzuspielen, oder halte beim Klicken **⌥** gedrückt, um
ihn im Mini-Player zu sehen. Unter **Zuletzt gesehen** findest du die letzten
sechs Sender je Server und Benutzer. Der Verlauf steht auch in der eingebauten
und der angedockten TV-Senderliste.

Sobald du einen Sender mindestens 15 Minuten gesehen hast, kannst du über **Zuletzt gesehen** auf **Häufig gesehen** umschalten. Dort stehen bis zu sechs Sender nach der Zahl solcher Besuche in den letzten 30 Tagen. Tunerfenster zählt pro Server und Benutzer auf diesem Mac. Die Bildqualität (SD, HD, FHD oder UHD) steht am Senderlogo, wenn TVHeadend eine eindeutige Auflösung für die zugeordneten Dienste meldet.

**Folgen** zeigt Sender, die bereits auf dem Server laufen. Freie Tuner und
EPG-Abfragen haben eigene Statusanzeigen. Um selbst einen Sender zu wählen,
öffne die Senderliste einer Kachel. Sie öffnet sich beim aktuellen Sender;
ein Doppelklick oder **Sender wechseln** schaltet um. **Alle auf Folgen** setzt
die manuellen Zuordnungen zurück.

Die Kachel bleibt an ihrem Platz, wenn TVHeadend einen anderen Tuner nutzt.
Ist die Zuordnung eindeutig, tauschen die Kopfzeilen ihre Beschriftungen und
zeigen die tatsächlichen Tuner. Eine folgende Kachel spielt denselben
manuellen Stream vom gleichen Eingang nicht noch einmal ab.

Im TV-Modus öffnet **Senderliste** dieselbe Suche wie **Sender wählen**.
Dort findest du auch Sender ohne Logo. Ein Doppelklick auf den Treffer schaltet um.

Im TV-Modus hält die Pausentaste das Bild an. Drücke sie noch einmal, um
weiterzusehen. **30 Sekunden zurück** spielt die letzte halbe Minute erneut ab.
**Zum Livebild** bringt dich zur laufenden Sendung. Im TV-Fenster und im
Vollbild kannst du den Regler auf eine Uhrzeit im Puffer ziehen. Beim Loslassen
springt das Bild dorthin. **Zum Sendungsanfang** springt zum Beginn der Sendung
an deiner Wiedergabeposition, sofern er noch im Puffer liegt. Im Mini-Player
öffnest du die Zeitleiste über das Rückspulsymbol.

Im Live-TV kannst du die Sendernummer tippen, zum Beispiel **123**. Eine
Sekunde nach der letzten Ziffer wechselt der Sender. Mit **↩** schaltest du
sofort um, mit **Esc** brichst du die Eingabe ab. Das funktioniert auch im
Vollbild und im Mini-Player. Eine einzelne **0** wechselt sofort zwischen den
beiden zuletzt gesehenen TV-Sendern.
Tunerfenster merkt sie sich für jeden Server und Benutzer. Im Programmführer
kannst du eine künftige **Sendung vormerken**. macOS erinnert dich fünf Minuten
vor Beginn, bei kurzfristigen Vormerkungen sofort. **Jetzt ansehen** öffnet den
Sender im TV-Fenster.

Unter **Einstellungen → Server → Streamingprofil** wählst du ein Profil für das
Livebild in TV, Mosaik und Programmführer. **Automatisch** nutzt im TV-Modus
nach Möglichkeit HTSP. Bei HTTP-Streams benötigt die Zeitleiste MPEG-TS.

Unter **Einstellungen → Allgemein → Timeshift** wählst du, wo Tunerfenster das Livebild puffert.

- **Aus** spielt den Sender live und blendet die Timeshift-Leiste aus.
- **Nur auf dem Server** verwendet den HTSP-Puffer von TVHeadend. Bei „On-demand“ beginnt er mit der ersten Pause. Ohne Serverpuffer läuft der Sender live weiter.
- **Nur auf diesem Mac** puffert den Stream auf dem Mac.
- **Server bevorzugen, sonst Mac** ist die Voreinstellung. Der Mac übernimmt, wenn der Serverpuffer fehlt.

Bei **Nur auf diesem Mac** und **Server bevorzugen, sonst Mac** kannst du Dauer und Speicherplatz für den Mac-Puffer wählen. Voreingestellt sind 30 Minuten und 512 MiB. Sobald eine der Grenzen erreicht ist, verwirft der Mac die ältesten Daten. Änderungen an diesen Grenzen gelten ab dem nächsten Senderstart.

Die Einstellungen gelten für alle Server. Beim Sender- oder Moduswechsel verfällt der bisherige Puffer.

Klappe **Serverpuffer** auf, um die Timeshift-Konfiguration des aktiven Servers zu sehen. Für Pufferdauer, Gesamtgröße und RAM-Limit braucht dein TVHeadend-Konto Adminrechte.

Mit **Mini-Player öffnen** neben der Vollbildtaste siehst du den laufenden
Sender über deinen anderen Fenstern. Ziehe den Mini-Player an der Titelleiste
an seinen Platz. Am Rand kannst du seine Größe ändern. In der Titelleiste
schaltest du den Ton um oder wechselst mit **Zurück zum TV-Fenster** wieder
in die große Ansicht. Der Sender läuft dabei weiter.

Die beiden Seitenleistensymbole daneben öffnen die Senderleiste links oder
rechts. Ein zweiter Klick auf dieselbe Seite schließt sie. In der Leiste
kannst du nach Gruppen oder Favoriten filtern und mit einem Klick umschalten.
Die Sendernummer steht vor dem Namen. Mit **⌘F** suchst du in der eingebauten
und der angedockten Liste nach dem Namen oder den ersten Ziffern der Nummer.
Unter **Einstellungen → Allgemein** kannst du **TV-Senderliste außen andocken**
einschalten. Dann lässt sich die Leiste auch über die kleinen Punkte am linken
und rechten Fensterrand öffnen und schließen.

Die Infotaste öffnet die Sendungs- und Empfangsdaten neben dem Bild, in
schmalen Fenstern als Einblendung. Klappe die Empfangsdaten auf, um die
Signalwerte zu sehen. Ein Klick auf den Tunernamen öffnet technische Details,
das Balkendiagramm im Video die VLC-Statistik. Ein Klick auf die Zahl der
belegten Tuner in der Statuszeile zeigt ihre Sender und Frequenzen. Unter
der Tabelle stehen die Summen der gemeldeten Datenraten und der
Kontinuitätsfehler (CC).

**Aufnehmen** im EPG des TV-Modus startet eine Aufnahme auf TVHeadend. Dein
Benutzer braucht Aufnahmerechte und ein aktives Aufnahmeprofil. Das EPG-Ende
und der Nachlauf des Profils bestimmen, wann sie endet. Der Programmführer
zeigt auch vorhandene Aufnahmen. Während der Aufnahme pulsiert der rote
Button. **Aufnahme stoppen** beendet sie und behält die bisherige Datei.
Die bisherige Aufnahmedauer steht neben dem Stoppbutton als Stunden:Minuten:Sekunden.

### Programmführer und Aufnahmeplanung

Im EPG, in den Aufnahmeoptionen und beim Bearbeiten eines Auto-Timers siehst
du, wie viel Aufnahmespeicher der Server noch frei hat. Unter **Geplant**
steht der Wert für jeden ausgewählten Server. Einzelne DVR-Profile können
ein anderes Laufwerk verwenden.

**EPG** öffnet den Programmführer. Filtere nach Sender, Gruppe, Favoriten
oder Sendungstitel. **Jetzt** springt zur laufenden Sendung, **20:15** zum
Abendprogramm des gewählten Tages. Wähle eine kommende Sendung, um eine
Aufnahme zu planen. Ist sie schon geplant, entfernst du sie mit **Aufnahme
absagen** aus dem Aufnahmeplan. Sendungsbilder von TVHeadend siehst du im EPG,
beim Fernsehen und in den Aufnahmeinfos.

Wenn TVHeadend die laufende Sendung aufzeichnet, kannst du in den Sendungsinfos von Live-TV und EPG **Aufnahme von Anfang ansehen** wählen. Die Aktion gibt es auch bei passenden Treffern in der Suche (⌘K). Mit **Live ansehen** schaltest du direkt zum Sender. Bei einem Sender oder einer laufenden Sendung in der Suche genügt dafür die Eingabetaste.

Für den Mini-Player wählst du in der Suche einen Sender oder eine laufende Sendung aus und klickst auf **Im Mini-Player ansehen**. Das geht auch mit **⌥↩**.

Die ⌘K-Suche öffnet sich mit **Alle**. Über **Sender**, **Sendungen** oder **Aufnahmen** grenzt du die Treffer ein. Der Suchtext bleibt dabei erhalten.

Öffne **Weitere Sendetermine** in den Sendungsinfos, um zu sehen, wann und auf
welchem Sender dieselbe Sendung noch einmal läuft. Klicke neben dem gewünschten
Termin auf **Aufnehmen**. Die Termine stammen aus dem EPG von TVHeadend.

Legst du einen Auto-Timer aus den Sendungsinfos an, sind Titel und Sender
schon eingetragen. Passt eine vorhandene Regel, kannst du sie dort bearbeiten
oder löschen, auch wenn TVHeadend noch keine Aufnahme geplant hat. Wähle einen
Sender oder eine Sendergruppe, Wochentage und ein Zeitfenster. Sender findest
du über ihren Namen oder ihre Nummer. Unter **Aufnahmeoptionen** wählst du das
DVR-Profil, Vor- und Nachlauf und welche Folgen TVHeadend aufnehmen soll.
Dort kannst du auch nach Wiederholungen oder Erstausstrahlungen filtern und
die Suche auf Folgentitel und Beschreibungen ausweiten. Die EPG-Vorschau
zeigt beim Bearbeiten die Treffer der nächsten 14 Tage. Dafür gilt die Zeitzone
unter **Einstellungen → Server**.

Im TV-Modus und bei Aufnahmen wählst du über das Wellensymbol die Tonspur
und über die Sprechblase die Untertitel. Die App merkt sich die Auswahl für
den jeweiligen Sender oder die Aufnahme.

Unter **Einstellungen → Allgemein → Untertitel** kannst du eine Sprache für automatische Untertitel wählen. Gibt es keine passende Spur, bleiben die Untertitel aus. Eine im Player gewählte Spur oder **Aus** hat für diesen Sender oder diese Aufnahme Vorrang. Mit **Globale Einstellung verwenden** im Untertitelmenü gilt wieder die Sprachvorgabe.

Bei Live-Sendern mit Videotext öffnet **TXT** die Seite 100. Tippe drei Ziffern
für die gewünschte Seite oder folge einer der Farbtasten. Mit dem halb
gefüllten Quadrat blendest du das Fernsehbild hinter dem Text ein und aus.
**Esc** schließt den Videotext und stellt die zuvor gewählten Untertitel wieder her.

### Aufnahmen

Unter **Einstellungen → Aufnahmen → Aufnahme-Mitteilungen** kannst du Start, Abschluss und Fehler einzeln einschalten. Ein Klick auf eine Mitteilung öffnet die Aufnahme in der Bibliothek. Tunerfenster meldet Änderungen, solange die App läuft und mit dem Aufnahmeserver verbunden ist.

Unter **Geplant** kannst du Beginn und Ende einer Aufnahme ändern oder sie
absagen. Hat ein Auto-Timer die Aufnahme geplant, kannst du von hier die
Regel öffnen. Unter **Auto-Timer** kannst du eine Regel direkt bearbeiten
oder löschen und zu ihren geplanten Aufnahmen wechseln. **Fehlgeschlagen**
zeigt die Aufnahmen, bei denen ein Fehler aufgetreten ist.

Die Liste zeigt abgeschlossene und laufende Aufnahmen von TVHeadend. Du kannst
nach Titel, Sender oder Ordnername suchen. Unter **Filter** zeigt **Weiterschauen**
angefangene Aufnahmen mit gespeicherter Position. **Auf diesem Mac** schränkt
die Liste auf vorhandene Downloads ein und lässt sich mit **Weiterschauen**
oder **Ungesehen** kombinieren. Ein Klick zeigt die Sendungsinfos.
Ein Doppelklick, **Aufnahme abspielen** oder **⌘P** startet die Wiedergabe mit
Ton an der gespeicherten Position. Der Player hat Pause, Zeitleiste und
Tonsteuerung. Wenn du eine andere Aufnahme auswählst, stoppt die Wiedergabe.
Die App zeigt die neuen Infos, ohne die Aufnahme zu starten. Beim Wechsel zu
Aufnahmen stoppen die Live-Streams der App; deine Senderzuordnungen bleiben
gespeichert.

Ziehe den Regler auf der Zeitleiste, um eine Szene zu finden. Über dem Regler erscheint ein Vorschaubild mit der Zeit der Szene. Beim Loslassen springt die Wiedergabe an die gewählte Stelle. Das funktioniert auch im Vollbild.

Comskip-Werbemarkierungen erscheinen als orange Abschnitte in der Zeitleiste,
auch im Vollbild. In den Einstellungen kannst du das automatische Überspringen
einschalten. Jeder Block wird pro Wiedergabe einmal übersprungen. Wenn du
zurückspulst, kannst du ihn ansehen. Die Aufnahmedatei bleibt unverändert.

Abgeschlossene Aufnahmen kannst du über **Aufnahme herunterladen** im
Kontextmenü speichern. Lokale Kopien erscheinen in der Aufnahmeliste, auch wenn
der Server nicht erreichbar ist. Über das Kontextmenü kannst du sie lokal
abspielen oder löschen. Die Dateien liegen im Ordner „Filme“ unter
`~/Movies/Tunerfenster`. Beim Löschen landet die lokale Kopie im Papierkorb.

TVHeadend liest Comskip-Dateien (`.txt`) und EDL-Dateien (`.edl`) neben der Aufnahme.
Tunerfenster lädt diese Markierungen über HTSP mit deinen vorhandenen Zugangsdaten.
HTSP verwendet normalerweise Port 9982 auf dem TVHeadend-Server. Server und Port
lassen sich unter **Einstellungen → Aufnahmen → Werbemarkierungen** ändern. Comskip muss bereits
auf dem Server eingerichtet sein. Die Markierungen werden beim Auswählen einer
Aufnahme geprüft. Fehlende Markierungen oder ein HTSP-Fehler verhindern die
Wiedergabe nicht.

Ziehe die Trennlinie neben dem Player, um die Liste breiter oder schmaler zu
machen. Die Trennlinie über den Sendungsinfos gibt dem Text mehr Platz und
verkleinert das Video. Die App speichert beide Positionen und die aufgeklappten
Ordner.

#### Ordner, Titel und Sortierung

Mit **Ordner | Serien** wechselst du die Ansicht. Unter **Serien** stehen
Gruppen mit mindestens zwei Aufnahmen vom selben Server. Findet die Suche nur
eine Folge, bleibt sie unter ihrer Serie. Einzelaufnahmen findest du unter
**Ordner**. Die Folgen sind nach Staffel und Folge sortiert. Fehlt die Nummer, behält die
Aufnahme ihren Platz nach Sendedatum. Am Wiedergabeende kannst du die nächste
ungesehene Folge starten. Unter **Einstellungen → Aufnahmen** lässt sich das für
die Serienansicht automatisieren. Du hast fünf Sekunden Zeit zum Abbrechen.

Serverordner erscheinen als aufklappbare Gruppen mit Aufnahmezahl und
Unterordnern. Aufnahmen im Hauptverzeichnis oder allein in einem Ordner stehen
direkt in der Liste. Beim Verweilen über einer Aufnahme siehst du ihren Pfad.
**Aktualisieren (⌘R)** übernimmt auf dem Server verschobene Aufnahmen.

Jede Zeile zeigt den Gesehen-Status und den Titel. Über das Menü **…** der ausgewählten Aufnahme kannst du sie löschen. Die Spalten zeigen Datumsangaben mit
führenden Nullen. Die Dauer steht hinter dem Datum, mit Uhrsymbol und im
Format Stunden:Minuten:Sekunden. Sie stammt aus der Planung von TVHeadend und
kann von der Dateilänge abweichen. Ein Strich bedeutet, dass die Angabe fehlt.
Wird die Liste schmaler, verschwinden zuerst Sender und Datum, danach die
Dauer. Das gilt bei derselben Listenbreite für alle Zeilen, auch in Ordnern
und Suchergebnissen.

Im Sortiermenü neben der Trefferzahl wählst du Name, Datum oder Dauer
und die gewünschte Reihenfolge.
Ordner und einzelne Aufnahmen werden gemeinsam einsortiert, auch innerhalb
von Ordnern. Für Ordner zählt beim Datum die neueste Aufnahme, bei der Dauer
die längste, jeweils einschließlich der Unterordner. Fehlende Dauerangaben
stehen in beiden Richtungen am Ende. Die App speichert die Sortierung.

#### Gesehen-Status und Löschen

Ein leerer Kreis vor dem Titel steht für ungesehen, ein halb gefüllter Kreis
für angefangen und ein Auge für gesehen. Der Tooltip zeigt die
Fortsetzungsposition. Ein roter ausgefüllter Punkt hinter dem Titel markiert
eine laufende Aufnahme. Ein Warnsymbol an dieser Stelle weist auf Fehler oder
eine fehlende Datei hin; die Details stehen im Tooltip. Mit Abspielen im
Player oder Kontextmenü startest du die Wiedergabe.

Die Wiedergabe setzt an der gespeicherten Stelle fort. **Von Anfang an
abspielen** im Player oder Kontextmenü startet neu. Kann VLC die Dateidauer
nicht ermitteln, verwendet der Player die ungefähre Dauer aus TVHeadend und
markiert sie mit **≈**.

Die App synchronisiert den Fortschritt alle zehn Sekunden mit TVHeadend,
außerdem beim Pausieren, nach dem Spulen, beim Aufnahme- oder Moduswechsel und
beim Beenden. Fehlgeschlagene Übertragungen bleiben lokal für den jeweiligen
Server und Benutzer gespeichert und werden erneut versucht. Ab 90 % oder am
Wiedergabeende wird eine abgeschlossene Aufnahme als gesehen markiert und die
Fortsetzungsposition gelöscht. Vorhandene Gesehen-Markierungen bleiben
erhalten.

Im Kontextmenü kannst du **Als gesehen markieren** oder **Als ungesehen
markieren** wählen. Beides löscht die Fortsetzungsposition und synchronisiert
den gewählten Status mit TVHeadend. Bei pausierter Wiedergabe bleibt die
Auswahl bestehen, bis du weiterschaust. Status und Position gehören zum
Servereintrag; andere Clients können sie ebenfalls lesen oder ändern.

Abgeschlossene Aufnahmen löschst du über **Aufnahme löschen** im Menü **…** oder im Kontextmenü.
Die Bestätigung nennt die Aufnahme. Wenn du bestätigst, werden Datei und
Eintrag dauerhaft von TVHeadend gelöscht. Laufende Aufnahmen musst du vorher
beenden.

### Bedienung und Einstellungen

Beim Vergrößern einer Live-Kachel schaltet sich ihr Ton ein. Die Rückkehr ins
Mosaik schaltet ihn stumm. Du kannst den Ton auch manuell oder mit **M**
umschalten. Sind im Mosaik alle Streams stumm, schaltet **M** den Ton des
ersten aktiven Streams ein.

- **⌘1** öffnet das Mosaik, **⌘2** TV, **⌘3** den EPG und **⌘4** die Aufnahmen.
- **↑ / ↓** oder die Pfeilbuttons: in der vergrößerten Ansicht den Sender in
  Listenreihenfolge wechseln. Nach dem letzten folgt wieder der erste,
  rückwärts nach dem ersten der letzte.
- **⌘P**: die ausgewählte Aufnahme starten, während der Wiedergabe pausieren
  oder fortsetzen.
- Mit der **Leertaste** pausierst du eine Aufnahme oder das Livebild mit aktivem
  Timeshift. Drücke sie erneut, um weiterzuschauen. **←** und **→** springen
  jeweils zehn Sekunden zurück oder vor, auch bei pausierter Wiedergabe.
- Bei Aufnahmen und im Live-Timeshift funktionieren auch die Medientasten am
  Mac oder Kopfhörer, während du in einer anderen App arbeitest. **Play/Pause**
  hält die Wiedergabe an und setzt sie fort. **Zurück** und **Vor** springen
  jeweils zehn Sekunden.
- **M**: Ton stumm oder wieder einschalten.
- Ein Doppelklick ins Video schaltet Vollbild ein oder aus. **Esc** oder
  **⌃⌘F** beendet Vollbild ebenfalls. In der vergrößerten Live-Ansicht führt
  ein weiteres **Esc** zurück ins Mosaik.

Im Vollbild erscheint die Steuerung bei Mausbewegung und verschwindet nach
drei Sekunden Ruhe. Bei Aufnahmen zeigt sie auch die Zeitleiste. Solange du
den Regler ziehst, bleibt sie sichtbar.

Die App speichert manuelle Sender, Modus und gewählten TV-Tuner für jeden
Server und Benutzer, auch über vorübergehende Ausfälle hinweg. Du kannst
Deutsch oder Englisch für Menüs, Einstellungen und Statusmeldungen wählen.
Im Menü **…** oben rechts wählst du **System folgen**, **Hell** oder **Dunkel**.

Die Titelzeile zeigt die installierte Version. Das Abfrageintervall für den
Tunerstatus stellst du unter **Einstellungen → Empfang** oder **… → Abfrageintervall** auf
1 bis 60 Sekunden ein. Die App speichert es automatisch. Die Wiedergabe nutzt
VLCKit 3.7.4 / libVLC 3.0.24; es gibt getrennte Builds für Apple Silicon und
Intel.

## Softwareupdates

Während die App läuft, prüft sie GitHub einmal täglich auf eine neuere stabile
Version. Ist eine verfügbar, findest du über **Update ansehen** den passenden
Download für deinen Mac. Apple Silicon wird auch erkannt, wenn die
Intel-Version unter Rosetta läuft.

Über **Tunerfenster → Nach Updates suchen …** prüfst du manuell. Die
automatische Prüfung lässt sich in den Einstellungen oder im Fenster
Softwareupdates abschalten.

Bei Releases mit signiertem Update-Feed öffnet **Update installieren …** die
Installation. Sparkle lädt und prüft das Update. Wenn du bestätigst, ersetzt
es die App und startet sie neu. Deine Einstellungen bleiben erhalten.

Die Versionszeile zeigt die Architektur der laufenden App. Läuft eine
Intel-Version über Rosetta, erklärt das Fenster, dass das Update die native
Version für Apple Silicon installiert. Die Update-Prüfung sendet keine
TVHeadend-Adresse, Zugangsdaten oder Tunerdaten an GitHub.

## Arbeitsweise

Tunerfenster liest TVHeadends Status-, Service-, Sender- und EPG-APIs und
öffnet HTTP-Streams mit niedriger Priorität und kurzlebigen Wiedergabetickets.
Im Folgen-Modus endet ein Stream, wenn der externe Zuschauer den Sender
verlässt. Im TV-Modus stoppen die übrigen Streams. Wenn du eine Aufnahme
planst, absagst oder eine Auto-Timer-Regel änderst, übernimmt das der
TVHeadend-Server, zu dem die Aufnahme oder die Regel gehört.

TVHeadend wählt den physischen Tuner. Die manuelle Senderwahl legt den Service
für eine Kachel fest; über die HTTP-API kann die App keinen bestimmten
Hardware-Eingang dafür reservieren.

LOW/HIGH wird aus der gemeldeten Frequenz berechnet. Die Grenze liegt
standardmäßig bei 11700 MHz und lässt sich in den Einstellungen ändern. Der
Wert misst nicht den DiSEqC- oder 22-kHz-Schaltzustand.

## Serverzugriff und Datenschutz

Für die interne Verbindung braucht dein TVHeadend-Benutzer Streamingrechte und Zugriff auf die Status-
und Katalog-APIs. Je nach Serverkonfiguration benötigen Service-Streams auch
**Advanced streaming** und Statusabfragen Administratorrechte. Tunerfenster
unterstützt Digest, Basic und Verbindungen ohne Anmeldung.

Für den Fernzugriff kannst du ein separates Konto für Live-TV und den
Programmführer anlegen. Die Schritte stehen in der
[Anleitung zum Fernzugriff](docs/REMOTE_ACCESS.de.md).

Für Aufnahmen ist zusätzlich **Video Recorder → Basic** nötig. TVHeadend
speichert die Aufnahmen auf dem Server und nimmt weiter auf, wenn du den
Sender wechselst oder Tunerfenster beendest.

Passwörter liegen im macOS-Schlüsselbund. Die gespeicherten Sender- und
Ansichtseinstellungen enthalten Service-IDs und Tunernamen, aber keine
Passwörter oder Wiedergabetickets. Die Verbindung richtest du direkt in der
App ein; ein MCP-Server ist dafür nicht nötig.

Unter **Einstellungen → Server** findet **Im LAN suchen** die über Bonjour angekündigten TVHeadend-Server. Wähle einen Treffer, um seine Adresse zu übernehmen. **Verbindung testen** prüft mit den eingegebenen Zugangsdaten, ob die Senderliste erreichbar ist. Du kannst die interne und die externe Adresse vor dem Speichern getrennt testen.

## Selbst bauen

Zum Bauen brauchst du Xcode oder die Command Line Tools mit dem macOS-26-SDK
oder neuer. Version 3.4.0 wurde mit Xcode 27.2 gebaut. Die DMG-Skripte
benötigen die `diskutil image`-Befehle von macOS 27.

```bash
git clone https://github.com/NemoN/Tunerfenster.git
cd Tunerfenster
chmod +x ./*.sh scripts/*.sh
./build-app.sh --no-bootstrap
open dist/Tunerfenster.app
```

Der Build lädt das offizielle VideoLAN-Framework in der festgelegten Version,
prüft seine SHA-256-Prüfsumme und bündelt den Code für die gewählte
CPU-Architektur. Git ignoriert Build-Ausgaben und Download-Cache.

Lokale Builds werden ad hoc signiert, sofern du kein festes Zertifikat
hinterlegt hast. Mit demselben Zertifikat bleibt der Schlüsselbundzugriff
über mehrere Builds erhalten. Die [Einrichtung steht in der Bauanleitung](docs/BUILDING.md#local-build).

[Bauen, Testen und notarisierte Releases](docs/BUILDING.md) beschreibt die
Architekturauswahl, Developer-ID-Signierung und die Befehle zum Nachbauen eines
Releases.

## Drittanbieter-Software

Für den Tunerfenster-Quellcode ist noch keine Lizenz festgelegt.
Drittanbieter-Komponenten behalten ihre eigenen Lizenzen.

VLCKit / libVLC stammt von VideoLAN und Mitwirkenden und steht unter LGPL 2.1
oder neuer. Die App enthält den Lizenztext, Quellcode-Verweise und eine Anleitung
zum Austausch des Frameworks. Siehe [Drittanbieter-Hinweise](Resources/ThirdPartyNotices.txt).
Tunerfenster lädt das Framework dynamisch. Für den lokalen Einsatz kannst du es
durch eine kompatible, geänderte Version ersetzen.

Sparkle übernimmt Updates in der App. Seine Lizenz und die enthaltenen
Drittanbieter-Hinweise liegen als Sparkle-LICENSE.txt in der App bei.
