import { useEffect, useState } from "preact/hooks";
import type { CalEvent, Issue, Overview } from "./api";
import { api } from "./api";
import { addDays, dayLabel, hm } from "./format";
import { t } from "./i18n";

/** Monday of the week `day` falls in. */
function monday(day: string): string {
  const d = new Date(`${day}T12:00:00Z`);
  return addDays(day, -((d.getUTCDay() + 6) % 7));
}

/** Calendar entries from M365 Copilot (copy & paste), classic Outlook or a file (SPEC 7.3). */
export function CalendarPane({ ov, version, onChange }: { ov: Overview; version: number; onChange: () => void }) {
  const [from, setFrom] = useState(monday(ov.today));
  const [to, setTo] = useState(addDays(monday(ov.today), 4));
  const [pasted, setPasted] = useState("");
  const [result, setResult] = useState<string | null>(null);
  const [issues, setIssues] = useState<Issue[]>([]);
  const [copied, setCopied] = useState(false);
  const [busy, setBusy] = useState(false);
  const [events, setEvents] = useState<CalEvent[]>([]);

  useEffect(() => {
    api.calendarEvents(from, to).then(setEvents);
  }, [from, to, version]);

  const question = t("List all my calendar appointments from {0} to {1} as a table with the columns Start, End, Subject. Start and End as YYYY-MM-DD HH:MM. Answer with the table only.",
                     from, to);
  const done = (r: { count: number; issues: Issue[] }) => {
    setResult(t("{0} calendar entries imported.", r.count));
    setIssues(r.issues);
    onChange();
  };
  const fail = (e: unknown) => {
    setResult(String(e));
    setIssues([]);
  };

  const days: string[] = [];
  for (let d = from; d <= to && days.length < 31; d = addDays(d, 1)) days.push(d);

  return (
    <div class="calendar-pane">
      <div class="card">
        <div class="row wrap">
          <h3>{t("Period")}</h3>
          <input type="date" value={from} onInput={(e) => setFrom((e.target as HTMLInputElement).value)} />
          <span>–</span>
          <input type="date" value={to} min={from} onInput={(e) => setTo((e.target as HTMLInputElement).value)} />
        </div>
      </div>

      <div class="calendar-sources">
        <div class="card">
          <h3>Microsoft 365 Copilot</h3>
          <ol class="steps">
            <li>{t("Copy this question and ask Copilot (Teams, Outlook or copilot.cloud.microsoft):")}</li>
          </ol>
          <pre class="question">{question}</pre>
          <div class="row">
            <button class="small" onClick={async () => { await navigator.clipboard.writeText(question); setCopied(true); }}>{t("Copy question")}</button>
            {copied && <span class="muted small">{t("Copied.")}</span>}
          </div>
          <ol class="steps" start={2}>
            <li>{t("Paste Copilot's answer here:")}</li>
          </ol>
          <textarea rows={6} value={pasted} placeholder="| Beginn | Ende | Betreff |" onInput={(e) => setPasted((e.target as HTMLTextAreaElement).value)} />
          <button class="primary" disabled={!pasted.trim()} onClick={() => api.calendarImport(pasted, from, to).then((r) => { done(r); setPasted(""); }, fail)}>
            {t("Import answer")}
          </button>
        </div>

        <div class="card">
          <h3>{t("Outlook (classic)")}</h3>
          <p class="muted small">{t("Windows only: reads the calendar of the classic Outlook directly. The new Outlook can't be read; use Copilot or a file then.")}</p>
          <button disabled={busy} onClick={() => { setBusy(true); api.calendarOutlook(from, to).then(done, fail).finally(() => setBusy(false)); }}>
            {busy ? t("Reading…") : t("Read from Outlook")}
          </button>
          <h3>{t("File")}</h3>
          <p class="muted small">{t("An .ics export or a CSV with start, end and subject.")}</p>
          <label class="button">
            {t("Choose file…")}
            <input type="file" accept=".ics,.csv,.txt,text/calendar,text/csv" hidden onChange={async (e) => {
              const file = (e.target as HTMLInputElement).files?.[0];
              if (file) await api.calendarImport(await file.text(), null, null).then(done, fail);
              (e.target as HTMLInputElement).value = "";
            }} />
          </label>
        </div>
      </div>

      {result && <p class="result">{result}</p>}
      {issues.length > 0 && <ul class="issues">{issues.map((i) => <li>{t("Line {0}: {1}", i.line, i.message)}</li>)}</ul>}

      <div class="card">
        <h3>{t("Calendar entries")}</h3>
        {events.length === 0 && <p class="muted">{t("None in this period yet.")}</p>}
        {days.map((d) => {
          const list = events.filter((e) => e.start.slice(0, 10) <= d && e.end.slice(0, 10) >= d && !(e.end.slice(0, 10) === d && e.end.slice(11, 16) === "00:00" && e.start.slice(0, 10) !== d));
          if (list.length === 0) return null;
          return (
            <div class="cal-day">
              <strong>{dayLabel(d)}</strong>
              <ul>
                {list.map((e) => (
                  <li class={e.free || e.allDay ? "muted" : ""}>
                    <span class="time">{e.allDay ? t("all day") : `${hm(e.start)}–${hm(e.end)}`}</span> {e.title}
                  </li>
                ))}
              </ul>
            </div>
          );
        })}
        <p class="muted small">{t("Meetings count as described time for the prompt, and go to the iPhone as descriptions with their times (Settings).")}</p>
      </div>
    </div>
  );
}
