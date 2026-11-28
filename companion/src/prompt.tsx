import { useEffect, useRef, useState } from "preact/hooks";
import { api, inTauri } from "./api";
import { t } from "./i18n";

const SECONDS = 120;

/** The small window in the screen corner (SPEC 7.3): one line, recent descriptions as
 *  one-tap chips, Later; it closes itself after two minutes. */
export function Prompt() {
  const [text, setText] = useState("");
  const [chips, setChips] = useState<string[]>([]);
  const [left, setLeft] = useState(SECONDS);
  const input = useRef<HTMLInputElement>(null);

  useEffect(() => {
    api.recentDescriptions().then(setChips);
    input.current?.focus();
    const id = setInterval(() => setLeft((l) => l - 1), 1000);
    return () => clearInterval(id);
  }, []);

  useEffect(() => {
    if (left <= 0) later();
  }, [left]);

  const close = async () => {
    if (!inTauri) return;
    const { getCurrentWindow } = await import("@tauri-apps/api/window");
    await getCurrentWindow().close();
  };
  const save = async (value: string) => {
    if (!value.trim()) return;
    await api.addNote(value, null);
    await close();
  };
  const later = async () => {
    await api.promptLater();
    await close();
  };

  return (
    <form class="prompt" onSubmit={(e) => { e.preventDefault(); save(text); }}
          onKeyDown={(e) => e.key === "Escape" && later()}>
      <h1>{t("What are you working on?")}</h1>
      <input ref={input} value={text} onInput={(e) => setText((e.target as HTMLInputElement).value)} />
      <div class="chips">
        {chips.slice(0, 6).map((c) => <button type="button" class="chip" onClick={() => save(c)}>{c}</button>)}
      </div>
      <div class="row">
        <span class="muted small">{t("Closes by itself in {0} s", left)}</span>
        <span class="spacer" />
        <button type="button" onClick={later}>{t("Later")}</button>
        <button type="submit" class="primary">{t("Save")}</button>
      </div>
    </form>
  );
}
