import { useCallback, useEffect, useState } from "preact/hooks";
import type { DayView, Entry, EntryInput, Kind, Overview, Proposal } from "./api";
import { api, inTauri, onChange } from "./api";
import { CalendarPane } from "./calendar";
import { addDays, combine, dayLabel, duration, hm, minutesBetween, stamp } from "./format";
import { t } from "./i18n";
import { MapPane } from "./map";
import { QrSequence, WifiExchange } from "./qr";
import { TopicsPane } from "./topics";

type Tab = "days" | "calendar" | "topics" | "map" | "exchange" | "settings";
const tabs: Tab[] = ["days", "calendar", "topics", "map", "exchange", "settings"];
const tabName: Record<Tab, string> = { days: "Days", calendar: "Calendar", topics: "Topics", map: "Map", exchange: "Exchange", settings: "Settings" };

const kindName: Record<Kind, string> = { work: "Work", travel: "Travel", break: "Break", private: "Private" };

/** Screenshots open a tab with ?tab=calendar|map|exchange|settings. */
function initialTab(): Tab {
  const tab = new URLSearchParams(location.search).get("tab") as Tab | null;
  return tab && tabs.includes(tab) ? tab : "days";
}

export function App() {
  const [tab, setTab] = useState<Tab>(initialTab());
  const [ov, setOv] = useState<Overview | null>(null);
  const [version, setVersion] = useState(0);
  const [dropped, setDropped] = useState<string | null>(null);
  const refresh = useCallback(() => setVersion((v) => v + 1), []);

  useEffect(() => {
    api.overview().then(setOv);
  }, [version]);

  useEffect(() => {
    let off = () => {};
    onChange(refresh).then((f) => (off = f));
    return () => off();
  }, [refresh]);

  // A work log dropped anywhere on the window is imported.
  useEffect(() => {
    if (!inTauri) return;
    let off = () => {};
    import("@tauri-apps/api/webview").then(async ({ getCurrentWebview }) => {
      off = await getCurrentWebview().onDragDropEvent(async (event) => {
        if (event.payload.type !== "drop" || event.payload.paths.length === 0) return;
        const text = await api.readTextFile(event.payload.paths[0]);
        setDropped(text);
        setTab("exchange");
      });
    });
    return () => off();
  }, []);

  if (!ov) return null;
  return (
    <div class="app">
      <header class="top">
        <h1>Waybook</h1>
        <nav>
          {tabs.map((x) => (
            <button class={tab === x ? "tab active" : "tab"} onClick={() => setTab(x)}>
              {t(tabName[x])}
              {x === "exchange" && ov.pending > 0 && <span class="badge">{ov.pending}</span>}
            </button>
          ))}
        </nav>
        <TrackingStatus ov={ov} onChange={refresh} />
      </header>
      <main>
        {tab === "days" && <Days ov={ov} version={version} onChange={refresh} />}
        {tab === "calendar" && <CalendarPane ov={ov} version={version} onChange={refresh} />}
        {tab === "map" && <MapPane version={version} onChange={refresh} />}
        {tab === "topics" && <TopicsPane ov={ov} onChange={refresh} />}
        {tab === "exchange" && <Exchange ov={ov} onChange={refresh} dropped={dropped} onDroppedUsed={() => setDropped(null)} />}
        {tab === "settings" && <SettingsPane ov={ov} onChange={refresh} />}
      </main>
    </div>
  );
}

function TrackingStatus({ ov, onChange }: { ov: Overview; onChange: () => void }) {
  let text: string;
  let cls = "status";
  if (ov.pausedUntil) {
    text = t("Paused until {0}", hm(ov.pausedUntil));
    cls += " paused";
  } else if (!ov.trackingAvailable) {
    text = t("Not available on this desktop");
    cls += " off";
  } else if (ov.activeSince) {
    text = t("Active since {0}", hm(ov.activeSince));
    cls += " on";
  } else {
    text = t("Idle");
  }
  return (
    <div class={cls}>
      <span class="dot" />
      <span>{text}</span>
      {ov.pausedUntil ? (
        <button class="small" onClick={() => api.resumeTracking().then(onChange)}>{t("Resume")}</button>
      ) : (
        <button class="small" onClick={() => api.pauseTracking(60).then(onChange)}>{t("Pause 1 h")}</button>
      )}
    </div>
  );
}

// MARK: days

function Days({ ov, version, onChange }: { ov: Overview; version: number; onChange: () => void }) {
  const [day, setDay] = useState(ov.today);
  const [summaries, setSummaries] = useState<Awaited<ReturnType<typeof api.days>>>([]);
  useEffect(() => {
    api.days(ov.today, 14).then(setSummaries);
  }, [ov.today, version]);

  return (
    <div class="days">
      <aside class="day-list" aria-label={t("Last {0} days", 14)}>
        {summaries.map((s) => {
          const open = s.proposals + s.conflicts;
          return (
            <button class={s.day === day ? "day-item active" : "day-item"} onClick={() => setDay(s.day)}>
              <span class="day-name">{s.day === ov.today ? t("Today") : dayLabel(s.day)}</span>
              <span class="day-hours">{s.workedMinutes > 0 ? duration(s.workedMinutes) : ""}</span>
              <span class="day-flags">
                {open > 0 && <span class="pill warn">{t("{0} to decide", open)}</span>}
                {s.detected > 0 && <span class="pill dashed">{t("{0} detected", s.detected)}</span>}
                {s.pending > 0 && <span class="pill">{t("{0} not sent", s.pending)}</span>}
              </span>
            </button>
          );
        })}
      </aside>
      <DayDetail ov={ov} day={day} version={version} onChange={onChange} onDay={setDay} />
    </div>
  );
}

function DayDetail({ ov, day, version, onChange, onDay }: {
  ov: Overview; day: string; version: number; onChange: () => void; onDay: (d: string) => void;
}) {
  const [view, setView] = useState<DayView | null>(null);
  const [editing, setEditing] = useState<EntryInput | null>(null);
  const [note, setNote] = useState("");
  const [noteTime, setNoteTime] = useState("17:00");
  useEffect(() => {
    api.day(day).then((v) => {
      setView(v);
      // A past day's descriptions default to the end of its last activity.
      const ends = [...v.entries.map((e) => e.end), ...v.activity.map(([, e]) => e)].filter(Boolean) as string[];
      const last = ends.filter((e) => e.slice(0, 10) === day).sort().pop();
      setNoteTime(last ? hm(last) : "17:00");
    });
  }, [day, version]);
  if (!view) return null;

  const detected = view.entries.filter((e) => e.state === "detected" && e.end);
  const newEntry = (): EntryInput => ({
    id: null, start: `${day}T09:00:00`, end: `${day}T10:00:00`, kind: "work", at: null, label: null, transport: null, driver: null,
  });
  const edit = (e: Entry) => setEditing({
    id: e.id, start: e.start, end: e.end ?? e.start, kind: e.kind, at: e.at, label: e.label, transport: e.transport, driver: e.driver,
  });

  return (
    <section class="day">
      <div class="day-head">
        <button class="icon" aria-label={t("Previous day")} onClick={() => onDay(addDays(day, -1))}>‹</button>
        <h2>{dayLabel(day)}</h2>
        <button class="icon" aria-label={t("Next day")} disabled={day >= ov.today} onClick={() => onDay(addDays(day, 1))}>›</button>
        <span class="muted">{t("Phone {0} h · PC active {1} h", duration(view.workedMinutes), duration(view.pcMinutes))}</span>
      </div>
      <TimelineBar view={view} />

      {!ov.phoneImportedAt && <p class="hint">{t("No phone log yet. Import one under Exchange to see the iPhone's entries next to the PC's activity.")}</p>}

      {view.proposals.length > 0 && (
        <div class="card proposals">
          <h3>{t("To decide")}</h3>
          {view.proposals.map((p) => <ProposalRow p={p} onChange={onChange} />)}
          <p class="muted small">{t("PC activity goes to the iPhone as detected work unless you say otherwise; meetings only if you were there.")}</p>
        </div>
      )}

      <div class="card">
        <div class="card-head">
          <h3>{t("Entries")}</h3>
          {detected.length > 0 && (
            <button class="small" onClick={() => api.confirmEntries(detected.map((e) => e.id)).then(onChange)}>
              {t("Confirm")} ({detected.length})
            </button>
          )}
        </div>
        {view.entries.length === 0 && <p class="muted">{t("Nothing recorded.")}</p>}
        <ul class="entries">
          {view.entries.map((e) => (
            <li class={`entry kind-${e.kind} ${e.state === "detected" ? "detected" : ""}`}>
              <span class="time">{hm(e.start)}–{hm(e.end)}</span>
              <span class="what">
                <strong>{t(kindName[e.kind])}</strong>
                {e.placeName && <span> · {e.placeName}</span>}
                {e.transport && <span> · {e.transport}</span>}
                {e.label && <span class="label">{e.label}</span>}
              </span>
              <span class="tags">
                <span class={`pill ${e.state === "detected" ? "dashed" : ""}`}>{t(e.state)}</span>
                {e.origin === "pc" && <span class="pill">{t("added here")}</span>}
                {e.pending && <span class="pill accent">{t("not sent yet")}</span>}
              </span>
              <span class="actions">
                {e.end ? (
                  <>
                    <button class="small" onClick={() => edit(e)}>{t("Edit")}</button>
                    <button class="small danger" onClick={() => api.deleteEntry(e.id).then(onChange)}>{t("Delete")}</button>
                  </>
                ) : (
                  <span class="muted small">{t("Running entries can only be changed on the iPhone.")}</span>
                )}
              </span>
            </li>
          ))}
        </ul>
        <button onClick={() => setEditing(newEntry())}>{t("Add entry")}</button>
      </div>

      {view.events.length > 0 && (
        <div class="card">
          <h3>{t("Calendar")}</h3>
          <ul class="notes cal-list">
            {view.events.map((e) => (
              <li class={e.free || e.allDay ? "muted" : ""}>
                <span class="time">{e.allDay ? t("all day") : `${hm(e.start)}–${hm(e.end)}`}</span>
                <span>{e.title}</span>
              </li>
            ))}
          </ul>
        </div>
      )}

      <div class="card">
        <h3>{t("Descriptions")}</h3>
        <ul class="notes">
          {view.notes.map((n) => (
            <li>
              <span class="time">{hm(n.at)}</span>
              <span class="note-text">
                „{n.text}“
                {n.pieces.map((p) => (
                  <span class="piece">{p.start ? hm(p.start) : ""}–{hm(p.end)} {p.text}</span>
                ))}
              </span>
              {n.origin === "pc" && <span class="pill">PC</span>}
            </li>
          ))}
        </ul>
        <form class="inline" onSubmit={(ev) => {
          ev.preventDefault();
          if (!note.trim()) return;
          // Today: the moment of writing. A past day: the time the text speaks from, so
          // "die letzte Stunde …" lands where it belongs.
          const at = day === ov.today ? null : `${day}T${noteTime}:00`;
          api.addNote(note, at).then(() => { setNote(""); onChange(); });
        }}>
          <input value={note} placeholder={t("What did you work on?")} onInput={(e) => setNote((e.target as HTMLInputElement).value)} />
          {day !== ov.today && (
            <input type="time" class="time-input" aria-label={t("Written at")} value={noteTime}
                   onInput={(e) => setNoteTime((e.target as HTMLInputElement).value)} />
          )}
          <button type="submit">{t("Add")}</button>
        </form>
        <p class="muted small">{t("Times like “the last half hour …, before that 2 hours …” are counted back from when it was written.")}</p>
      </div>

      {editing && <EntryEditor day={day} entry={editing} onClose={() => setEditing(null)} onSaved={() => { setEditing(null); onChange(); }} />}
    </section>
  );
}

function ProposalRow({ p, onChange }: { p: Proposal; onChange: () => void }) {
  const text = p.kind === "gap" ? t("PC active {0}–{1}, nothing on the iPhone.", hm(p.start), hm(p.end))
    : p.kind === "conflict" ? t("PC active {0}–{1} during a break on the iPhone.", hm(p.start), hm(p.end))
    : t("Meeting “{0}” {1}–{2}: nothing on the iPhone or the PC.", p.title ?? "", hm(p.start), hm(p.end));
  const accept = p.kind === "gap" ? t("Add as work") : p.kind === "conflict" ? t("Make it work") : t("I was there");
  const reject = p.kind === "gap" ? t("Not work") : p.kind === "conflict" ? t("Keep the break") : t("Not there");
  return (
    <div class={`proposal ${p.kind}`}>
      <span>
        {text}
        <span class="muted"> ({duration(minutesBetween(p.start, p.end))} {t("h")})</span>
      </span>
      <span class="actions">
        <button class="small primary" onClick={() => api.acceptProposal(p.start, p.end, p.title).then(onChange)}>{accept}</button>
        <button class="small" onClick={() => api.dismissProposal(p.start, p.end).then(onChange)}>{reject}</button>
      </span>
    </div>
  );
}

/** Phone entries on top, the PC's activity below, 06:00 to 22:00 (wider if needed). */
function TimelineBar({ view }: { view: DayView }) {
  const toMin = (s: string) => {
    if (s.slice(0, 10) !== view.day) return s.slice(0, 10) < view.day ? 0 : 24 * 60;
    return Number(s.slice(11, 13)) * 60 + Number(s.slice(14, 16));
  };
  const meetings = view.events.filter((e) => !e.allDay && !e.free);
  const all = [...view.entries.map((e) => [e.start, e.end ?? e.start]), ...view.activity, ...meetings.map((e) => [e.start, e.end])];
  const from = Math.min(6 * 60, ...all.map(([s]) => Math.floor(toMin(s) / 60) * 60));
  const to = Math.max(22 * 60, ...all.map(([, e]) => Math.ceil(toMin(e) / 60) * 60));
  const pos = (s: string, e: string) => {
    const a = toMin(s), b = Math.max(toMin(e), a + 2);
    return { left: `${((a - from) / (to - from)) * 100}%`, width: `${((b - a) / (to - from)) * 100}%` };
  };
  const hours = [];
  for (let h = from / 60; h <= to / 60; h += 2) hours.push(h);
  return (
    <div class="timeline" aria-hidden="true">
      <div class="lane">
        <span class="lane-label">iPhone</span>
        <div class="track">
          {view.entries.map((e) => <div class={`block kind-${e.kind} ${e.state === "detected" ? "detected" : ""}`} style={pos(e.start, e.end ?? e.start)} />)}
        </div>
      </div>
      {meetings.length > 0 && (
        <div class="lane">
          <span class="lane-label">{t("Calendar")}</span>
          <div class="track">
            {meetings.map((e) => <div class="block meeting" title={`${hm(e.start)}–${hm(e.end)} ${e.title}`} style={pos(e.start, e.end)} />)}
          </div>
        </div>
      )}
      <div class="lane">
        <span class="lane-label">{t("Notes")}</span>
        <div class="track">
          {view.notes.flatMap((n) => n.pieces).filter((p) => p.start && p.end).map((p) => (
            <div class="block described" title={p.text} style={pos(p.start!, p.end!)} />
          ))}
          {view.notes.filter((n) => n.pieces.length === 0).map((n) => <div class="block note-dot" title={n.text} style={pos(n.at, n.at)} />)}
        </div>
      </div>
      <div class="lane">
        <span class="lane-label">PC</span>
        <div class="track">
          {view.activity.map(([s, e]) => <div class="block pc" style={pos(s, e)} />)}
          {view.proposals.map((p) => <div class={`block proposal-mark ${p.kind}`} style={pos(p.start, p.end)} />)}
        </div>
      </div>
      <div class="hours">
        {hours.map((h) => <span style={{ left: `${((h * 60 - from) / (to - from)) * 100}%` }}>{String(h).padStart(2, "0")}</span>)}
      </div>
    </div>
  );
}

function EntryEditor({ day, entry, onClose, onSaved }: {
  day: string; entry: EntryInput; onClose: () => void; onSaved: () => void;
}) {
  const [draft, setDraft] = useState(entry);
  const [error, setError] = useState<string | null>(null);
  const startDay = draft.start.slice(0, 10) || day;
  const set = (patch: Partial<EntryInput>) => setDraft({ ...draft, ...patch });
  const save = async () => {
    try {
      await api.saveEntry(draft);
      onSaved();
    } catch (e) {
      setError(String(e));
    }
  };
  return (
    <div class="modal" role="dialog" aria-modal="true" onKeyDown={(e) => e.key === "Escape" && onClose()}>
      <form class="card editor" onSubmit={(e) => { e.preventDefault(); save(); }}>
        <h3>{entry.id ? t("Edit") : t("Add entry")} · {dayLabel(startDay)}</h3>
        <label>{t("Start")}
          <input type="time" required value={hm(draft.start)} onInput={(e) => {
            const start = combine(startDay, (e.target as HTMLInputElement).value);
            set({ start, end: combine(startDay, hm(draft.end), start) });
          }} />
        </label>
        <label>{t("End")}
          <input type="time" required value={hm(draft.end)} onInput={(e) => set({ end: combine(startDay, (e.target as HTMLInputElement).value, draft.start) })} />
        </label>
        <label>{t("Kind")}
          <select value={draft.kind} onChange={(e) => set({ kind: (e.target as HTMLSelectElement).value as Kind })}>
            {(Object.keys(kindName) as Kind[]).map((k) => <option value={k}>{t(kindName[k])}</option>)}
          </select>
        </label>
        {draft.kind === "travel" && (
          <label>{t("Transport")}
            <select value={draft.transport ?? ""} onChange={(e) => set({ transport: (e.target as HTMLSelectElement).value || null })}>
              <option value="">–</option>
              {["car", "train", "plane", "bus", "bike", "walk", "other"].map((m) => <option value={m}>{m}</option>)}
            </select>
          </label>
        )}
        {draft.kind === "travel" && draft.transport === "car" && (
          <label class="check">
            <input type="checkbox" checked={draft.driver === true} onChange={(e) => set({ driver: (e.target as HTMLInputElement).checked })} />
            {t("I drove")}
          </label>
        )}
        <label>{t("Label")}
          <input value={draft.label ?? ""} onInput={(e) => set({ label: (e.target as HTMLInputElement).value })} />
        </label>
        {error && <p class="error">{error}</p>}
        <div class="row end">
          <button type="button" onClick={onClose}>{t("Cancel")}</button>
          <button type="submit" class="primary">{t("Save")}</button>
        </div>
      </form>
    </div>
  );
}

// MARK: exchange

function Exchange({ ov, onChange, dropped, onDroppedUsed }: {
  ov: Overview; onChange: () => void; dropped: string | null; onDroppedUsed: () => void;
}) {
  const [result, setResult] = useState<string | null>(null);
  const [issues, setIssues] = useState<{ line: number; message: string }[]>([]);
  const [saved, setSaved] = useState<{ path: string; text: string; count: number } | null>(null);
  const [copied, setCopied] = useState(false);

  const importText = async (text: string) => {
    try {
      const r = await api.importPhoneLog(text);
      setResult(t("Imported {0} entries and {1} notes.", r.entries, r.notes));
      setIssues(r.issues);
      onChange();
    } catch (e) {
      setResult(String(e));
      setIssues([]);
    }
  };

  useEffect(() => {
    if (dropped) {
      importText(dropped);
      onDroppedUsed();
    }
  }, [dropped]);

  const exportNow = async () => {
    const r = await api.exportLog();
    const path = await api.saveExport(r.fileName, r.text);
    setSaved({ path, text: r.text, count: r.count });
    setCopied(false);
    onChange();
  };

  return (
    <div class="exchange">
      <div class="card">
        <h3>{t("From the iPhone")}</h3>
        <p>{t("On the iPhone: Settings › Export work log, send the file to this PC (email, OneDrive), then choose it here or drop it onto this window.")}</p>
        <label class="button">
          {t("Choose work log…")}
          <input type="file" accept=".log,.txt,text/plain" hidden onChange={async (e) => {
            const file = (e.target as HTMLInputElement).files?.[0];
            if (file) await importText(await file.text());
            (e.target as HTMLInputElement).value = "";
          }} />
        </label>
        {ov.phoneImportedAt && ov.phoneRange && (
          <p class="muted">{t("Last imported {0}: {1} entries, {2} – {3}", stamp(ov.phoneImportedAt), ov.phoneEntries,
                               dayLabel(ov.phoneRange[0]), dayLabel(ov.phoneRange[1]))}</p>
        )}
        {result && <p class="result">{result}</p>}
        {issues.length > 0 && (
          <ul class="issues">{issues.map((i) => <li>{t("Line {0}: {1}", i.line, i.message)}</li>)}</ul>
        )}
      </div>

      <div class="card">
        <h3>{t("Back to the iPhone")}</h3>
        <p>{ov.pending > 0 ? t("{0} changes and PC findings are waiting.", ov.pending) : t("Nothing new for the iPhone.")}</p>
        <button class="primary" onClick={exportNow}>{t("Create file for the iPhone")}</button>
        {saved && (
          <div class="saved">
            <p>{t("Saved {0} lines to {1}", saved.count, saved.path)}</p>
            <div class="row">
              <button class="small" onClick={() => api.showInFolder(saved.path)}>{t("Show in folder")}</button>
              <button class="small" onClick={async () => { await navigator.clipboard.writeText(saved.text); setCopied(true); }}>{t("Copy text")}</button>
              {copied && <span class="muted small">{t("Copied.")}</span>}
            </div>
          </div>
        )}
        <p class="muted small">{t("Send the file to the iPhone and open it there with Waybook (Settings › Import corrections). Sending it twice does no harm.")}</p>
        {ov.lastExport && <p class="muted small">{t("Last sent {0}.", stamp(ov.lastExport))}</p>}
      </div>

      <WifiExchange onChange={onChange} />
      <QrSequence onChange={onChange} />
    </div>
  );
}

// MARK: settings

function SettingsPane({ ov, onChange }: { ov: Overview; onChange: () => void }) {
  const [s, setS] = useState(ov.settings);
  const [autostart, setAutostart] = useState<boolean | null>(null);
  useEffect(() => {
    if (!inTauri) return;
    import("@tauri-apps/plugin-autostart").then((m) => m.isEnabled().then(setAutostart));
  }, []);
  const update = (patch: Partial<typeof s>) => {
    const next = { ...s, ...patch };
    setS(next);
    api.saveSettings(next).then(onChange);
  };
  const num = (value: number, min: number, max: number, onSet: (n: number) => void) => (
    <input type="number" min={min} max={max} value={value} onChange={(e) => {
      const n = Math.min(max, Math.max(min, Number((e.target as HTMLInputElement).value) || min));
      onSet(n);
    }} />
  );
  return (
    <div class="settings card">
      <label class="check">
        <input type="checkbox" checked={s.prompts} onChange={(e) => update({ prompts: (e.target as HTMLInputElement).checked })} />
        {t("Ask what I'm working on")}
      </label>
      <label class="indent">{t("Minutes of activity before asking")}
        {num(s.promptMinutes, 5, 240, (n) => update({ promptMinutes: n }))}
      </label>
      <label>{t("Minutes without input that end activity")}
        {num(s.idleMinutes, 1, 60, (n) => update({ idleMinutes: n }))}
      </label>
      <label>{t("Shortest PC activity to propose (min)")}
        {num(s.minProposalMinutes, 1, 120, (n) => update({ minProposalMinutes: n }))}
      </label>
      <label class="check">
        <input type="checkbox" checked={s.sendCalendar} onChange={(e) => update({ sendCalendar: (e.target as HTMLInputElement).checked })} />
        {t("Send meetings to the iPhone as descriptions")}
      </label>
      <label class="check">
        <input type="checkbox" checked={s.llm} onChange={(e) => update({ llm: (e.target as HTMLInputElement).checked })} />
        {t("Topic suggestions through Copilot (VS Code or M365)")}
      </label>
      {autostart !== null && (
        <label class="check">
          <input type="checkbox" checked={autostart} onChange={async (e) => {
            const on = (e.target as HTMLInputElement).checked;
            const m = await import("@tauri-apps/plugin-autostart");
            await (on ? m.enable() : m.disable());
            setAutostart(await m.isEnabled());
          }} />
          {t("Start with Windows / at login")}
        </label>
      )}
      <dl>
        <dt>{t("Activity source")}</dt>
        <dd>{ov.trackingSource}</dd>
        <dt>{t("Data folder")}</dt>
        <dd class="path">{ov.dataFolder}</dd>
      </dl>
      <p class="muted small">{t("Nothing leaves this PC: activity, descriptions and the phone's log stay in the data folder.")}</p>
    </div>
  );
}
