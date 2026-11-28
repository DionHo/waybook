// Times arrive as wall-clock strings "2026-12-01T08:30:00" in the log's time zone.

import { locale } from "./i18n";

export const hm = (s: string | null) => (s ? s.slice(11, 16) : "…");

export const duration = (minutes: number) => `${Math.floor(minutes / 60)}:${String(minutes % 60).padStart(2, "0")}`;

export function minutesBetween(a: string, b: string): number {
  return Math.round((Date.parse(b) - Date.parse(a)) / 60000);
}

export function dayLabel(day: string): string {
  const d = new Date(`${day}T12:00:00`);
  return d.toLocaleDateString(locale, { weekday: "short", day: "numeric", month: "short" });
}

export function stamp(s: string | null): string {
  if (!s) return "";
  const d = new Date(s.length > 19 ? s : `${s}`);
  return `${d.toLocaleDateString(locale, { day: "numeric", month: "short" })}, ${d.toLocaleTimeString(locale, { hour: "2-digit", minute: "2-digit" })}`;
}

export function addDays(day: string, n: number): string {
  const d = new Date(`${day}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

/** "2026-12-01" + "08:30" → "2026-12-01T08:30:00"; an end before the start is the next day. */
export function combine(day: string, time: string, after?: string): string {
  let s = `${day}T${time}:00`;
  if (after && s <= after) s = `${addDays(day, 1)}T${time}:00`;
  return s;
}
