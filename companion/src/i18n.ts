// English in code; German when the system language is German (the owner's).

const de: Record<string, string> = {
  "Days": "Tage",
  "Exchange": "Austausch",
  "Settings": "Einstellungen",
  "Tracking": "Aufzeichnung",
  "Active since {0}": "Aktiv seit {0}",
  "Idle": "Inaktiv",
  "Paused until {0}": "Pausiert bis {0}",
  "Not available on this desktop": "Auf diesem Desktop nicht verfügbar",
  "Pause 1 h": "1 Std. pausieren",
  "Resume": "Fortsetzen",
  "Phone {0} h · PC active {1} h": "iPhone {0} Std. · PC aktiv {1} Std.",
  "Today": "Heute",
  "Previous day": "Vorheriger Tag",
  "Next day": "Nächster Tag",
  "No phone log yet. Import one under Exchange to see the iPhone's entries next to the PC's activity.":
    "Noch kein iPhone-Protokoll. Unter Austausch importieren, dann stehen die Einträge des iPhones neben der PC-Aktivität.",
  "Entries": "Einträge",
  "Nothing recorded.": "Nichts aufgezeichnet.",
  "Work": "Arbeit",
  "Travel": "Reise",
  "Break": "Pause",
  "Private": "Privat",
  "detected": "erkannt",
  "confirmed": "bestätigt",
  "edited": "bearbeitet",
  "not sent yet": "noch nicht gesendet",
  "added here": "hier hinzugefügt",
  "Edit": "Bearbeiten",
  "Delete": "Löschen",
  "Confirm": "Bestätigen",
  "Add entry": "Eintrag hinzufügen",
  "PC activity": "PC-Aktivität",
  "PC active {0}–{1}, nothing on the iPhone.": "PC aktiv {0}–{1}, auf dem iPhone nichts.",
  "PC active {0}–{1} during a break on the iPhone.": "PC aktiv {0}–{1} während einer Pause auf dem iPhone.",
  "Goes to the iPhone as detected work unless you say otherwise.":
    "Geht als erkannte Arbeit ans iPhone, außer du entscheidest anders.",
  "Add as work": "Als Arbeit übernehmen",
  "Not work": "Keine Arbeit",
  "Make it work": "Als Arbeit übernehmen",
  "Keep the break": "Pause behalten",
  "Descriptions": "Beschreibungen",
  "What did you work on?": "Woran hast du gearbeitet?",
  "Add": "Hinzufügen",
  "Start": "Beginn",
  "End": "Ende",
  "Kind": "Art",
  "Label": "Thema",
  "Transport": "Verkehrsmittel",
  "I drove": "Selbst gefahren",
  "Save": "Sichern",
  "Cancel": "Abbrechen",
  "Running entries can only be changed on the iPhone.": "Laufende Einträge lassen sich nur auf dem iPhone ändern.",
  "From the iPhone": "Vom iPhone",
  "On the iPhone: Settings › Export work log, send the file to this PC (email, OneDrive), then choose it here or drop it onto this window.":
    "Auf dem iPhone: Einstellungen › Arbeitsprotokoll exportieren, die Datei an diesen PC schicken (E-Mail, OneDrive) und hier auswählen oder auf dieses Fenster ziehen.",
  "Choose work log…": "Arbeitsprotokoll wählen …",
  "Last imported {0}: {1} entries, {2} – {3}": "Zuletzt importiert {0}: {1} Einträge, {2} – {3}",
  "Imported {0} entries and {1} notes.": "{0} Einträge und {1} Notizen importiert.",
  "Line {0}: {1}": "Zeile {0}: {1}",
  "Back to the iPhone": "Zurück ans iPhone",
  "{0} changes and PC findings are waiting.": "{0} Änderungen und PC-Funde warten.",
  "Nothing new for the iPhone.": "Nichts Neues fürs iPhone.",
  "Create file for the iPhone": "Datei fürs iPhone erstellen",
  "Saved {0} lines to {1}": "{0} Zeilen gespeichert unter {1}",
  "Show in folder": "Im Ordner zeigen",
  "Copy text": "Text kopieren",
  "Copied.": "Kopiert.",
  "Send the file to the iPhone and open it there with Waybook (Settings › Import corrections). Sending it twice does no harm.":
    "Die Datei ans iPhone schicken und dort mit Waybook öffnen (Einstellungen › Korrekturen importieren). Doppelt senden schadet nicht.",
  "Last sent {0}.": "Zuletzt gesendet {0}.",
  "Ask what I'm working on": "Fragen, woran ich arbeite",
  "Minutes of activity before asking": "Minuten Aktivität bis zur Frage",
  "Minutes without input that end activity": "Minuten ohne Eingabe, die eine Aktivität beenden",
  "Shortest PC activity to propose (min)": "Kürzeste vorgeschlagene PC-Aktivität (Min.)",
  "Start with Windows / at login": "Mit Windows bzw. bei der Anmeldung starten",
  "Data folder": "Datenordner",
  "Activity source": "Aktivitätsquelle",
  "Nothing leaves this PC: activity, descriptions and the phone's log stay in the data folder.":
    "Nichts verlässt diesen PC: Aktivität, Beschreibungen und das iPhone-Protokoll bleiben im Datenordner.",
  "What are you working on?": "Woran arbeitest du?",
  "Later": "Später",
  "Closes by itself in {0} s": "Schließt sich in {0} s",
  "Last {0} days": "Letzte {0} Tage",
  "{0} to decide": "{0} zu entscheiden",
  "{0} detected": "{0} erkannt",
  "{0} not sent": "{0} nicht gesendet",
  "h": "Std.",
  "Notes": "Notizen",
  "Written at": "Geschrieben um",
  "Times like “the last half hour …, before that 2 hours …” are counted back from when it was written.":
    "Angaben wie „die letzte halbe Stunde …, davor 2 Stunden …“ zählen ab dem Zeitpunkt, zu dem sie geschrieben wurden.",
};

const german = navigator.language.toLowerCase().startsWith("de");

export function t(key: string, ...args: (string | number)[]): string {
  let s = (german && de[key]) || key;
  args.forEach((a, i) => {
    s = s.replace(`{${i}}`, String(a));
  });
  return s;
}

export const locale = german ? "de-DE" : "en-GB";
