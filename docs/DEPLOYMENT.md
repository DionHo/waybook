# Installation ohne Mac (GitHub Actions + TestFlight)

Diese Anleitung bringt Waybook auf iPhone und Apple Watch – nur mit Windows-PC (oder
Handy-Browser), iPhone und Apple Watch. Gebaut und signiert wird auf einem macOS-Runner von
GitHub Actions, verteilt wird über TestFlight. Der Ablauf ist derselbe wie bei
pokit-watch; neu sind die App Group und eine dritte Bundle-ID.

## Was du brauchst

| | |
|---|---|
| Apple Developer Program | hast du schon (pokit-watch). |
| iPhone mit gekoppelter Apple Watch | iOS 26 / watchOS 26 oder neuer. |
| Dieses Repository auf GitHub | öffentlich, daher kostenlose macOS-Runner. |

## Einmalige Einrichtung

### 1. App Group anlegen

<https://developer.apple.com/account/resources/identifiers/list/applicationGroup> › **+** ›
*App Groups*:

- Description `Waybook`, Identifier `group.io.github.dionho.waybook`

Die Watch-App und ihre Komplikationen teilen darüber ihre Daten.

### 2. Bundle-IDs registrieren

<https://developer.apple.com/account/resources/identifiers/list> › **+** › *App IDs* › *App*:

1. Description `Waybook`, Bundle ID *Explicit*: `io.github.dionho.waybook`
   (keine Capabilities nötig)
2. Description `Waybook Watch App`, Bundle ID `io.github.dionho.waybook.watchkitapp`
   – Capability **App Groups** anhaken, dann *Configure* › `group.io.github.dionho.waybook` auswählen
3. Description `Waybook Widgets`, Bundle ID `io.github.dionho.waybook.watchkitapp.widgets`
   – ebenfalls **App Groups** mit `group.io.github.dionho.waybook`
4. Seit Version 0.2.0 für die Live-Aktivität: Description `Waybook Live Activity`, Bundle ID
   `io.github.dionho.waybook.widgets` (keine Capabilities)

Erfahrungsgemäß legt der Workflow fehlende Bundle-IDs beim Signieren selbst an
(`-allowProvisioningUpdates`); bricht der Export mit „No profiles for …“ ab, die ID hier von Hand
registrieren.

Fehlt die App Group bei 2. oder 3., bricht der Export im Workflow mit einer Meldung zu
`com.apple.security.application-groups` ab.

### 3. App in App Store Connect anlegen

<https://appstoreconnect.apple.com/apps> › **+** › *Neue App*:

- Plattform: **iOS**
- Name: `Waybook` (muss im ganzen App Store eindeutig sein; falls belegt z. B. `Waybook DH`)
- Primäre Sprache: Deutsch
- Bundle-ID: `io.github.dionho.waybook`
- SKU: z. B. `waybook`
- Benutzerzugriff: Uneingeschränkt

Die App wird nie veröffentlicht; der Eintrag ist nur nötig, damit TestFlight die Builds annimmt.

### 4. Secrets in diesem Repository hinterlegen

Secrets gelten pro Repository – die von pokit-watch müssen hier noch einmal eingetragen
werden. Den API-Schlüssel kannst du wiederverwenden (die `.p8`-Datei von damals); falls sie
nicht mehr da ist, einen neuen Schlüssel wie bei pokit-watch erstellen
(App Store Connect › Benutzer und Zugriff › Integrationen › App Store Connect API, Rolle **Admin**).

*Settings › Secrets and variables › Actions › New repository secret*:

| Name | Inhalt |
|---|---|
| `APPLE_TEAM_ID` | Team-ID (developer.apple.com › Account › Mitgliedschaftsdetails) |
| `APPSTORE_KEY_ID` | Schlüssel-ID |
| `APPSTORE_ISSUER_ID` | Issuer-ID |
| `APPSTORE_PRIVATE_KEY` | Kompletter Inhalt der `.p8`-Datei inklusive `-----BEGIN PRIVATE KEY-----`/`-----END PRIVATE KEY-----` |

## Build auf iPhone und Uhr bringen

### 5. Workflow starten

*Actions › TestFlight › Run workflow*. GitHub zeigt „Run workflow“ nur für Workflows im
Standard-Branch (`main`) an – solange der Code nur im Arbeits-Branch liegt, diesen zuerst nach
`main` mergen.

Alternativ ohne Merge: ein Commit im Arbeits-Branch (`claude/…`), dessen Nachricht
`[testflight]` enthält, startet den Workflow mit Upload; `[testflight-check]` startet ihn nur
zur Signaturprüfung.

Tipp für den ersten Lauf: „Upload“ **abwählen**. Dann prüft der Workflow nur die Signierung und
zeigt im Schritt *Show entitlements of the exported app*, ob die App Group in der signierten App
angekommen ist (`group.io.github.dionho.waybook` muss bei `WaybookWatch.app` und
`WaybookWatchWidgets.appex` stehen). Danach mit „Upload“ noch einmal starten.

Unterschied zu pokit-watch: Das Archiv wird **ad-hoc signiert** statt unsigniert. Nur so bleiben
die Entitlements (App Group) beim Export erhalten. Ad-hoc-Signieren braucht kein Zertifikat; im
Developer-Account wird dadurch nichts angelegt.

### 6. Tester eintragen und installieren

Wie bei pokit-watch: App Store Connect › Waybook › **TestFlight** › *Interne Tests* › Gruppe
anlegen, dich hinzufügen. Auf dem iPhone in **TestFlight** installieren; die Watch-App kommt mit
(sonst iPhone-App *Watch* › *Verfügbare Apps* › Waybook).

### 6a. Externe Tester

Interne Tester müssen zum Team in App Store Connect gehören und bekommen jeden Build sofort.
**Externe Tester** (jede Apple-ID, per E-Mail oder öffentlichem Link) bekommen einen Build erst
nach der **TestFlight-Prüfung** durch Apple: Der erste Build einer Version braucht meist bis zu
einem Tag, weitere Builds derselben Version gehen oft ohne Prüfung durch.

Builds bis einschließlich 0.4.5 (Build 2611300556) wurden als „nur interne Tests“
hochgeladen; die lassen sich externen Gruppen nie zuordnen. Seit 0.4.6 darf jeder Build auch
extern verteilt werden.

Einmalig in App Store Connect › Waybook › **TestFlight**:

1. **Testinformationen** (links unter *Zusätzliche Informationen*): *Beschreibung der Beta-App*
   (z. B. „Waybook zeichnet Arbeitszeit, Dienstreisen und Urlaube auf dem iPhone und der Apple
   Watch auf, ganz ohne Cloud. Die Daten bleiben auf dem Gerät.“), *Feedback-E-Mail*, und unter
   *Informationen für die Beta-App-Prüfung* der Kontakt (Vorname, Nachname, Telefon, E-Mail);
   *Anmeldung erforderlich* aus. Als Hinweis für die Prüfung etwa: „Keine Anmeldung, kein
   Server. Ohne eingerichtete Arbeitsorte zeigt die App leere Tage; Standort ‚Immer‘ startet
   und stoppt die Arbeitszeit an den eigenen Orten.“ Verlangt das Formular eine
   *Datenschutz-URL*: `https://github.com/DionHo/waybook/blob/main/docs/PRIVACY.md` (liegt nach
   dem nächsten Merge auf `main`).
2. **Externe Tests** › **+** › Gruppe anlegen (z. B. „Extern“), Tester per E-Mail hinzufügen
   oder einen öffentlichen Link einschalten. Bei mehr als einer externen Gruppe in GitHub unter
   *Settings › Secrets and variables › Actions › Variables* die Variable `TESTFLIGHT_GROUP`
   mit dem Gruppennamen anlegen.

Verteilen, eine der drei Möglichkeiten:

- *Actions › TestFlight › Run workflow* mit **„Also give it to the external testers“**
  (dafür muss der Workflow auf `main` sein), optional „What to test“ ausfüllen, sonst steht dort
  der Commit-Titel. Der Lauf lädt hoch, wartet im Job *Give to external testers*, bis Apple den
  Build verarbeitet hat (5–30 Minuten), setzt „Was zu testen ist“, fügt den Build der externen
  Gruppe hinzu und reicht ihn zur TestFlight-Prüfung ein. Fehlt etwas aus Schritt 1 oder 2,
  sagt der Lauf, was (ohne Inhalte, das Log ist öffentlich); der Build ist dann trotzdem
  hochgeladen.
- Ein Commit im Arbeits-Branch mit `[testflight-external]` in der Nachricht macht dasselbe
  (Claude auf Zuruf).
- Von Hand: App Store Connect › TestFlight › den Build anklicken › *Gruppen* › **+** › die
  externe Gruppe; App Store Connect reicht ihn dann zur Prüfung ein.

Externe Tester installieren die App **TestFlight**, nehmen die Einladung an (Mail oder Link) und
installieren Waybook; die Watch-App kommt wie bei dir mit. Ihre Daten bleiben auf ihren
Geräten, zu dir kommt nichts außer dem Feedback, das sie in TestFlight abschicken.

### 7. Erster Start

1. iPhone: Waybook öffnen › *Settings* › **Set up Office** und **Set up Home**: jeweils vor Ort
   „Use my location“ oder auf der Karte tippen, sichern.
2. Standortzugriff: zuerst „Beim Verwenden“, dann **„Immer“** erlauben. Ohne „Immer“ startet und
   stoppt die Arbeitszeit nicht automatisch.
3. Diktier-Erinnerungen sind ab 0.7.0 aus. Wer sie will: *Settings › Dictation reminders*
   einschalten und *Allow notifications* antippen; die Watch folgt der Einstellung.
4. Beim ersten Diktat auf dem iPhone Mikrofon und Spracherkennung erlauben. Die Erkennung
   läuft nur auf dem iPhone; fehlt das Sprachpaket, steht im Notiz-Eintrag, wo man es
   nachlädt (Einstellungen › Allgemein › Tastatur › Diktiersprachen). Die Watch nutzt ab
   0.7.0 ihr eigenes Diktat (Texteingabe der Watch); die Sprache stellt man dort im
   Diktierbildschirm um, watchOS merkt sie sich für Waybook.
5. **Backup-Ordner auf dem NAS:** iOS lässt Apps nicht in Ordner der Synology-Drive- oder
   OneDrive-App schreiben (dort ist alles ausgegraut). Stattdessen das NAS direkt verbinden:
   Dateien › ••• (oben rechts) › *Mit Server verbinden* › `smb://<IP oder Name des NAS>`,
   mit dem DSM-Benutzer anmelden (SMB ist in DSM unter *Systemsteuerung › Dateidienste*
   standardmäßig an). Dann in Waybook *Settings › Choose backup folder* › den Server › z. B.
   `home/Drive/Waybook` wählen: Dieser Ordner liegt im Synology-Drive-Bereich und landet so
   auch auf den PCs. Das Backup läuft einmal täglich beim Öffnen der App, sobald das NAS
   erreichbar ist (zu Hause; unterwegs nur per VPN). Für einmalige Sicherungen anderswohin
   (OneDrive …): *Create backup file* › *Save backup file…* › *In Dateien sichern*.
   Ein Ordner *Auf meinem iPhone* geht auch (dann ist das Backup aber nur auf dem iPhone).
   **Oder per WebDAV (auch unterwegs):** in DSM *Paket-Zentrum › WebDAV Server* installieren,
   HTTPS einschalten (Port 5006). Am besten einen eigenen DSM-Benutzer anlegen, der nur den
   Zielordner sieht. In Waybook *Settings › NAS (WebDAV)*: Adresse z. B.
   `https://192.168.1.10:5006/home/Drive` (von außen über DDNS/Portfreigabe oder VPN),
   Benutzer, Passwort › *Save and test*. Beim ersten Mal zeigt die App den Fingerabdruck des
   NAS-Zertifikats (DSM: *Systemsteuerung › Sicherheit › Zertifikat*); nur im eigenen Netz
   vertrauen. Das Passwort bleibt im Schlüsselbund des iPhones. Ordner und WebDAV können
   beide aktiv sein; `policy.yaml` und die Monatsberichte laufen über beide.
   Darin legt Waybook `Waybook/backup`, `Waybook/logs` und `Waybook/reports` an.
   **Firmenregeln:** *Settings* › *Employer version* › *Put a policy.yaml template into the
   folder* legt `Waybook/config/policy.yaml` mit den Standardwerten an (35-Std.-Woche,
   06:00–22:00, 10/14 Std., Pausen, Niedersachsen, Konten ab 30.11.2026 mit +14 Std.). Am PC
   bearbeiten oder direkt in der App: *Employer version › Edit rules* als Formular (Wochensoll,
   Arbeitstage, Feiertage, Zeitfenster, Pausenregeln, Reisezeit, Rundung, Konten,
   Abwesenheitsarten; ändert nur die Zeilen geänderter Werte, Kommentare und Aufbau bleiben;
   nur bei ungewöhnlichem Aufbau fragt es, ob es die Datei neu schreiben darf) oder *Edit
   policy.yaml* als Text (prüft beim
   Tippen, speichert nur fehlerfrei und schreibt die Datei auch in den Ordner zurück; ist der
   Ordner gerade nicht erreichbar, folgt das beim nächsten Öffnen der App). Das iPhone liest
   sie beim nächsten Öffnen der App, Fehler stehen mit
   Zeilennummer unter *Employer version*. Unter `absence_types` stehen die Abwesenheitsarten
   (Vorlage: Urlaub, Freistellungstag, Arbeitsunfähigkeit): Namen frei änderbar, die `id`
   bleibt; `credits_target: false` für Tage, die von den Überstunden abgehen.
6. **Termine aus dem Kalender (optional):** Ist der Arbeitskalender in Apples Kalender-App
   zu sehen (Exchange-Konto unter *Einstellungen › Apps › Kalender › Kalenderaccounts* oder
   Outlook mit *Kalender sichern*), dann in Waybook *Settings › Meetings from Calendar* ›
   *Allow access to calendars* („Vollzugriff“ erlauben) und im Kalender-Auswahlfenster den
   Arbeitskalender ankreuzen. Vergangene Termine werden beim Öffnen der App zu Beschreibungen
   („09:00–10:30 Titel (Kalender)“), Regelpausen weichen ihnen aus. Unter *Today* zeigt der
   Bildschirm die heutigen Termine: Fehlen dort die Titel, gibt die Firma nur Zeiten frei.
   Taucht der Arbeitskalender gar nicht auf oder ist der Zugriff „eingeschränkt“, hält die
   Geräteverwaltung der Firma ihn zurück; dann bleibt der Weg über den PC-Begleiter.
   Kommt derselbe Termin auch vom PC, steht er trotzdem nur einmal da.
7. **Pausen und Orte (ab 0.5.0):** *Settings › Breaks*: Mindestpause (z. B. 40 Min.; ersetzt
   die erste Pausenregel aus `policy.yaml`) und die Uhrzeit der Mittagspause (Standard 12:00).
   An Tagen mit mindestens 6 Std. Arbeit ohne erfasste Pause trägt Waybook eine Mittagspause
   gestrichelt ein: nach rechts wischen bestätigt, antippen ändert, löschen heißt „keine
   Pause“. Großes Werksgelände: im Ort *Add a circle* und jeden Kreis mit eigenem Radius auf
   der Karte platzieren (iOS überwacht 20 Kreise für alle Orte zusammen). Die Live-Aktivität
   (Sperrbildschirm und Smart Stack der Uhr) ist aus; einschalten unter *Settings*.
8. Uhr: Waybook einmal öffnen. Smart Stack (Krone auf dem Zifferblatt drehen) › *Bearbeiten* ›
   **+** › Waybook. Als Komplikation: Zifferblatt gedrückt halten › *Bearbeiten* ›
   *Komplikationen* › Waybook.

### WebDAV auf der Synology sicher einrichten

1. **Eigener Benutzer:** *Systemsteuerung › Benutzer und Gruppe › Erstellen*, z. B. `waybook`,
   langes zufälliges Passwort (nur für Waybook), nicht in der Gruppe `administrators`.
   Im Passwort nur Buchstaben, Ziffern und `- _ . + = @ % ~ ,` verwenden (z. B. 32 Zeichen aus
   dem KeePass-Generator): mit einem anderen Sonderzeichen lehnte das NAS ein richtiges
   Passwort ab, auch für `curl`. Kein `:`, keine Umlaute, kein `€`.
   Unter *Anwendungen* alles verweigern, was nicht gebraucht wird (DSM, File Station, SMB …);
   WebDAV erlaubt lassen, falls es dort aufgeführt ist.
2. **Eigener freigegebener Ordner:** *Systemsteuerung › Freigegebener Ordner › Erstellen*, z. B.
   `waybook`, Papierkorb an. Rechte: `waybook` *Lesen/Schreiben*, alle anderen *Kein Zugriff*
   (dein eigener Benutzer höchstens *Nur lesen*). Soll der Ordner auch auf den PCs erscheinen:
   in der *Synology Drive Admin Console* als Teamordner aktivieren.
3. **Snapshots** (Btrfs-Volume): Paket *Snapshot Replication* › *Snapshots* › Ordner `waybook` ›
   Zeitplan täglich (oder stündlich), z. B. 30 Tage aufbewahren; unter DSM 7.2 wenn möglich
   *unveränderliche Snapshots*. Wer das WebDAV-Passwort hat, kann dann trotzdem nichts
   endgültig löschen.
4. **WebDAV Server:** *Paket-Zentrum › WebDAV Server* installieren, öffnen: **HTTP aus**,
   **HTTPS an** (Port 5006).
5. **Schutz:** *Systemsteuerung › Sicherheit › Schutz › Automatische Blockierung* an (z. B. 5
   Versuche in 10 Minuten, Sperre nicht automatisch aufheben). *Sicherheit › Firewall*: Port
   5006 nur aus dem eigenen Netz (und dem VPN) erlauben, Rest ablehnen. DSM aktuell halten.
6. **Von unterwegs nur per VPN**, keine Portfreigabe im Router: am einfachsten das Paket
   *Tailscale* auf der Synology und die Tailscale-App auf dem iPhone; Adresse dann
   `https://<Tailscale-IP des NAS>:5006/waybook`. Die Ports 5000/5001 (DSM-Anmeldung) nie ins
   Internet öffnen. WebDAV kennt keine Zwei-Faktor-Anmeldung, daher Passwort und Sperre.
7. **Zertifikat:** Das selbst signierte DSM-Zertifikat genügt. Fingerabdruck vorher am PC
   ansehen: Browser › `https://<IP des NAS>:5006` › Schloss › Zertifikat › SHA-256. In Waybook
   *Settings › NAS (WebDAV)*: `https://<IP des NAS>:5006/waybook`, Benutzer `waybook`,
   Passwort › *Save and test*; den angezeigten Fingerabdruck vergleichen und nur zu Hause
   vertrauen. Fragt die App später erneut, hat sich das Zertifikat geändert: erst prüfen, dann
   vertrauen. Ein Let's-Encrypt-Zertifikat (DDNS-Name) braucht kein Vertrauen in der App, dann
   aber immer über diesen Namen verbinden, sonst passt es nicht und jede Verlängerung fragt
   neu.
8. Beim ersten Verbinden fragt iOS nach dem Zugriff aufs lokale Netzwerk: erlauben.
9. **Fehlersuche:** Meldet Waybook „Benutzername oder Passwort abgelehnt“, zeigt ein Test ohne
   die App, ob das NAS selbst ablehnt (PC: `curl.exe`, iPhone: App *a-Shell*):
   `curl -i -u waybook -X PROPFIND -H "Depth: 0" https://<Adresse>/waybook`. Antwort
   `207 Multi-Status` = alles in Ordnung, `401 Unauthorized` = das NAS lehnt Benutzer oder
   Passwort ab. Im Protokoll des WebDAV Servers steht dann „authorization failure“ – so heißt
   dort auch ein falsches Passwort.

### Urlaub (Präsentationen)

- **Abwesenheiten planen:** *Settings › Time off* (oder im Wochen-Tab): Art, erster und letzter
  Tag. Nur Arbeitstage bekommen die Abwesenheit, Wochenenden und Feiertage bleiben frei. An
  diesen Tagen keine Dienstreise-Erkennung und keine Home-Office-Frage.
- **Urlaubsmodus:** *Today* › *Start holiday* (oder *Settings › Holidays*, oder auf der Uhr
  *Start holiday*). Solange er läuft, werden keine Dienstreisen erkannt und die
  Home-Office-Frage kommt nicht. Diktate und geschriebene Einträge landen im Tagebuch, nicht
  im Arbeitsprotokoll.
- **Strecke:** im Urlaub und an freien Tagen (Wochenende, Feiertag, Abwesenheit) zeichnet das
  iPhone die Strecke nur auf, solange du weiter als *Away from* (Standard 30 km) von zu Hause
  weg bist (blauer Pfeil oben). *Precise track* aus spart Akku (etwa 100 m statt 10 m).
- **Hinterher zum Urlaub machen:** *Settings › Holidays › Trips away* zeigt Ausflüge an freien
  Tagen der letzten 60 Tage; *Make holiday* macht daraus einen Urlaub mit Tagebuch, die
  Präsentation erst auf Wunsch. Wischen blendet einen Ausflug aus.
- **Fotos vom NAS** (z. B. Kamerabilder): *Settings › Holidays › Photos on the NAS* › Adresse
  des Fotoordners über WebDAV, z. B. `https://<NAS>:5006/photo` (freigegebener Ordner
  *photo*) oder `…/homes/<Name>/Photos` (persönlicher Bereich von Synology Photos). Ohne
  eigenen Benutzer gilt das Login der Sicherung: dann dem Benutzer `waybook` unter
  *Systemsteuerung › Freigegebener Ordner › photo › Bearbeiten › Berechtigungen*
  **Schreibgeschützt** geben (nie Lesen/Schreiben). Auf der Seite eines Urlaubs › *Photos on
  the NAS* › *Add folder* die Ordner wählen; Fotos und Videos aus der Urlaubszeit kommen dazu.
- Beim ersten *Create presentation* fragt iOS nach dem Zugriff auf Fotos: „Vollen Zugriff“
  oder ausgewählte Fotos. Fotos aus iCloud-Fotos werden dabei geladen; das dauert beim ersten
  Mal.
- Ergebnis: Ordner in *Dateien › Auf meinem iPhone › Waybook › Holidays* und eine ZIP-Datei
  daneben. *Save to backup folder* kopiert den Ordner nach `Waybook/holidays/<Name>/` auf dem
  NAS. Zum Ansehen `index.html` im Browser öffnen (PC, Fernseher-Browser, Tablet); Taste **S**
  oder *Diashow* startet die Diashow, Pfeiltasten blättern, **F** Vollbild, **Esc** zurück.
  Ohne Internet: Karten sind als Bilder dabei.

### 8. NFC-Sticker für Home-Office

Kurzbefehle-App › *Automation* › **+** › *NFC* › Sticker scannen › Aktion **Toggle Home Office**
(Waybook) › *Sofort ausführen*. Einmal antippen startet Home-Office, nochmal antippen beendet es.

## Danach

- **Neue Version:** pushen, nach `main` mergen, Workflow starten. Build-Nummer = UTC-Zeitstempel
  des Laufs (`yymmddHHMM`). Für externe Tester mit „Also give it to the external testers“
  (Schritt 6a).
- **Ablauf nach 90 Tagen:** TestFlight-Builds laufen ab; vorher den Workflow erneut starten.
- **Versionsnummer:** `MARKETING_VERSION` in `project.yml`.

## Wenn etwas schiefgeht

| Meldung | Ursache / Lösung |
|---|---|
| `Repository secret for … is missing` | Secret aus Schritt 4 fehlt in *diesem* Repository. |
| `No profiles for '…' were found` | Eine der drei Bundle-IDs aus Schritt 2 fehlt, oder der API-Schlüssel hat nicht die Rolle Admin. |
| `… doesn't include the com.apple.security.application-groups entitlement` | Bei der Watch-App oder den Widgets ist die App Group nicht angehakt/zugeordnet (Schritt 1–2). |
| `No suitable application records were found` | Schritt 3 fehlt oder die Bundle-ID passt nicht. |
| Uhr zeigt bei der Komplikation „Open Waybook once“ | App Group fehlt in der installierten App: Schritt 5 mit abgewähltem Upload ausführen und die Entitlements prüfen. |

## PC-Begleiter (Arbeits-PC)

Ohne Installation und ohne Adminrechte. Die Dateien entstehen bei jedem Push mit Änderungen
unter `companion/` im Workflow **Companion** (Actions › Lauf › *Artifacts*, 30 Tage
gespeichert):

- **Windows:** `waybook-companion-windows` › `Waybook.exe` in einen eigenen Ordner legen,
  starten. SmartScreen warnt bei unsignierten Programmen: *Weitere Informationen* › *Trotzdem
  ausführen*. Braucht die WebView2-Laufzeit (in Windows 10/11 enthalten).
- **Ubuntu 24.04:** `waybook-companion-ubuntu` › `Waybook.AppImage`, ausführbar machen
  (`chmod +x`). Fehlt FUSE (libfuse2), mit `./Waybook.AppImage --appimage-extract-and-run`
  starten.

Beim ersten Start trägt sich der Begleiter in den Autostart ein (abschaltbar unter
*Einstellungen*). Das Fenster schließen lässt ihn im Tray weiterlaufen; *Beenden* steht im
Tray-Menü. Daten: Windows `%APPDATA%\io.github.dionho.waybook.companion`, Ubuntu
`~/.local/share/io.github.dionho.waybook.companion`.

Kalender: *Kalender* › die angezeigte Frage kopieren, Microsoft 365 Copilot stellen, die
Antwort einfügen und *Antwort übernehmen*. Mit dem klassischen Outlook unter Windows geht
*Aus Outlook lesen* direkt (das neue Outlook lässt sich nicht lesen); sonst eine .ics- oder
CSV-Datei. Termine gelten für die 30-Minuten-Frage als beschrieben und gehen als
Beschreibungen mit ihren Zeiten ans iPhone (abschaltbar). Liest das iPhone den
Arbeitskalender schon selbst (*Meetings from Calendar*), kann man das abschalten; doppelt
landen Termine aber auch so nicht.

Karte: *Karte* zeigt die Arbeitsorte und Kunden vom iPhone auf OpenStreetMap (nur die
Kartenkacheln kommen aus dem Netz). Nadel ziehen verschiebt, Klick benennt um, Doppelklick
legt einen neuen Arbeitsort an; Änderungen gehen mit der nächsten Datei ans iPhone.

Themen (optional, GitHub Copilot über VS Code): aus demselben Workflow-Lauf das Artefakt
`waybook-copilot-bridge` laden, in VS Code *Erweiterungen › … › Aus VSIX installieren* und
`waybook-copilot-bridge.vsix` wählen. VS Code fragt beim ersten Mal, ob die Erweiterung
Copilot-Modelle nutzen darf. Im Begleiter *Themen*: Zeitraum wählen, prüfen, was gesendet
würde (nur Beschreibungen und Termintitel mit Zeiten), *Copilot in VS Code fragen* – oder
*Für M365 Copilot kopieren* und die Antwort einfügen. Die Vorschläge pro Eintrag lassen sich
ändern oder abwählen; übernommene Themen gehen mit dem nächsten Austausch ans iPhone. In
den Einstellungen abschaltbar.

Austausch mit dem iPhone über WLAN: im Begleiter *Austausch › Kopplungscode zeigen*, auf
dem iPhone *Settings › Exchange with PC* und den Code scannen. Das Protokoll des iPhones
kommt zum PC, die Korrekturen gehen zurück (verschlüsselt, ein Schritt), danach zeigt das
iPhone wie beim Datei-Import, was sich ändert. Windows fragt beim ersten Mal eventuell nach
der Firewall; auf einem verwalteten Arbeits-PC kann das blockiert sein. Ohne gemeinsames
Netz: *Korrekturen als QR-Codes zeigen* und den Scanner des iPhones davorhalten, bis alle
Codes gesammelt sind.

Austausch mit dem iPhone per Datei: iPhone *Settings › Export work log* → Datei an
den PC (Mail, OneDrive) → im Begleiter *Austausch › Arbeitsprotokoll wählen* oder aufs
Fenster ziehen. Zurück: *Datei fürs iPhone erstellen* (landet in `Dokumente/Waybook`) → ans
iPhone → *Settings › Import corrections*. Ab iPhone-Version 0.3.2 schadet doppeltes
Importieren nicht.
