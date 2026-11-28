import QRCode from "qrcode";
import { useEffect, useState } from "preact/hooks";
import { api, inTauri } from "./api";
import { t } from "./i18n";

function useQr(text: string | null, width = 260): string | null {
  const [url, setUrl] = useState<string | null>(null);
  useEffect(() => {
    if (!text) return setUrl(null);
    QRCode.toDataURL(text, { errorCorrectionLevel: "M", margin: 2, width }).then(setUrl, () => setUrl(null));
  }, [text, width]);
  return url;
}

/** Wi-Fi: one code carries the address, a one-time token and the key; the phone sends its
 *  log and gets the corrections back in the same request, sealed with that key. */
export function WifiExchange({ onChange }: { onChange: () => void }) {
  const [session, setSession] = useState<{ code: string; url: string } | null>(null);
  const [result, setResult] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const qr = useQr(session?.code ?? null);

  useEffect(() => {
    if (!inTauri) return;
    let off = () => {};
    import("@tauri-apps/api/event").then(async ({ listen }) => {
      off = await listen<{ received: number; sent: number }>("exchange-done", (e) => {
        setSession(null);
        setResult(t("Done: {0} entries from the iPhone, {1} lines back to it.", e.payload.received, e.payload.sent));
        onChange();
      });
    });
    return () => off();
  }, []);

  useEffect(() => () => { api.exchangeStop(); }, []);

  const start = async () => {
    setResult(null);
    setError(null);
    try {
      setSession(await api.exchangeStart());
    } catch (e) {
      setError(String(e));
    }
  };

  return (
    <div class="card">
      <h3>{t("Over Wi-Fi")}</h3>
      <p class="muted small">{t("Phone and PC on the same network: scan the code with Waybook on the iPhone (Settings › Exchange with PC). The iPhone's log comes here and the corrections go back, both encrypted.")}</p>
      {session ? (
        <div class="pairing">
          {qr && <img src={qr} width={260} height={260} alt={t("Pairing code")} />}
          <p class="muted small">{t("Waiting for the iPhone at {0} …", session.url)}</p>
          <button class="small" onClick={() => { api.exchangeStop(); setSession(null); }}>{t("Stop")}</button>
        </div>
      ) : (
        <button class="primary" onClick={start}>{t("Show pairing code")}</button>
      )}
      {result && <p class="result">{result}</p>}
      {error && <p class="error">{error}</p>}
      <p class="muted small">{t("If the iPhone can't reach the PC, a firewall on the work PC may block it; then use the QR codes or a file.")}</p>
    </div>
  );
}

/** Without a shared network: the corrections as a series of codes the iPhone collects. */
export function QrSequence({ onChange }: { onChange: () => void }) {
  const [chunks, setChunks] = useState<string[]>([]);
  const [index, setIndex] = useState(0);
  const [paused, setPaused] = useState(false);
  const qr = useQr(chunks.length ? chunks[index] : null, 320);

  useEffect(() => {
    if (chunks.length < 2 || paused) return;
    const id = setInterval(() => setIndex((i) => (i + 1) % chunks.length), 900);
    return () => clearInterval(id);
  }, [chunks, paused]);

  return (
    <div class="card">
      <h3>{t("As QR codes")}</h3>
      <p class="muted small">{t("No shared network: the corrections run as a series of codes; hold the iPhone's scanner (Settings › Exchange with PC) in front of the screen until all are collected.")}</p>
      {chunks.length > 0 ? (
        <div class="pairing">
          {qr && <img src={qr} width={320} height={320} alt={t("Code {0} of {1}", index + 1, chunks.length)} />}
          <p class="muted small">{t("Code {0} of {1}", index + 1, chunks.length)}</p>
          <div class="row">
            <button class="small" onClick={() => setIndex((index + chunks.length - 1) % chunks.length)}>‹</button>
            <button class="small" onClick={() => setPaused(!paused)}>{paused ? t("Play") : t("Pause")}</button>
            <button class="small" onClick={() => setIndex((index + 1) % chunks.length)}>›</button>
            <button class="small" onClick={() => setChunks([])}>{t("Close")}</button>
          </div>
        </div>
      ) : (
        <button onClick={async () => { const c = await api.exportQr(); setChunks(c); setIndex(0); onChange(); }}>{t("Show corrections as QR codes")}</button>
      )}
    </div>
  );
}
