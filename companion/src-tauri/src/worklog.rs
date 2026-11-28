//! The work log (docs/LOG-FORMAT.md): the contract with the iPhone. Mirrors
//! WaybookKit/Sources/WaybookKit/WorkLog.swift; both must pass fixtures/worklog.
//!
//! Times are wall-clock times in the file's time zone (`# timezone`), kept as NaiveDateTime;
//! converting to instants is the caller's business.

use chrono::{DateTime, Duration, FixedOffset, NaiveDate, NaiveDateTime, NaiveTime};
use serde::{Deserialize, Serialize};

pub const VERSION: u32 = 1;

#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct WorkLog {
    pub version: u32,
    pub exported_at: Option<DateTime<FixedOffset>>,
    pub exported_by: Option<String>,
    pub timezone: Option<String>,
    pub places: Vec<Place>,
    pub trips: Vec<Trip>,
    pub segments: Vec<Segment>,
    pub notes: Vec<Note>,
    /// Ids of entries marked with a leading "x".
    pub deletions: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Place {
    pub id: String,
    pub name: String,
    pub kind: String,
    pub lat: Option<f64>,
    pub lon: Option<f64>,
    pub radius: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Trip {
    pub id: Option<String>,
    pub start: NaiveDateTime,
    pub end: Option<NaiveDateTime>,
    pub state: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Segment {
    /// None for a line added by hand; the companion gives its own entries "pc…" ids.
    pub id: Option<String>,
    pub start: NaiveDateTime,
    /// None while running.
    pub end: Option<NaiveDateTime>,
    pub kind: String,
    pub at: Option<String>,
    pub transport: Option<String>,
    /// Some(true) "driver", Some(false) "passenger".
    pub driver: Option<bool>,
    pub label: Option<String>,
    pub state: Option<String>,
    pub source: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Note {
    pub id: Option<String>,
    pub at: NaiveDateTime,
    pub lang: String,
    pub text: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Issue {
    pub line: usize,
    pub message: String,
}

pub const PLACE_KINDS: [&str; 4] = ["home", "work-site", "customer", "private"];
pub const SEGMENT_KINDS: [&str; 4] = ["work", "travel", "break", "private"];
pub const TRANSPORTS: [&str; 7] = ["car", "train", "plane", "bus", "bike", "walk", "other"];
pub const STATES: [&str; 3] = ["detected", "confirmed", "edited"];
pub const SOURCES: [&str; 6] = ["phone", "watch", "geofence", "pc", "import", "track"];

// MARK: parsing

pub fn parse(text: &str) -> (WorkLog, Vec<Issue>) {
    let mut log = WorkLog { version: VERSION, ..Default::default() };
    let mut issues = Vec::new();
    let lines: Vec<&str> = text.split('\n').map(|l| l.trim_end_matches('\r')).collect();

    for raw in &lines {
        let line = raw.trim_matches(|c| c == ' ' || c == '\t');
        let Some(rest) = line.strip_prefix("# ") else { continue };
        let Some((key, value)) = rest.split_once(' ') else { continue };
        match key {
            "timezone" => log.timezone = Some(value.to_string()),
            "exported" => {
                let p: Vec<&str> = value.split(' ').collect();
                if let Some(first) = p.first() {
                    log.exported_at = DateTime::parse_from_rfc3339(first).ok();
                }
                if p.len() >= 3 && p[1] == "by" {
                    log.exported_by = Some(p[2].to_string());
                }
            }
            "waybook" => {
                if let Ok(v) = value.replace("log v", "").parse() {
                    log.version = v;
                }
            }
            _ => {}
        }
    }

    for (index, raw) in lines.iter().enumerate() {
        let line = raw.trim_matches(|c| c == ' ' || c == '\t');
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if let Err(message) = parse_line(line, &mut log) {
            issues.push(Issue { line: index + 1, message });
        }
    }
    (log, issues)
}

fn parse_line(line: &str, log: &mut WorkLog) -> Result<(), String> {
    let mut tokens = tokenize(line)?;
    let mut deleted = false;
    if tokens.first().map(String::as_str) == Some("x") {
        deleted = true;
        tokens.remove(0);
    }
    let id = match tokens.last() {
        Some(t) if t.starts_with('#') && t.chars().count() > 1 => Some(t[1..].to_string()),
        _ => None,
    };
    if id.is_some() {
        tokens.pop();
    }
    if deleted {
        let id = id.ok_or("a deleted line needs its #id")?;
        log.deletions.push(id);
        return Ok(());
    }
    let Some(head) = tokens.first() else { return Ok(()) };
    match head.as_str() {
        "place" => log.places.push(parse_place(&tokens)?),
        "trip" => {
            let (start, end, rest) = parse_span(&tokens[1..])?;
            let state = rest.iter().find(|t| STATES.contains(&t.as_str())).cloned();
            log.trips.push(Trip { id, start, end, state });
        }
        _ => {
            if tokens.len() >= 4 && tokens[2] == "note" {
                log.notes.push(parse_note(&tokens, id)?);
            } else {
                log.segments.push(parse_segment(&tokens, id)?);
            }
        }
    }
    Ok(())
}

fn parse_place(t: &[String]) -> Result<Place, String> {
    if t.len() < 4 || !PLACE_KINDS.contains(&t[3].as_str()) {
        return Err("place needs: place <id> \"<name>\" <kind>".into());
    }
    let mut place = Place { id: t[1].clone(), name: t[2].clone(), kind: t[3].clone(), lat: None, lon: None, radius: None };
    for token in &t[4..] {
        if let Some(r) = token.strip_prefix('r').and_then(|r| r.parse::<f64>().ok()) {
            place.radius = Some(r);
        } else {
            let c: Vec<f64> = token.split(',').filter_map(|x| x.parse().ok()).collect();
            if c.len() == 2 {
                place.lat = Some(c[0]);
                place.lon = Some(c[1]);
            }
        }
    }
    Ok(place)
}

fn parse_note(t: &[String], id: Option<String>) -> Result<Note, String> {
    let err = || "note needs: <date> <HH:MM> note <lang> \"<text>\"".to_string();
    let day = parse_day(&t[0]).ok_or_else(err)?;
    let at = parse_hm(&t[1]).ok_or_else(err)?;
    if t.len() < 5 {
        return Err(err());
    }
    Ok(Note { id, at: day.and_time(at), lang: t[3].clone(), text: t[4].clone() })
}

fn parse_segment(t: &[String], id: Option<String>) -> Result<Segment, String> {
    let (start, end, rest) = parse_span(t)?;
    let kind = rest.first().cloned().unwrap_or_default();
    if !SEGMENT_KINDS.contains(&kind.as_str()) {
        return Err(format!("unknown kind '{kind}' (work, travel, break, private)"));
    }
    let mut seg = Segment {
        id, start, end, kind, at: None, transport: None, driver: None, label: None, state: None, source: None,
    };
    for token in rest.iter().skip(1) {
        if let Some((key, value)) = token.split_once('=') {
            match key {
                "at" => seg.at = Some(value.to_string()),
                "transport" => {
                    if !TRANSPORTS.contains(&value) {
                        return Err(format!("unknown transport '{value}'"));
                    }
                    seg.transport = Some(value.to_string());
                }
                "label" => seg.label = Some(value.to_string()),
                // Like the phone: an unknown source is ignored, not an error.
                "source" => seg.source = SOURCES.contains(&value).then(|| value.to_string()),
                _ => return Err(format!("unknown attribute '{key}'")),
            }
        } else if token == "driver" {
            seg.driver = Some(true);
        } else if token == "passenger" {
            seg.driver = Some(false);
        } else if STATES.contains(&token.as_str()) {
            seg.state = Some(token.clone());
        } else {
            return Err(format!("unexpected '{token}'"));
        }
    }
    Ok(seg)
}

/// "<date> <HH:MM>-<HH:MM>[+N]" or "-?" while running; returns the remaining tokens.
fn parse_span(t: &[String]) -> Result<(NaiveDateTime, Option<NaiveDateTime>, Vec<String>), String> {
    if t.len() < 2 {
        return Err("expected a date like 2026-11-17".into());
    }
    let day = parse_day(&t[0]).ok_or("expected a date like 2026-11-17")?;
    let span_err = "expected a time span like 08:30-12:15";
    let (from, to) = t[1].split_once('-').ok_or(span_err)?;
    let start = day.and_time(parse_hm(from).ok_or(span_err)?);
    let mut end = None;
    if to != "?" {
        let (to, plus) = match to.split_once('+') {
            Some((a, b)) => (a, b.parse::<i64>().unwrap_or(0)),
            None => (to, 0),
        };
        let e = (day + Duration::days(plus)).and_time(parse_hm(to).ok_or(span_err)?);
        if e <= start {
            return Err("end is not after start (use +1 for the next day)".into());
        }
        end = Some(e);
    }
    Ok((start, end, t[2..].to_vec()))
}

fn parse_day(s: &str) -> Option<NaiveDate> {
    let p: Vec<i32> = s.split('-').filter_map(|x| x.parse().ok()).collect();
    if p.len() != 3 || !(1..=12).contains(&p[1]) || !(1..=31).contains(&p[2]) {
        return None;
    }
    NaiveDate::from_ymd_opt(p[0], p[1] as u32, p[2] as u32)
}

fn parse_hm(s: &str) -> Option<NaiveTime> {
    let p: Vec<u32> = s.split(':').filter_map(|x| x.parse().ok()).collect();
    if p.len() != 2 || p[0] > 23 || p[1] > 59 {
        return None;
    }
    NaiveTime::from_hms_opt(p[0], p[1], 0)
}

/// Splits on spaces; double quotes group, with \" \\ \n escapes inside. `key="a b"` stays
/// one token with the quotes removed.
pub fn tokenize(line: &str) -> Result<Vec<String>, String> {
    let mut tokens = Vec::new();
    let mut current = String::new();
    let mut in_quotes = false;
    let mut has_token = false;
    let mut chars = line.chars();
    while let Some(c) = chars.next() {
        if in_quotes {
            if c == '\\' {
                let n = chars.next().ok_or("unfinished escape")?;
                current.push(if n == 'n' { '\n' } else { n });
            } else if c == '"' {
                in_quotes = false;
            } else {
                current.push(c);
            }
        } else if c == '"' {
            in_quotes = true;
            has_token = true;
        } else if c == ' ' || c == '\t' {
            if has_token {
                tokens.push(std::mem::take(&mut current));
            }
            current.clear();
            has_token = false;
        } else {
            current.push(c);
            has_token = true;
        }
    }
    if in_quotes {
        return Err("missing closing quote".into());
    }
    if has_token {
        tokens.push(current);
    }
    Ok(tokens)
}

// MARK: writing

pub fn quote(s: &str) -> String {
    format!("\"{}\"", s.replace('\\', "\\\\").replace('"', "\\\"").replace('\n', "\\n"))
}

fn hm(t: &NaiveDateTime) -> String {
    t.format("%H:%M").to_string()
}

/// "2026-11-17 08:31-12:15", "… 23:30-01:15+1", "… 08:05-?" while running.
pub fn span(start: &NaiveDateTime, end: &Option<NaiveDateTime>) -> String {
    let mut s = format!("{} {}-", start.date(), hm(start));
    match end {
        Some(e) => {
            s += &hm(e);
            let days = (e.date() - start.date()).num_days();
            if days > 0 {
                s += &format!("+{days}");
            }
        }
        None => s.push('?'),
    }
    s
}

pub fn segment_line(seg: &Segment) -> String {
    let mut parts = vec![span(&seg.start, &seg.end), seg.kind.clone()];
    if let Some(at) = &seg.at {
        parts.push(format!("at={at}"));
    }
    if let Some(t) = &seg.transport {
        parts.push(format!("transport={t}"));
    }
    if let Some(d) = seg.driver {
        parts.push(if d { "driver" } else { "passenger" }.into());
    }
    if let Some(l) = &seg.label {
        parts.push(format!("label={}", quote(l)));
    }
    if let Some(src) = &seg.source {
        if src == "pc" || src == "import" {
            parts.push(format!("source={src}"));
        }
    }
    if let Some(st) = &seg.state {
        parts.push(st.clone());
    }
    if let Some(id) = &seg.id {
        parts.push(format!("#{id}"));
    }
    parts.join(" ")
}

pub fn note_line(note: &Note) -> String {
    let mut s = format!("{} {} note {} {}", note.at.date(), hm(&note.at), note.lang, quote(&note.text));
    if let Some(id) = &note.id {
        s += &format!(" #{id}");
    }
    s
}

pub fn trip_line(trip: &Trip) -> String {
    let mut parts = vec!["trip".to_string(), span(&trip.start, &trip.end)];
    if let Some(st) = &trip.state {
        parts.push(st.clone());
    }
    if let Some(id) = &trip.id {
        parts.push(format!("#{id}"));
    }
    parts.join(" ")
}

pub fn place_line(p: &Place) -> String {
    let mut s = format!("place {} {} {}", p.id, quote(&p.name), p.kind);
    if let (Some(lat), Some(lon)) = (p.lat, p.lon) {
        s += &format!(" {lat:.5},{lon:.5}");
        if let Some(r) = p.radius {
            s += &format!(" r{r:.0}");
        }
    }
    s
}

/// The whole log; `range` is (first day, last day) for the header.
pub fn write(log: &WorkLog, range: Option<(NaiveDate, NaiveDate)>) -> String {
    let mut lines = vec![format!("# waybook log v{}", log.version)];
    if let Some(at) = &log.exported_at {
        lines.push(format!("# exported {} by {}", at.to_rfc3339(), log.exported_by.as_deref().unwrap_or("pc")));
    }
    if let Some((a, b)) = range {
        lines.push(format!("# range {a} {b}"));
    }
    if let Some(tz) = &log.timezone {
        lines.push(format!("# timezone {tz}"));
    }
    lines.push(String::new());
    for p in &log.places {
        lines.push(place_line(p));
    }
    if !log.places.is_empty() {
        lines.push(String::new());
    }
    for t in &log.trips {
        lines.push(trip_line(t));
    }
    let mut items: Vec<(NaiveDateTime, String)> = log.segments.iter().map(|s| (s.start, segment_line(s))).collect();
    items.extend(log.notes.iter().map(|n| (n.at, note_line(n))));
    items.sort_by_key(|a| a.0);
    lines.extend(items.into_iter().map(|i| i.1));
    lines.extend(log.deletions.iter().map(|id| format!("x #{id}")));
    lines.join("\n") + "\n"
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;
    use std::path::PathBuf;

    fn fixtures() -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/worklog")
    }

    fn t(d: &NaiveDateTime) -> Value {
        Value::String(d.format("%Y-%m-%dT%H:%M").to_string())
    }

    fn opt<T: Into<Value> + Clone>(v: &Option<T>) -> Option<Value> {
        v.clone().map(Into::into)
    }

    /// The same neutral JSON the Swift FixtureTests compare against; absent keys mean null.
    fn mirror(log: &WorkLog, issues: &[Issue]) -> Value {
        fn obj(pairs: Vec<(&str, Option<Value>)>) -> Value {
            Value::Object(pairs.into_iter().filter_map(|(k, v)| v.map(|v| (k.to_string(), v))).collect())
        }
        obj(vec![
            ("version", Some(log.version.into())),
            ("timezone", opt(&log.timezone)),
            ("exportedBy", opt(&log.exported_by)),
            ("exportedAtUnix", log.exported_at.map(|d| d.timestamp().into())),
            ("places", Some(log.places.iter().map(|p| obj(vec![
                ("id", Some(p.id.clone().into())), ("name", Some(p.name.clone().into())),
                ("kind", Some(p.kind.clone().into())), ("lat", opt(&p.lat)), ("lon", opt(&p.lon)),
                ("radius", opt(&p.radius)),
            ])).collect())),
            ("trips", Some(log.trips.iter().map(|x| obj(vec![
                ("id", opt(&x.id)), ("start", Some(t(&x.start))), ("end", x.end.as_ref().map(t)), ("state", opt(&x.state)),
            ])).collect())),
            ("segments", Some(log.segments.iter().map(|s| obj(vec![
                ("id", opt(&s.id)), ("start", Some(t(&s.start))), ("end", s.end.as_ref().map(t)),
                ("kind", Some(s.kind.clone().into())), ("at", opt(&s.at)), ("transport", opt(&s.transport)),
                ("driver", opt(&s.driver)), ("label", opt(&s.label)), ("state", opt(&s.state)), ("source", opt(&s.source)),
            ])).collect())),
            ("notes", Some(log.notes.iter().map(|n| obj(vec![
                ("id", opt(&n.id)), ("at", Some(t(&n.at))), ("lang", Some(n.lang.clone().into())),
                ("text", Some(n.text.clone().into())),
            ])).collect())),
            ("deletions", Some(log.deletions.clone().into())),
            ("issueLines", Some(issues.iter().map(|i| i.line).collect::<Vec<_>>().into())),
        ])
    }

    /// Drops nulls so a missing key and an explicit null compare equal, and numbers compare
    /// as floats (200 vs 200.0).
    fn normalize(v: Value) -> Value {
        match v {
            Value::Object(m) => Value::Object(m.into_iter().filter(|(_, v)| !v.is_null()).map(|(k, v)| (k, normalize(v))).collect()),
            Value::Array(a) => Value::Array(a.into_iter().map(normalize).collect()),
            Value::Number(n) => serde_json::Number::from_f64(n.as_f64().unwrap()).map(Value::Number).unwrap(),
            other => other,
        }
    }

    #[test]
    fn fixtures_match() {
        let mut count = 0;
        for entry in std::fs::read_dir(fixtures()).expect("fixtures/worklog") {
            let path = entry.unwrap().path();
            if path.extension().and_then(|e| e.to_str()) != Some("log") {
                continue;
            }
            let text = std::fs::read_to_string(&path).unwrap();
            let expected: Value = serde_json::from_str(&std::fs::read_to_string(path.with_extension("json")).unwrap()).unwrap();
            let (log, issues) = parse(&text);
            assert_eq!(normalize(mirror(&log, &issues)), normalize(expected), "{}", path.display());
            count += 1;
        }
        assert!(count >= 2);
    }

    #[test]
    fn write_parses_back() {
        let text = std::fs::read_to_string(fixtures().join("basic.log")).unwrap();
        let (log, _) = parse(&text);
        let (again, issues) = parse(&write(&log, None));
        assert!(issues.is_empty(), "{issues:?}");
        assert_eq!(again, log);
    }

    #[test]
    fn quotes_round_trip() {
        let note = Note { id: None, at: NaiveDate::from_ymd_opt(2026, 11, 18).unwrap().and_hms_opt(9, 5, 0).unwrap(),
                          lang: "de".into(), text: "a \"b\"\\c\nd".into() };
        let (log, issues) = parse(&note_line(&note));
        assert!(issues.is_empty());
        assert_eq!(log.notes, vec![note]);
    }
}
