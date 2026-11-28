//! Topic labels suggested by an LLM (SPEC 7.3): descriptions and meeting titles of a period,
//! numbered, go to GitHub Copilot through the VS Code extension (or are pasted into M365
//! Copilot); the answer groups them under short labels. Each work entry then gets the label
//! that covers most of its time. Only texts and times are sent, never places.

use crate::merge::{EntryView, Merge};
use chrono::{Duration, NaiveDate, NaiveDateTime};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::io::{Read, Write};

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LabelItem {
    pub n: usize,
    /// "note" or "meeting".
    pub kind: &'static str,
    pub start: NaiveDateTime,
    pub end: NaiveDateTime,
    pub text: String,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Prepared {
    pub prompt: String,
    pub items: Vec<LabelItem>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Suggestion {
    pub entry_id: String,
    pub start: NaiveDateTime,
    pub end: NaiveDateTime,
    pub kind: String,
    pub current: Option<String>,
    pub label: String,
    /// Minutes of the entry the label's items cover.
    pub minutes: i64,
}

#[derive(Deserialize)]
struct Answer {
    labels: Vec<Group>,
}

#[derive(Deserialize)]
struct Group {
    label: String,
    items: Vec<usize>,
}

/// Descriptions with their times (a plain note covers the half hour before it) and meetings.
pub fn items(m: &Merge, from: NaiveDate, to: NaiveDate) -> Vec<LabelItem> {
    let mut out: Vec<LabelItem> = Vec::new();
    let mut day = from;
    while day <= to {
        let view = m.day(day);
        for note in &view.notes {
            if note.pieces.is_empty() {
                out.push(LabelItem { n: 0, kind: "note", start: note.at - Duration::minutes(30), end: note.at, text: note.text.clone() });
            }
            for p in &note.pieces {
                let Some(end) = p.end else { continue };
                let start = p.start.unwrap_or(end - Duration::minutes(30));
                out.push(LabelItem { n: 0, kind: "note", start, end, text: p.text.clone() });
            }
        }
        for e in view.events.iter().filter(|e| e.is_meeting()) {
            // Calendar descriptions the phone sent back are already here as meetings.
            if out.iter().any(|i| i.kind == "meeting" && i.start == e.start && i.text == e.title) {
                continue;
            }
            out.push(LabelItem { n: 0, kind: "meeting", start: e.start, end: e.end, text: e.title.clone() });
        }
        day += Duration::days(1);
    }
    out.retain(|i| !i.text.trim().is_empty() && !i.text.ends_with("(Kalender)") && !i.text.ends_with("(calendar)"));
    out.sort_by_key(|i| i.start);
    for (k, i) in out.iter_mut().enumerate() {
        i.n = k + 1;
    }
    out
}

pub fn prepare(m: &Merge, from: NaiveDate, to: NaiveDate, german: bool) -> Prepared {
    let items = items(m, from, to);
    let mut known: Vec<String> = m.entries().into_iter().filter_map(|e| e.label).collect();
    known.sort();
    known.dedup();
    let mut prompt = String::new();
    if german {
        prompt += "Ordne Arbeitszeit Themen zu. Unten stehen nummerierte Beschreibungen und Termine.\n";
        prompt += "Fasse sie zu wenigen kurzen Themen zusammen (2–4 Wörter, z. B. Projekt, Kunde oder Tätigkeit).\n";
        prompt += "Antworte nur mit JSON in dieser Form: {\"labels\":[{\"label\":\"Thema\",\"items\":[1,2]}]}\n";
        prompt += "Jede Nummer höchstens einmal; Nummern ohne erkennbares Thema weglassen.\n";
        if !known.is_empty() {
            prompt += &format!("Bisher verwendete Themen (gern wiederverwenden): {}\n", known.join(", "));
        }
    } else {
        prompt += "Assign topics to work time. Below are numbered descriptions and meetings.\n";
        prompt += "Group them into a few short topics (2–4 words, e.g. project, customer or activity).\n";
        prompt += "Answer with JSON only, like this: {\"labels\":[{\"label\":\"Topic\",\"items\":[1,2]}]}\n";
        prompt += "Use each number at most once; leave out numbers without a clear topic.\n";
        if !known.is_empty() {
            prompt += &format!("Topics used so far (reuse them where they fit): {}\n", known.join(", "));
        }
    }
    prompt += "\n";
    for i in &items {
        let kind = match (i.kind, german) {
            ("meeting", true) => ", Termin",
            ("meeting", false) => ", meeting",
            _ => "",
        };
        prompt += &format!("{}. [{} {}–{}{}] {}\n", i.n, i.start.format("%a %d.%m."), i.start.format("%H:%M"), i.end.format("%H:%M"), kind, i.text.replace('\n', " "));
    }
    Prepared { prompt, items }
}

/// The JSON object in an answer that may come with prose or ```json fences around it.
fn parse_answer(text: &str) -> Result<Answer, String> {
    let start = text.find('{').ok_or("The answer contains no JSON.")?;
    let end = text.rfind('}').ok_or("The answer contains no JSON.")?;
    serde_json::from_str(&text[start..=end]).map_err(|e| format!("The answer isn't in the expected form: {e}"))
}

/// For each finished work or travel entry: the label whose items cover most of it (10 min
/// at least), when it differs from the entry's label.
pub fn suggest(entries: &[EntryView], items: &[LabelItem], answer: &str) -> Result<Vec<Suggestion>, String> {
    let answer = parse_answer(answer)?;
    let mut label_of: HashMap<usize, String> = HashMap::new();
    for g in &answer.labels {
        let label = g.label.trim();
        if label.is_empty() {
            continue;
        }
        for n in &g.items {
            label_of.entry(*n).or_insert_with(|| label.to_string());
        }
    }
    let mut out = Vec::new();
    for e in entries.iter().filter(|e| e.kind == "work" || e.kind == "travel") {
        let Some(end) = e.end else { continue };
        let mut minutes: HashMap<&str, i64> = HashMap::new();
        for i in items {
            let Some(label) = label_of.get(&i.n) else { continue };
            let overlap = (end.min(i.end) - e.start.max(i.start)).num_minutes();
            if overlap > 0 {
                *minutes.entry(label.as_str()).or_insert(0) += overlap;
            }
        }
        let best = minutes.into_iter().max_by(|a, b| a.1.cmp(&b.1).then(b.0.cmp(a.0)));
        if let Some((label, m)) = best {
            if m >= 10 && e.label.as_deref() != Some(label) {
                out.push(Suggestion {
                    entry_id: e.id.clone(), start: e.start, end, kind: e.kind.clone(), current: e.label.clone(),
                    label: label.to_string(), minutes: m,
                });
            }
        }
    }
    Ok(out)
}

#[derive(Deserialize)]
struct BridgeFile {
    port: u16,
    token: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BridgeAnswer {
    pub text: String,
    #[serde(default)]
    pub model: String,
}

fn bridge_file() -> Option<std::path::PathBuf> {
    let home = std::env::var_os("USERPROFILE").or_else(|| std::env::var_os("HOME"))?;
    Some(std::path::PathBuf::from(home).join(".waybook").join("vscode-bridge.json"))
}

/// Asks Copilot through the VS Code extension on localhost (blocking; can take a minute).
pub fn ask_vscode(prompt: &str) -> Result<BridgeAnswer, String> {
    let no_bridge = "VS Code with the Waybook extension isn't running. Start VS Code, or copy the text for M365 Copilot.";
    let file = bridge_file().ok_or(no_bridge)?;
    let info: BridgeFile = std::fs::read_to_string(file).ok().and_then(|t| serde_json::from_str(&t).ok()).ok_or(no_bridge)?;
    let body = serde_json::to_vec(&serde_json::json!({ "prompt": prompt })).unwrap();
    let mut s = std::net::TcpStream::connect(("127.0.0.1", info.port)).map_err(|_| no_bridge.to_string())?;
    let _ = s.set_read_timeout(Some(std::time::Duration::from_secs(180)));
    let head = format!(
        "POST /complete HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nX-Waybook-Token: {}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        info.token, body.len()
    );
    let mut request = head.into_bytes();
    request.extend_from_slice(&body);
    s.write_all(&request).map_err(|e| e.to_string())?;
    let mut reply = Vec::new();
    s.read_to_end(&mut reply).map_err(|e| e.to_string())?;
    let split = reply.windows(4).position(|w| w == b"\r\n\r\n").ok_or("No answer from VS Code.")?;
    let status = String::from_utf8_lossy(&reply[..split]).lines().next().unwrap_or("").to_string();
    let body = &reply[split + 4..];
    if !status.contains(" 200") {
        let msg = serde_json::from_slice::<serde_json::Value>(body).ok().and_then(|v| v["error"].as_str().map(String::from));
        return Err(msg.unwrap_or_else(|| format!("VS Code answered: {status}")));
    }
    serde_json::from_slice(body).map_err(|e| format!("Unexpected answer from VS Code: {e}"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::Store;
    use chrono::{TimeZone, Utc};

    fn n(s: &str) -> NaiveDateTime {
        NaiveDateTime::parse_from_str(s, "%Y-%m-%d %H:%M").unwrap()
    }

    const PHONE: &str = "# waybook log v1\n# exported 2026-12-01T20:00:00+01:00 by phone\n# timezone Europe/Berlin\n\
2026-12-01 08:00-12:00 work detected #sa\n2026-12-01 12:00-12:30 break detected #sb\n\
2026-12-01 12:30-17:00 work label=\"Prüfstand 3\" detected #sc\n\
2026-12-01 11:55 note de \"Die letzten 2 Stunden Angebot Wolfsburg, davor Mails\" #na\n\
2026-12-01 17:00 note de \"Seit 13 Uhr Kalibrierung Prüfstand\" #nb\n";

    /// A stand-in for the VS Code extension: same file, same headers, same JSON.
    #[test]
    fn talks_to_the_bridge() {
        use std::net::TcpListener;
        let home = std::env::temp_dir().join(format!("wb-bridge-{}", std::process::id()));
        std::fs::create_dir_all(home.join(".waybook")).unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        std::fs::write(home.join(".waybook/vscode-bridge.json"), format!("{{\"port\":{port},\"token\":\"t0k\",\"pid\":1}}")).unwrap();
        std::env::set_var("HOME", &home);
        std::env::set_var("USERPROFILE", &home);
        let server = std::thread::spawn(move || {
            for code in [200, 503] {
                let (mut s, _) = listener.accept().unwrap();
                // Like Node: read the whole request before answering.
                let mut buf = Vec::new();
                let mut chunk = [0u8; 4096];
                loop {
                    let n = s.read(&mut chunk).unwrap();
                    buf.extend_from_slice(&chunk[..n]);
                    let text = String::from_utf8_lossy(&buf).to_string();
                    if let Some(end) = text.find("\r\n\r\n") {
                        let len: usize = text.lines().find_map(|l| l.strip_prefix("Content-Length: ")).unwrap().trim().parse().unwrap();
                        if buf.len() >= end + 4 + len || n == 0 {
                            break;
                        }
                    }
                }
                let req = String::from_utf8_lossy(&buf).to_string();
                assert!(req.starts_with("POST /complete") && req.contains("X-Waybook-Token: t0k"));
                let body = if code == 200 { r#"{"text":"{\"labels\":[]}","model":"GPT-4o"}"# } else { r#"{"error":"No GitHub Copilot model is available in VS Code."}"# };
                let status = if code == 200 { "200 OK" } else { "503 Service Unavailable" };
                write!(s, "HTTP/1.1 {status}\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {}\r\n\r\n{body}", body.len()).unwrap();
            }
        });
        let ok = ask_vscode("hello").unwrap();
        assert_eq!(ok.text, "{\"labels\":[]}");
        assert_eq!(ok.model, "GPT-4o");
        assert_eq!(ask_vscode("hello").unwrap_err(), "No GitHub Copilot model is available in VS Code.");
        server.join().unwrap();
    }

    #[test]
    fn prompt_items_and_suggestions() {
        let mut s = Store::memory();
        s.import_phone_log(PHONE, Utc.with_ymd_and_hms(2026, 12, 1, 19, 5, 0).unwrap());
        let m = Merge::new(&s, None, Utc.with_ymd_and_hms(2026, 12, 1, 20, 0, 0).unwrap());
        let day = NaiveDate::from_ymd_opt(2026, 12, 1).unwrap();
        let p = prepare(&m, day, day, true);
        let texts: Vec<&str> = p.items.iter().map(|i| i.text.as_str()).collect();
        assert_eq!(texts, vec!["Mails", "Angebot Wolfsburg", "Kalibrierung Prüfstand"]);
        assert!(p.prompt.contains("2. [Tue 01.12. 09:55–11:55] Angebot Wolfsburg"), "{}", p.prompt);
        assert!(p.prompt.contains("Bisher verwendete Themen (gern wiederverwenden): Prüfstand 3"));
        assert!(!p.prompt.contains("52.3"), "no coordinates");

        let answer = "```json\n{\"labels\":[{\"label\":\"Angebot Wolfsburg\",\"items\":[1,2]},{\"label\":\"Prüfstand 3\",\"items\":[3]}]}\n```";
        let got = suggest(&m.entries(), &p.items, answer).unwrap();
        // The morning gets the offer; the afternoon already has "Prüfstand 3".
        assert_eq!(got.len(), 1);
        assert_eq!(got[0].entry_id, "sa");
        assert_eq!(got[0].label, "Angebot Wolfsburg");
        assert_eq!(got[0].start, n("2026-12-01 08:00"));
        assert!(suggest(&m.entries(), &p.items, "Sorry, no.").is_err());
    }
}
