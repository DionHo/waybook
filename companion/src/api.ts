// Typed calls into the Rust side. Outside Tauri (a plain browser: development, screenshots)
// a small in-memory mock answers instead, see mock.ts.

import { mock } from "./mock";

export type Kind = "work" | "travel" | "break" | "private";

export interface Settings {
  promptMinutes: number;
  prompts: boolean;
  idleMinutes: number;
  minProposalMinutes: number;
  sendCalendar: boolean;
  llm: boolean;
}

export interface CalEvent {
  start: string;
  end: string;
  title: string;
  allDay: boolean;
  free: boolean;
}

export interface PlaceView {
  id: string;
  name: string;
  kind: "home" | "work-site" | "customer" | "private";
  lat: number | null;
  lon: number | null;
  radius: number | null;
  days: number;
  pending: boolean;
}

export interface PlaceInput {
  id: string;
  name: string;
  kind: string;
  lat: number | null;
  lon: number | null;
  radius: number | null;
}

export interface Overview {
  trackingSource: string;
  trackingAvailable: boolean;
  activeSince: string | null;
  pausedUntil: string | null;
  phoneExportedAt: string | null;
  phoneImportedAt: string | null;
  phoneRange: [string, string] | null;
  phoneEntries: number;
  pending: number;
  lastExport: string | null;
  timezone: string;
  today: string;
  settings: Settings;
  dataFolder: string;
}

export interface Entry {
  id: string;
  start: string;
  end: string | null;
  kind: Kind;
  at: string | null;
  placeName: string | null;
  transport: string | null;
  driver: boolean | null;
  label: string | null;
  state: "detected" | "confirmed" | "edited";
  source: string | null;
  origin: "phone" | "pc";
  pending: boolean;
}

export interface Proposal {
  start: string;
  end: string;
  kind: "gap" | "conflict" | "calendar";
  overlaps: string | null;
  title: string | null;
}

export interface Piece {
  start: string | null;
  end: string | null;
  text: string;
}

export interface NoteView {
  id: string | null;
  at: string;
  lang: string;
  text: string;
  origin: "phone" | "pc";
  /** The times the text refers to; empty for a plain note. */
  pieces: Piece[];
}

export interface DayView {
  day: string;
  entries: Entry[];
  proposals: Proposal[];
  notes: NoteView[];
  activity: [string, string][];
  events: CalEvent[];
  workedMinutes: number;
  pcMinutes: number;
}

export interface DaySummary {
  day: string;
  workedMinutes: number;
  pcMinutes: number;
  proposals: number;
  conflicts: number;
  detected: number;
  pending: number;
}

export interface EntryInput {
  id: string | null;
  start: string;
  end: string;
  kind: Kind;
  at: string | null;
  label: string | null;
  transport: string | null;
  driver: boolean | null;
}

export interface Issue {
  line: number;
  message: string;
}

export const inTauri = "__TAURI_INTERNALS__" in window;

async function call<T>(cmd: string, args?: Record<string, unknown>): Promise<T> {
  if (inTauri) {
    const { invoke } = await import("@tauri-apps/api/core");
    return invoke<T>(cmd, args);
  }
  return mock(cmd, args ?? {}) as Promise<T>;
}

export const api = {
  overview: () => call<Overview>("overview"),
  day: (day: string) => call<DayView>("day", { day }),
  days: (last: string, count: number) => call<DaySummary[]>("days", { last, count }),
  importPhoneLog: (text: string) => call<{ entries: number; notes: number; issues: Issue[] }>("import_phone_log", { text }),
  saveEntry: (entry: EntryInput) => call<string>("save_entry", { entry }),
  deleteEntry: (id: string) => call<void>("delete_entry", { id }),
  confirmEntries: (ids: string[]) => call<void>("confirm_entries", { ids }),
  acceptProposal: (start: string, end: string, label: string | null) => call<string>("accept_proposal", { start, end, label }),
  dismissProposal: (start: string, end: string) => call<void>("dismiss_proposal", { start, end }),
  addNote: (text: string, at: string | null) => call<string>("add_note", { text, at }),
  recentDescriptions: () => call<string[]>("recent_descriptions"),
  exportLog: () => call<{ text: string; count: number; fileName: string }>("export_log"),
  saveExport: (fileName: string, text: string) => call<string>("save_export", { fileName, text }),
  showInFolder: (path: string) => call<void>("show_in_folder", { path }),
  readTextFile: (path: string) => call<string>("read_text_file", { path }),
  pauseTracking: (minutes: number) => call<void>("pause_tracking", { minutes }),
  resumeTracking: () => call<void>("resume_tracking"),
  saveSettings: (settings: Settings) => call<void>("save_settings", { settings }),
  promptLater: () => call<void>("prompt_later"),
  openMain: () => call<void>("open_main"),
  calendarImport: (text: string, from: string | null, to: string | null) =>
    call<{ count: number; from: string | null; to: string | null; issues: Issue[] }>("calendar_import", { text, from, to }),
  calendarOutlook: (from: string, to: string) =>
    call<{ count: number; from: string | null; to: string | null; issues: Issue[] }>("calendar_outlook", { from, to }),
  calendarEvents: (from: string, to: string) => call<CalEvent[]>("calendar_events", { from, to }),
  places: () => call<PlaceView[]>("places"),
  exchangeStart: () => call<{ code: string; url: string }>("exchange_start"),
  exchangeStop: () => call<void>("exchange_stop"),
  exportQr: () => call<string[]>("export_qr"),
  labelsPrepare: (from: string, to: string) =>
    call<{ prompt: string; items: { n: number; kind: string; start: string; end: string; text: string }[] }>("labels_prepare", { from, to }),
  labelsAsk: (prompt: string) => call<{ text: string; model: string }>("labels_ask", { prompt }),
  labelsSuggest: (from: string, to: string, answer: string) => call<unknown[]>("labels_suggest", { from, to, answer }),
  labelsApply: (changes: { id: string; label: string }[]) => call<number>("labels_apply", { changes }),
  savePlace: (place: PlaceInput) => call<string>("save_place", { place }),
};

/** Calls `cb` whenever the Rust side reports a change or new activity. */
export async function onChange(cb: () => void): Promise<() => void> {
  if (!inTauri) return () => {};
  const { listen } = await import("@tauri-apps/api/event");
  const a = await listen("changed", cb);
  const b = await listen("activity", cb);
  return () => {
    a();
    b();
  };
}
