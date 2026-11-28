import { useEffect, useState } from "preact/hooks";
import type { Overview } from "./api";
import { api } from "./api";
import { addDays, dayLabel, hm } from "./format";
import { t } from "./i18n";

interface Suggestion {
  entryId: string;
  start: string;
  end: string;
  kind: string;
  current: string | null;
  label: string;
  minutes: number;
}

function monday(day: string): string {
  const d = new Date(`${day}T12:00:00Z`);
  return addDays(day, -((d.getUTCDay() + 6) % 7));
}

/** Topic suggestions (SPEC 7.3): preview what goes out, ask Copilot, review, apply. */
export function TopicsPane({ ov, onChange }: { ov: Overview; onChange: () => void }) {
  const [from, setFrom] = useState(monday(ov.today));
  const [to, setTo] = useState(ov.today);
  const [prompt, setPrompt] = useState("");
  const [count, setCount] = useState(0);
  const [answer, setAnswer] = useState("");
  const [asking, setAsking] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [suggestions, setSuggestions] = useState<Suggestion[] | null>(null);
  const [chosen, setChosen] = useState<Record<string, string | null>>({});
  const [copied, setCopied] = useState(false);
  const [applied, setApplied] = useState<string | null>(null);

  useEffect(() => {
    api.labelsPrepare(from, to).then((p) => { setPrompt(p.prompt); setCount(p.items.length); });
    setSuggestions(null);
    setAnswer("");
  }, [from, to]);

  if (!ov.settings.llm) {
    return <div class="card"><p class="muted">{t("Topic suggestions are switched off in Settings.")}</p></div>;
  }

  const review = async (text: string) => {
    setError(null);
    try {
      const list = (await api.labelsSuggest(from, to, text)) as Suggestion[];
      setSuggestions(list);
      setChosen(Object.fromEntries(list.map((s) => [s.entryId, s.label])));
    } catch (e) {
      setError(String(e));
    }
  };

  const ask = async () => {
    setAsking(true);
    setError(null);
    try {
      const r = await api.labelsAsk(prompt);
      setAnswer(r.text);
      await review(r.text);
    } catch (e) {
      setError(String(e));
    } finally {
      setAsking(false);
    }
  };

  const apply = async () => {
    const changes = Object.entries(chosen).filter(([, l]) => l && l.trim()).map(([id, label]) => ({ id, label: label! }));
    const n = await api.labelsApply(changes);
    setApplied(t("{0} entries labelled; they go to the iPhone with the next exchange.", n));
    setSuggestions(null);
    onChange();
  };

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

      <div class="card">
        <h3>{t("What will be sent")}</h3>
        <p class="muted small">{t("{0} descriptions and meetings with day and time; no places, no coordinates. Nothing goes out until you click.", count)}</p>
        <pre class="question tall">{prompt}</pre>
        <div class="row wrap">
          <button class="primary" disabled={asking || count === 0} onClick={ask}>{asking ? t("Asking Copilot…") : t("Ask Copilot in VS Code")}</button>
          <button disabled={count === 0} onClick={async () => { await navigator.clipboard.writeText(prompt); setCopied(true); }}>{t("Copy for M365 Copilot")}</button>
          {copied && <span class="muted small">{t("Copied.")}</span>}
        </div>
        <textarea rows={4} value={answer} placeholder={t("…or paste Copilot's answer here")} onInput={(e) => setAnswer((e.target as HTMLTextAreaElement).value)} />
        <button disabled={!answer.trim()} onClick={() => review(answer)}>{t("Show suggestions")}</button>
        {error && <p class="error">{error}</p>}
        {applied && <p class="result">{applied}</p>}
      </div>

      {suggestions && (
        <div class="card">
          <h3>{t("Suggestions")}</h3>
          {suggestions.length === 0 && <p class="muted">{t("Nothing to change: the entries already carry these topics.")}</p>}
          <ul class="entries">
            {suggestions.map((s) => (
              <li class={`entry kind-${s.kind}`}>
                <span class="time">{dayLabel(s.start.slice(0, 10))}<br />{hm(s.start)}–{hm(s.end)}</span>
                <span class="what">
                  <input value={chosen[s.entryId] ?? ""} disabled={chosen[s.entryId] === null}
                         onInput={(e) => setChosen({ ...chosen, [s.entryId]: (e.target as HTMLInputElement).value })} />
                  {s.current && <span class="label">{t("now: {0}", s.current)}</span>}
                </span>
                <span class="actions">
                  <label class="check">
                    <input type="checkbox" checked={chosen[s.entryId] !== null}
                           onChange={(e) => setChosen({ ...chosen, [s.entryId]: (e.target as HTMLInputElement).checked ? s.label : null })} />
                    {t("Apply")}
                  </label>
                </span>
              </li>
            ))}
          </ul>
          {suggestions.length > 0 && <button class="primary" onClick={apply}>{t("Apply selected")}</button>}
        </div>
      )}
    </div>
  );
}
