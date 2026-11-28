// A stand-in for the Rust side when the UI runs in a plain browser (development and the CI
// screenshots): one demo day that matches the Rust merge tests, kept in memory.

import type { CalEvent, DayView, Entry, NoteView, Overview, PlaceView, Proposal, Settings } from "./api";

const today = "2026-12-01";
let settings: Settings = { promptMinutes: 30, prompts: true, idleMinutes: 5, minProposalMinutes: 10, sendCalendar: true, llm: true };

const entries: Entry[] = [
  { id: "sa", start: `${today}T08:00:00`, end: `${today}T12:00:00`, kind: "work", at: "office", placeName: "Office",
    transport: null, driver: null, label: null, state: "detected", source: null, origin: "phone", pending: false },
  { id: "sb", start: `${today}T12:00:00`, end: `${today}T12:45:00`, kind: "break", at: "office", placeName: "Office",
    transport: null, driver: null, label: null, state: "detected", source: null, origin: "phone", pending: false },
  { id: "sc", start: `${today}T12:45:00`, end: `${today}T16:30:00`, kind: "work", at: "office", placeName: "Office",
    transport: null, driver: null, label: "Prüfstand 3", state: "edited", source: null, origin: "phone", pending: true },
];
let proposals: Proposal[] = [
  { start: `${today}T07:40:00`, end: `${today}T08:00:00`, kind: "gap", overlaps: null, title: null },
  { start: `${today}T12:10:00`, end: `${today}T12:40:00`, kind: "conflict", overlaps: "sb", title: null },
  { start: `${today}T17:00:00`, end: `${today}T17:45:00`, kind: "calendar", overlaps: null, title: "Abstimmung Lieferant (Teams)" },
  { start: `${today}T19:00:00`, end: `${today}T19:50:00`, kind: "gap", overlaps: null, title: null },
];
const events: CalEvent[] = [
  { start: `${today}T09:00:00`, end: `${today}T10:00:00`, title: "Jour fixe Prüfstand", allDay: false, free: false },
  { start: `${today}T14:00:00`, end: `${today}T15:30:00`, title: "Design-Review Prüfstand 3", allDay: false, free: false },
  { start: `${today}T17:00:00`, end: `${today}T17:45:00`, title: "Abstimmung Lieferant (Teams)", allDay: false, free: false },
];
const places: PlaceView[] = [
  { id: "office", name: "Office", kind: "work-site", lat: 52.3759, lon: 9.732, radius: 150, days: 14, pending: false },
  { id: "cust-wob", name: "Customer Wolfsburg", kind: "customer", lat: 52.4231, lon: 10.7865, radius: 200, days: 3, pending: false },
  { id: "site-b", name: "Site B", kind: "work-site", lat: 52.3301, lon: 9.8012, radius: 120, days: 1, pending: true },
  { id: "home", name: "Home", kind: "home", lat: null, lon: null, radius: null, days: 6, pending: false },
];
const notes: NoteView[] = [
  { id: "na", at: `${today}T09:00:00`, lang: "de", text: "Prüfstand-Auswertung mit Lieferant", origin: "phone", pieces: [] },
  { id: "nb", at: `${today}T16:30:00`, lang: "de", origin: "phone",
    text: "Die letzte halbe Stunde Angebot geschrieben, davor 2 Stunden Prüfstand 3 kalibriert",
    pieces: [{ start: `${today}T14:00:00`, end: `${today}T16:00:00`, text: "Prüfstand 3 kalibriert" },
             { start: `${today}T16:00:00`, end: `${today}T16:30:00`, text: "Angebot geschrieben" }] },
  { id: "pc1", at: `${today}T19:50:00`, lang: "de", text: "Die letzte Stunde Angebot Kunde Wolfsburg geprüft", origin: "pc",
    pieces: [{ start: `${today}T18:50:00`, end: `${today}T19:50:00`, text: "Angebot Kunde Wolfsburg geprüft" }] },
];
const activity: [string, string][] = [
  [`${today}T07:40:00`, `${today}T08:30:00`], [`${today}T09:05:00`, `${today}T11:50:00`],
  [`${today}T12:10:00`, `${today}T12:40:00`], [`${today}T13:00:00`, `${today}T16:20:00`],
  [`${today}T19:00:00`, `${today}T19:50:00`],
];

function dayView(day: string): DayView {
  if (day !== today) return { day, entries: [], proposals: [], notes: [], activity: [], events: [], workedMinutes: 0, pcMinutes: 0 };
  return { day, entries, proposals, notes, activity, events, workedMinutes: 465, pcMinutes: 425 };
}

function overview(): Overview {
  return {
    trackingSource: "GNOME", trackingAvailable: true, activeSince: `${today}T19:00:00`, pausedUntil: null,
    phoneExportedAt: "2026-12-01T20:00:00+01:00", phoneImportedAt: `${today}T20:05:00`, phoneRange: ["2026-11-30", today],
    phoneEntries: 9, pending: entries.filter((e) => e.pending).length + proposals.filter((p) => p.kind === "gap").length,
    lastExport: "2026-11-30T17:10:00", timezone: "Europe/Berlin", today, settings,
    dataFolder: "~/.local/share/io.github.dionho.waybook.companion",
  };
}

export async function mock(cmd: string, a: Record<string, unknown>): Promise<unknown> {
  switch (cmd) {
    case "overview": return overview();
    case "day": return dayView(a.day as string);
    case "days": {
      const out = [];
      for (let i = 0; i < (a.count as number); i++) {
        const d = new Date(`${a.last}T12:00:00Z`);
        d.setUTCDate(d.getUTCDate() - i);
        const day = d.toISOString().slice(0, 10);
        const v = dayView(day);
        const weekend = [0, 6].includes(d.getUTCDay());
        out.push({ day, workedMinutes: v.workedMinutes || (weekend || i > 6 ? 0 : 455 - i * 7), pcMinutes: v.pcMinutes || (weekend || i > 6 ? 0 : 400 - i * 11),
                   proposals: v.proposals.filter((p) => p.kind === "gap").length, conflicts: v.proposals.filter((p) => p.kind === "conflict").length,
                   detected: v.entries.filter((e) => e.state === "detected").length, pending: v.entries.filter((e) => e.pending).length });
      }
      return out;
    }
    case "recent_descriptions": return ["Angebot Kunde Wolfsburg geprüft", "Prüfstand-Auswertung mit Lieferant", "Design review Prüfstand 3", "Mails"];
    case "accept_proposal": case "dismiss_proposal":
      proposals = proposals.filter((p) => p.start !== a.start);
      return "pc2";
    case "export_log": return { text: "# waybook log v1\n", count: 3, fileName: "waybook-pc-2026-12-01-2105.log" };
    case "save_export": return `~/Documents/Waybook/${a.fileName}`;
    case "import_phone_log": return { entries: 9, notes: 2, issues: [] };
    case "save_settings": settings = a.settings as Settings; return null;
    case "calendar_events": return events;
    case "calendar_import": return { count: 3, from: a.from, to: a.to, issues: [] };
    case "calendar_outlook": throw "Reading Outlook works only on Windows with classic Outlook.";
    case "places": return places;
    case "labels_prepare": return {
      prompt: "Ordne Arbeitszeit Themen zu. Unten stehen nummerierte Beschreibungen und Termine.\nFasse sie zu wenigen kurzen Themen zusammen (2–4 Wörter, z. B. Projekt, Kunde oder Tätigkeit).\nAntworte nur mit JSON in dieser Form: {\"labels\":[{\"label\":\"Thema\",\"items\":[1,2]}]}\nJede Nummer höchstens einmal; Nummern ohne erkennbares Thema weglassen.\nBisher verwendete Themen (gern wiederverwenden): Prüfstand 3\n\n1. [Tue 01.12. 08:30–09:00] Prüfstand-Auswertung mit Lieferant\n2. [Tue 01.12. 09:00–10:00, Termin] Jour fixe Prüfstand\n3. [Tue 01.12. 14:00–16:00] Prüfstand 3 kalibriert\n4. [Tue 01.12. 16:00–16:30] Angebot geschrieben\n5. [Tue 01.12. 18:50–19:50] Angebot Kunde Wolfsburg geprüft",
      items: [1, 2, 3, 4, 5].map((n) => ({ n, kind: "note", start: "", end: "", text: "" })) };
    case "labels_suggest": return [
      { entryId: "sa", start: `${today}T08:00:00`, end: `${today}T12:00:00`, kind: "work", current: null, label: "Prüfstand 3", minutes: 90 },
      { entryId: "pc2", start: `${today}T19:00:00`, end: `${today}T19:50:00`, kind: "work", current: null, label: "Angebot Wolfsburg", minutes: 50 },
    ];
    case "labels_ask": throw "VS Code with the Waybook extension isn't running. Start VS Code, or copy the text for M365 Copilot.";
    case "exchange_start": return { code: "WBX1 http://192.168.178.24:51734 DFRRQDavAFTF_Sevz4PsK_rYQmbMxIrjAZZpyEJy3wE 0123456789abcdef0123456789abcdef", url: "http://192.168.178.24:51734" };
    case "export_qr": return Array.from({ length: 4 }, (_, i) => `WB1:a1b2c3:${i + 1}:4:${"IyB3YXlib29rIGxvZyB2MQo".repeat(25)}`);
    case "save_place": return "pc1";
    default: return null;
  }
}
