//! Time ranges in descriptions: "Die letzte halbe Stunde X, davor 2 Stunden Y" written at
//! 17:00 means X 16:30–17:00 and Y 14:30–16:30. Mirrors
//! WaybookKit/Sources/WaybookKit/Descriptions.swift; both must pass
//! fixtures/descriptions/cases.json.
//!
//! A description is split into clauses (commas, sentences, "davor", "danach" …). Each clause
//! may carry a range ("von 9 bis 11"), a start ("seit 14 Uhr") or a duration ("2 Stunden");
//! "die letzten …" ties a duration to the time written. Clauses are put in time order by
//! their markers, then placed around the fixed ones; a story without any fixed point ends
//! when it was written. A description without any time stays a plain note (no pieces).

use chrono::{Duration, NaiveDateTime, NaiveTime};
use regex::Regex;
use serde::Serialize;
use std::sync::OnceLock;

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Piece {
    /// None when the description leaves it open ("davor Doku").
    pub start: Option<NaiveDateTime>,
    pub end: Option<NaiveDateTime>,
    pub text: String,
}

const DURATION: &str = r"(?i)(?<last>\b(?:(?:die|in der|in den|während der|während den|the|in the|for the|over the|during the)\s+)?(?:letzten|letzte|vergangenen|vergangene|seit|last|past)\s+)?(?:(?<hh>\d+)\s*(?:h|std\.?|stunden?)\s*(?:und\s+)?(?<mm>\d+)\s*(?:min\.?|minuten?|minutes?|mins?)\b|(?<halfhour>\b(?:a\s+)?half\s+an\s+hour\b)|(?<hourhalf>\ban\s+hour\s+and\s+a\s+half\b)|(?<quarter>\b(?:a\s+)?quarter\s+of\s+an\s+hour\b)|(?:(?<amt>\b(?:eine\s+halbe|einer\s+halben|eine\s+dreiviertel|\d+(?:[.,]\d+)?|anderthalb|eineinhalb|zweieinhalb|dreieinhalb|dreiviertel|halben|halber|halbe|half|einen|einer|eine|eins|ein|one|an|a|zwei|two|drei|three|vier|four|fünf|five|sechs|six|sieben|seven|acht|eight|neun|nine|zehn|ten))\s*)?(?<unit>\b(?:viertelstunden|viertelstunde|stunden|stunde|std\.?|hours|hour|hrs|hr|h|minuten|minute|min\.?|minutes|mins)\b))";
const RANGE: &str = r"(?i)(?<from>\b(?:von|from|zwischen|between)\s+)?(?<t1>\b\d{1,2}(?:[:.]\d{2})?)\s*(?<u1>uhr|am|pm)?\s*(?<conn>bis|until|to|und|and|-|–|—)\s*(?<t2>\d{1,2}(?:[:.]\d{2})?)\s*(?<u2>uhr|am|pm)?\b";
const SINCE: &str = r"(?i)\b(?<kw>seit|ab|since|from)\s+(?<t>\d{1,2}(?:[:.]\d{2})?)\s*(?<u>uhr|am|pm)?\b";
const MARKER: &str = r"(?i)^\s*(?:und\s+|and\s+)?(?<m>davor|vorher|zuvor|danach|dann|anschließend|anschliessend|später|before that|after that|afterwards|earlier|then|later)\b";
const SPLIT_MARKER: &str = r"(?i)\s(?:und\s+|and\s+)?(?:davor|vorher|zuvor|danach|dann|anschließend|anschliessend|before that|after that|afterwards|then)\b";
const FILLERS: [&str; 17] = [
    "habe ich", "hab ich", "hatte ich", "war ich", "bin ich", "ich habe", "ich hab", "ich war", "ich",
    "i have been", "i've been", "i was", "i", "worked on", "working on", "für", "for",
];

fn re(cell: &'static OnceLock<Regex>, pattern: &str) -> &'static Regex {
    cell.get_or_init(|| Regex::new(pattern).expect("valid pattern"))
}

static DURATION_RE: OnceLock<Regex> = OnceLock::new();
static RANGE_RE: OnceLock<Regex> = OnceLock::new();
static SINCE_RE: OnceLock<Regex> = OnceLock::new();
static MARKER_RE: OnceLock<Regex> = OnceLock::new();
static SPLIT_RE: OnceLock<Regex> = OnceLock::new();

#[derive(Debug, Clone, Copy, PartialEq)]
enum Marker {
    None,
    Before,
    After,
}

#[derive(Debug, Clone, Copy, PartialEq)]
enum Time {
    None,
    Duration { minutes: i64, last: bool },
    Range(NaiveTime, NaiveTime),
    Since(NaiveTime),
}

#[derive(Debug, Clone)]
struct Clause {
    text: String,
    marker: Marker,
    time: Time,
}

pub fn pieces(text: &str, at: NaiveDateTime) -> Vec<Piece> {
    let mut clauses: Vec<Clause> = Vec::new();
    for raw in split(text) {
        let c = clause(&raw);
        if c.time == Time::None && c.marker == Marker::None {
            // No time and no "davor": it belongs to the clause before it.
            if let Some(prev) = clauses.last_mut() {
                prev.text = join(&prev.text, &c.text);
                continue;
            }
        }
        if !c.text.is_empty() || c.time != Time::None || c.marker != Marker::None {
            clauses.push(c);
        }
    }
    if clauses.iter().all(|c| c.time == Time::None) {
        return Vec::new();
    }

    // Time order from the markers; the first clause sets the direction.
    let mut order: Vec<usize> = vec![0];
    let mut pos = 0usize;
    let mut backward = !matches!(clauses[0].time, Time::Range(..) | Time::Since(_));
    for (i, c) in clauses.iter().enumerate().skip(1) {
        let back = match c.marker {
            Marker::Before => true,
            Marker::After => false,
            Marker::None => backward,
        };
        if back {
            order.insert(pos, i);
        } else {
            pos += 1;
            order.insert(pos, i);
        }
        backward = back;
    }

    // Fixed pieces; only the first "die letzten …" is tied to the time written.
    let mut start: Vec<Option<NaiveDateTime>> = vec![None; clauses.len()];
    let mut end: Vec<Option<NaiveDateTime>> = vec![None; clauses.len()];
    let mut fixed = vec![false; clauses.len()];
    let mut last_used = false;
    let on_day = |t: NaiveTime| {
        let d = at.date().and_time(t);
        if d > at { d - Duration::days(1) } else { d }
    };
    for (i, c) in clauses.iter().enumerate() {
        match c.time {
            Time::Range(a, b) => {
                let s = on_day(a);
                let mut e = s.date().and_time(b);
                if e <= s {
                    e += Duration::days(1);
                }
                start[i] = Some(s);
                end[i] = Some(e);
                fixed[i] = true;
            }
            Time::Since(a) => {
                start[i] = Some(on_day(a));
                fixed[i] = true;
            }
            Time::Duration { minutes, last: true } if !last_used => {
                last_used = true;
                start[i] = Some(at - Duration::minutes(minutes));
                end[i] = Some(at);
                fixed[i] = true;
            }
            _ => {}
        }
    }

    // Runs between fixed pieces: forward from the one before, else backward from the one
    // after, else backward from the time written.
    let n = order.len();
    let mut k = 0;
    while k < n {
        if fixed[order[k]] {
            k += 1;
            continue;
        }
        let run_start = k;
        while k < n && !fixed[order[k]] {
            k += 1;
        }
        let run: Vec<usize> = order[run_start..k].to_vec();
        let left = (run_start > 0).then(|| order[run_start - 1]);
        let right = (k < n).then(|| order[k]);
        if let Some(l) = left.filter(|l| end[*l].is_some() || start[*l].is_some()) {
            let mut cursor = end[l].or(start[l]).unwrap();
            for &i in &run {
                start[i] = Some(cursor);
                if let Time::Duration { minutes, .. } = clauses[i].time {
                    cursor += Duration::minutes(minutes);
                    end[i] = Some(cursor);
                }
            }
        } else {
            let mut cursor = match right {
                Some(r) => start[r].unwrap_or(at),
                None => at,
            };
            for &i in run.iter().rev() {
                end[i] = Some(cursor);
                if let Time::Duration { minutes, .. } = clauses[i].time {
                    cursor -= Duration::minutes(minutes);
                    start[i] = Some(cursor);
                } else {
                    break;
                }
            }
        }
    }

    // Open ends reach the next piece, or the time written.
    for (j, &i) in order.iter().enumerate() {
        if end[i].is_none() {
            let next = order.get(j + 1).and_then(|&x| start[x]);
            end[i] = Some(next.unwrap_or(at));
        }
    }

    let mut out = Vec::new();
    for &i in &order {
        // Clock times stand as given; computed ends never pass the time written.
        let explicit = matches!(clauses[i].time, Time::Range(..));
        let e = if explicit { end[i] } else { end[i].map(|e| e.min(at)) };
        let s = start[i];
        if let (Some(s), Some(e)) = (s, e) {
            if e <= s {
                continue;
            }
        }
        if clauses[i].text.is_empty() {
            continue;
        }
        out.push(Piece { start: s, end: e, text: clauses[i].text.clone() });
    }
    out
}

fn join(a: &str, b: &str) -> String {
    match (a.is_empty(), b.is_empty()) {
        (true, _) => b.to_string(),
        (_, true) => a.to_string(),
        _ => format!("{a}, {b}"),
    }
}

/// Commas, semicolons, line breaks and sentence ends; also before "davor", "danach" ….
fn split(text: &str) -> Vec<String> {
    let mut parts: Vec<String> = Vec::new();
    let mut current = String::new();
    let chars: Vec<char> = text.chars().collect();
    for (i, &c) in chars.iter().enumerate() {
        let sentence_end = c == '.' && chars.get(i + 1).is_none_or(|n| n.is_whitespace());
        if c == ',' || c == ';' || c == '\n' || sentence_end {
            parts.push(std::mem::take(&mut current));
        } else {
            current.push(c);
        }
    }
    parts.push(current);
    let split_re = re(&SPLIT_RE, SPLIT_MARKER);
    let mut out = Vec::new();
    for part in parts {
        let mut last = 0;
        for m in split_re.find_iter(&part) {
            out.push(part[last..m.start()].to_string());
            last = m.start();
        }
        out.push(part[last..].to_string());
    }
    out.into_iter().filter(|p| !p.trim().is_empty()).collect()
}

fn clause(raw: &str) -> Clause {
    let mut text = raw.to_string();
    let mut marker = Marker::None;
    if let Some(m) = re(&MARKER_RE, MARKER).captures(&text) {
        let word = m["m"].to_lowercase();
        marker = if ["davor", "vorher", "zuvor", "before that", "earlier"].contains(&word.as_str()) {
            Marker::Before
        } else {
            Marker::After
        };
        text = text[m.get(0).unwrap().end()..].to_string();
    }
    let mut time = Time::None;
    if let Some((t, span)) = find_range(&text) {
        time = t;
        text.replace_range(span, " ");
    } else if let Some((t, span)) = find_duration(&text) {
        time = t;
        text.replace_range(span, " ");
    } else if let Some((t, span)) = find_since(&text) {
        time = t;
        text.replace_range(span, " ");
    }
    Clause { text: clean(&text), marker, time }
}

fn clock(t: &str, unit: Option<&str>) -> Option<NaiveTime> {
    let mut parts = t.split([':', '.']);
    let mut h: u32 = parts.next()?.parse().ok()?;
    let m: u32 = parts.next().map(|m| m.parse().ok()).unwrap_or(Some(0))?;
    match unit.map(|u| u.to_lowercase()).as_deref() {
        Some("pm") if h < 12 => h += 12,
        Some("am") if h == 12 => h = 0,
        _ => {}
    }
    NaiveTime::from_hms_opt(h, m, 0)
}

fn find_range(text: &str) -> Option<(Time, std::ops::Range<usize>)> {
    for c in re(&RANGE_RE, RANGE).captures_iter(text) {
        let from = c.name("from").map(|m| m.as_str().trim().to_lowercase());
        let (t1, t2) = (&c["t1"], &c["t2"]);
        let (u1, u2) = (c.name("u1").map(|m| m.as_str()), c.name("u2").map(|m| m.as_str()));
        let conn = c["conn"].to_lowercase();
        let between = matches!(from.as_deref(), Some("zwischen") | Some("between"));
        if (conn == "und" || conn == "and") && !between {
            continue;
        }
        let clocky = t1.contains([':', '.']) || t2.contains([':', '.']) || u1.is_some() || u2.is_some();
        if from.is_none() && !clocky {
            continue;
        }
        // "2-4pm": the unit of the end applies to the start too.
        let (Some(a), Some(b)) = (clock(t1, u1.or(u2)), clock(t2, u2)) else { continue };
        return Some((Time::Range(a, b), c.get(0).unwrap().range()));
    }
    None
}

fn amount(word: &str) -> Option<f64> {
    let w = word.to_lowercase();
    let w = w.split_whitespace().collect::<Vec<_>>().join(" ");
    Some(match w.as_str() {
        "eine halbe" | "einer halben" | "halbe" | "halben" | "halber" | "half" => 0.5,
        "eine dreiviertel" | "dreiviertel" => 0.75,
        "anderthalb" | "eineinhalb" => 1.5,
        "zweieinhalb" => 2.5,
        "dreieinhalb" => 3.5,
        "ein" | "eine" | "einen" | "einer" | "eins" | "one" | "an" | "a" => 1.0,
        "zwei" | "two" => 2.0,
        "drei" | "three" => 3.0,
        "vier" | "four" => 4.0,
        "fünf" | "five" => 5.0,
        "sechs" | "six" => 6.0,
        "sieben" | "seven" => 7.0,
        "acht" | "eight" => 8.0,
        "neun" | "nine" => 9.0,
        "zehn" | "ten" => 10.0,
        other => other.replace(',', ".").parse().ok()?,
    })
}

fn find_duration(text: &str) -> Option<(Time, std::ops::Range<usize>)> {
    for c in re(&DURATION_RE, DURATION).captures_iter(text) {
        let last = c.name("last").is_some();
        let minutes = if let (Some(h), Some(m)) = (c.name("hh"), c.name("mm")) {
            h.as_str().parse::<i64>().ok()? * 60 + m.as_str().parse::<i64>().ok()?
        } else if c.name("halfhour").is_some() {
            30
        } else if c.name("hourhalf").is_some() {
            90
        } else if c.name("quarter").is_some() {
            15
        } else {
            let unit = c["unit"].to_lowercase();
            let per = if unit.starts_with("viertel") {
                15.0
            } else if unit.starts_with('h') || unit.starts_with("st") {
                60.0
            } else {
                1.0
            };
            let amt = match c.name("amt") {
                Some(a) => amount(a.as_str())?,
                // "die letzte Stunde", "eine Viertelstunde": one unit; "Stunde" alone: no time.
                None if last || unit.starts_with("viertel") => 1.0,
                None => continue,
            };
            (amt * per).round() as i64
        };
        if minutes <= 0 || minutes > 24 * 60 {
            continue;
        }
        return Some((Time::Duration { minutes, last }, c.get(0).unwrap().range()));
    }
    None
}

fn find_since(text: &str) -> Option<(Time, std::ops::Range<usize>)> {
    for c in re(&SINCE_RE, SINCE).captures_iter(text) {
        let t = &c["t"];
        let u = c.name("u").map(|m| m.as_str());
        let Some(time) = clock(t, u) else { continue };
        let bare = !t.contains([':', '.']) && u.is_none();
        if bare && !(5..=23).contains(&time.format("%H").to_string().parse::<u32>().unwrap_or(0)) {
            continue;
        }
        return Some((Time::Since(time), c.get(0).unwrap().range()));
    }
    None
}

fn clean(text: &str) -> String {
    let trim = |s: &str| s.trim_matches(|c: char| c.is_whitespace() || ",;:.-–—".contains(c)).to_string();
    let mut s = trim(&text.split_whitespace().collect::<Vec<_>>().join(" "));
    loop {
        let lower = s.to_lowercase();
        let filler = FILLERS.iter().find(|f| {
            lower.starts_with(*f) && lower[f.len()..].chars().next().is_none_or(|c| !c.is_alphanumeric())
        });
        match filler {
            Some(f) => s = trim(&s[f.len()..]),
            None => break,
        }
    }
    s
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    #[test]
    fn fixtures_match() {
        let path = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/descriptions/cases.json");
        let cases: Vec<Value> = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        let t = |v: &Value| v.as_str().map(|s| NaiveDateTime::parse_from_str(s, "%Y-%m-%dT%H:%M").unwrap());
        let mut failures = Vec::new();
        for case in &cases {
            let at = t(&case["at"]).unwrap();
            let got = pieces(case["text"].as_str().unwrap(), at);
            let want: Vec<Piece> = case["pieces"].as_array().unwrap().iter().map(|p| Piece {
                start: t(&p["start"]), end: t(&p["end"]), text: p["text"].as_str().unwrap().to_string(),
            }).collect();
            if got != want {
                failures.push(format!("{}\n  got  {:?}\n  want {:?}", case["text"], got, want));
            }
        }
        assert!(failures.is_empty(), "\n{}", failures.join("\n"));
    }
}
