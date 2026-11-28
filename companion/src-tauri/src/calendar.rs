//! Calendar entries for the work PC (SPEC 7.3): pasted tables (M365 Copilot's answer, CSV,
//! Markdown), .ics files, and classic Outlook on Windows. Times are wall-clock times in the
//! user's time zone, like the work log.

use chrono::{Datelike, Duration, NaiveDate, NaiveDateTime, NaiveTime, TimeZone, Utc, Weekday};
use chrono_tz::Tz;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CalEvent {
    pub start: NaiveDateTime,
    pub end: NaiveDateTime,
    pub title: String,
    #[serde(default)]
    pub all_day: bool,
    /// Outlook's "free" entries are kept but don't count as meetings.
    #[serde(default)]
    pub free: bool,
}

impl CalEvent {
    /// Counts for prompts, proposals and descriptions.
    pub fn is_meeting(&self) -> bool {
        !self.all_day && !self.free && self.end > self.start
    }

    /// Stable id for the description sent to the phone, so sending it again changes nothing.
    pub fn note_id(&self) -> String {
        let key = format!("{}|{}|{}", self.start, self.end, self.title);
        // FNV-1a: tiny and stable across platforms and versions.
        let mut h: u64 = 0xcbf29ce484222325;
        for b in key.bytes() {
            h ^= b as u64;
            h = h.wrapping_mul(0x100000001b3);
        }
        format!("pc{:010x}", h & 0xff_ffff_ffff)
    }
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Issue {
    pub line: usize,
    pub message: String,
}

/// .ics if it looks like one, else a table.
pub fn parse(text: &str, tz: Tz, window: (NaiveDate, NaiveDate)) -> (Vec<CalEvent>, Vec<Issue>) {
    if text.contains("BEGIN:VCALENDAR") || text.contains("BEGIN:VEVENT") {
        parse_ics(text, tz, window)
    } else {
        parse_table(text)
    }
}

// MARK: tables

#[derive(Clone, Copy, PartialEq)]
enum Col {
    Start,
    End,
    Title,
    Date,
    AllDay,
    Other,
}

fn column(name: &str) -> Col {
    let n = name.trim().trim_matches('*').to_lowercase();
    let n = n.as_str();
    if ["beginn", "start", "anfang", "von", "startzeit", "beginnt", "start time", "starts", "begin"].contains(&n) {
        Col::Start
    } else if ["ende", "end", "bis", "endzeit", "end time", "ends", "endet"].contains(&n) {
        Col::End
    } else if ["betreff", "titel", "title", "subject", "termin", "name", "thema", "beschreibung", "meeting", "event"].contains(&n) {
        Col::Title
    } else if ["datum", "date", "tag", "day"].contains(&n) {
        Col::Date
    } else if ["ganztägig", "ganztaegig", "all day", "all-day", "allday"].contains(&n) {
        Col::AllDay
    } else {
        Col::Other
    }
}

fn cells(line: &str) -> Vec<String> {
    if line.contains('|') {
        let mut c: Vec<String> = line.split('|').map(|s| s.trim().to_string()).collect();
        if c.first().is_some_and(|s| s.is_empty()) {
            c.remove(0);
        }
        if c.last().is_some_and(|s| s.is_empty()) {
            c.pop();
        }
        return c;
    }
    let delim = [';', '\t', ','].into_iter().find(|d| line.contains(*d)).unwrap_or(';');
    let mut out = Vec::new();
    let mut cur = String::new();
    let mut quoted = false;
    let mut chars = line.chars().peekable();
    while let Some(c) = chars.next() {
        if quoted {
            if c == '"' {
                if chars.peek() == Some(&'"') {
                    cur.push('"');
                    chars.next();
                } else {
                    quoted = false;
                }
            } else {
                cur.push(c);
            }
        } else if c == '"' {
            quoted = true;
        } else if c == delim {
            out.push(cur.trim().to_string());
            cur.clear();
        } else {
            cur.push(c);
        }
    }
    out.push(cur.trim().to_string());
    out
}

fn date_of(s: &str) -> Option<NaiveDate> {
    let s = s.trim();
    // "Mo., 01.12.2026": a weekday in front is fine.
    let s = s.rsplit([',', ' ']).find(|p| p.chars().any(|c| c.is_ascii_digit())).unwrap_or(s);
    ["%Y-%m-%d", "%d.%m.%Y", "%d.%m.%y", "%m/%d/%Y", "%d/%m/%Y"]
        .iter()
        .find_map(|f| NaiveDate::parse_from_str(s, f).ok())
}

fn time_of(s: &str) -> Option<NaiveTime> {
    let s = s.trim().to_lowercase().replace("uhr", "").replace('.', ":");
    let s = s.trim();
    ["%H:%M", "%H:%M:%S", "%I:%M %p", "%I:%M%p", "%I %p"]
        .iter()
        .find_map(|f| NaiveTime::parse_from_str(s, f).ok())
        .or_else(|| s.parse::<u32>().ok().filter(|h| *h < 24).and_then(|h| NaiveTime::from_hms_opt(h, 0, 0)))
}

fn datetime_of(s: &str, day: Option<NaiveDate>) -> Option<NaiveDateTime> {
    let s = s.trim().replace('T', " ");
    for f in ["%Y-%m-%d %H:%M", "%Y-%m-%d %H:%M:%S", "%d.%m.%Y %H:%M", "%d.%m.%y %H:%M", "%m/%d/%Y %I:%M %p", "%m/%d/%Y %H:%M"] {
        if let Ok(d) = NaiveDateTime::parse_from_str(&s, f) {
            return Some(d);
        }
    }
    // "01.12.2026, 09:00 Uhr" and similar: date and time in one cell.
    if let Some((a, b)) = s.rsplit_once([' ', ',']) {
        if let (Some(d), Some(t)) = (date_of(a.trim_end_matches(',')), time_of(b)) {
            return Some(d.and_time(t));
        }
    }
    Some(day?.and_time(time_of(&s)?))
}

pub fn parse_table(text: &str) -> (Vec<CalEvent>, Vec<Issue>) {
    let mut events = Vec::new();
    let mut issues = Vec::new();
    let mut header: Option<Vec<Col>> = None;
    for (i, raw) in text.lines().enumerate() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with("```") {
            continue;
        }
        // Markdown separator row: |---|:---|
        if line.chars().all(|c| "|-: \t".contains(c)) {
            continue;
        }
        let row = cells(line);
        if row.len() < 2 {
            continue;
        }
        if header.is_none() {
            let cols: Vec<Col> = row.iter().map(|c| column(c)).collect();
            if cols.contains(&Col::Start) || cols.contains(&Col::Title) {
                header = Some(cols);
                continue;
            }
            // No header: start, end, title — or date, start, end, title.
            header = Some(if date_of(&row[0]).is_some() && time_of(&row[1]).is_some() && row.len() >= 4 {
                vec![Col::Date, Col::Start, Col::End, Col::Title]
            } else {
                vec![Col::Start, Col::End, Col::Title]
            });
        }
        let cols = header.as_ref().unwrap();
        let get = |c: Col| cols.iter().position(|x| *x == c).and_then(|p| row.get(p)).map(|s| s.as_str());
        let day = get(Col::Date).and_then(date_of);
        let start = get(Col::Start).and_then(|s| datetime_of(s, day));
        let mut end = get(Col::End).and_then(|s| datetime_of(s, start.map(|s| s.date()).or(day)));
        let title = get(Col::Title).unwrap_or("").trim().to_string();
        let all_day = get(Col::AllDay).is_some_and(|v| ["ja", "yes", "true", "x", "1", "wahr"].contains(&v.trim().to_lowercase().as_str()));
        let Some(start) = start else {
            issues.push(Issue { line: i + 1, message: "no start time found".into() });
            continue;
        };
        if let Some(e) = end {
            if e <= start && e.date() == start.date() && e.time() < start.time() {
                end = Some(e + Duration::days(1));
            }
        }
        let Some(end) = end.filter(|e| *e > start) else {
            issues.push(Issue { line: i + 1, message: "no end time after the start".into() });
            continue;
        };
        events.push(CalEvent { start, end, title, all_day, free: false });
    }
    (events, issues)
}

// MARK: .ics

fn unfold(text: &str) -> Vec<String> {
    let mut lines: Vec<String> = Vec::new();
    for raw in text.split('\n') {
        let raw = raw.trim_end_matches('\r');
        if (raw.starts_with(' ') || raw.starts_with('\t')) && !lines.is_empty() {
            lines.last_mut().unwrap().push_str(&raw[1..]);
        } else {
            lines.push(raw.to_string());
        }
    }
    lines
}

fn unescape(s: &str) -> String {
    s.replace("\\n", " ").replace("\\N", " ").replace("\\,", ",").replace("\\;", ";").replace("\\\\", "\\")
}

/// DTSTART;TZID=Europe/Berlin:20261201T090000, …:20261201T080000Z, …;VALUE=DATE:20261201.
fn ics_time(params: &str, value: &str, tz: Tz) -> Option<(NaiveDateTime, bool)> {
    let value = value.trim();
    if value.len() == 8 {
        let d = NaiveDate::parse_from_str(value, "%Y%m%d").ok()?;
        return Some((d.and_hms_opt(0, 0, 0)?, true));
    }
    let utc = value.ends_with('Z');
    let t = NaiveDateTime::parse_from_str(value.trim_end_matches('Z'), "%Y%m%dT%H%M%S").ok()?;
    if utc {
        return Some((Utc.from_utc_datetime(&t).with_timezone(&tz).naive_local(), false));
    }
    let zone = params.split(';').find_map(|p| p.strip_prefix("TZID=")).map(|z| z.trim_matches('"'));
    match zone.and_then(|z| z.parse::<Tz>().ok()) {
        // A named zone other than the user's: convert. Windows names ("W. Europe Standard
        // Time") are taken as the user's own zone.
        Some(z) if z != tz => z.from_local_datetime(&t).earliest().map(|d| (d.with_timezone(&tz).naive_local(), false)),
        _ => Some((t, false)),
    }
}

fn weekday(s: &str) -> Option<Weekday> {
    Some(match s.trim_start_matches(|c: char| c == '-' || c == '+' || c.is_ascii_digit()) {
        "MO" => Weekday::Mon,
        "TU" => Weekday::Tue,
        "WE" => Weekday::Wed,
        "TH" => Weekday::Thu,
        "FR" => Weekday::Fri,
        "SA" => Weekday::Sat,
        "SU" => Weekday::Sun,
        _ => return None,
    })
}

pub fn parse_ics(text: &str, tz: Tz, window: (NaiveDate, NaiveDate)) -> (Vec<CalEvent>, Vec<Issue>) {
    let mut events = Vec::new();
    let mut issues = Vec::new();
    let lines = unfold(text);
    let mut i = 0;
    while i < lines.len() {
        if lines[i].trim() != "BEGIN:VEVENT" {
            i += 1;
            continue;
        }
        let begin = i + 1;
        let mut start = None;
        let mut end = None;
        let mut duration = None;
        let mut title = String::new();
        let mut rrule = None;
        let mut exdates: Vec<NaiveDateTime> = Vec::new();
        let mut free = false;
        let mut cancelled = false;
        while i < lines.len() && lines[i].trim() != "END:VEVENT" {
            let line = &lines[i];
            if let Some((head, value)) = line.split_once(':') {
                let (name, params) = head.split_once(';').unwrap_or((head, ""));
                match name.to_uppercase().as_str() {
                    "DTSTART" => start = ics_time(params, value, tz),
                    "DTEND" => end = ics_time(params, value, tz).map(|t| t.0),
                    "DURATION" => duration = ics_duration(value),
                    "SUMMARY" => title = unescape(value),
                    "RRULE" => rrule = Some(value.to_string()),
                    "EXDATE" => exdates.extend(value.split(',').filter_map(|v| ics_time(params, v, tz).map(|t| t.0))),
                    "TRANSP" => free = value.trim() == "TRANSPARENT",
                    "STATUS" => cancelled = value.trim() == "CANCELLED",
                    _ => {}
                }
            }
            i += 1;
        }
        i += 1;
        let Some((s, all_day)) = start else {
            issues.push(Issue { line: begin, message: "event without DTSTART".into() });
            continue;
        };
        if cancelled {
            continue;
        }
        let e = end.or_else(|| duration.map(|d| s + d)).unwrap_or(if all_day { s + Duration::days(1) } else { s });
        let length = e - s;
        let mut starts = vec![s];
        if let Some(rule) = rrule {
            starts = expand(&rule, s, window);
        }
        for st in starts {
            if exdates.contains(&st) {
                continue;
            }
            let ev = CalEvent { start: st, end: st + length, title: title.clone(), all_day, free };
            if ev.end.date() >= window.0 && ev.start.date() <= window.1 {
                events.push(ev);
            }
        }
    }
    events.sort_by_key(|e| e.start);
    (events, issues)
}

fn ics_duration(v: &str) -> Option<Duration> {
    // PT1H30M, P1D
    let v = v.trim().trim_start_matches('+');
    let mut total = Duration::zero();
    let mut num = String::new();
    for c in v.chars() {
        match c {
            'P' | 'T' => {}
            '0'..='9' => num.push(c),
            'W' | 'D' | 'H' | 'M' | 'S' => {
                let n: i64 = num.parse().ok()?;
                num.clear();
                total += match c {
                    'W' => Duration::weeks(n),
                    'D' => Duration::days(n),
                    'H' => Duration::hours(n),
                    'M' => Duration::minutes(n),
                    _ => Duration::seconds(n),
                };
            }
            _ => return None,
        }
    }
    Some(total)
}

/// Occurrences of a DAILY or WEEKLY rule (INTERVAL, BYDAY, COUNT, UNTIL) within the window.
/// Monthly and yearly rules keep only the first occurrence.
fn expand(rule: &str, first: NaiveDateTime, window: (NaiveDate, NaiveDate)) -> Vec<NaiveDateTime> {
    let mut freq = "";
    let mut interval = 1i64;
    let mut count: Option<usize> = None;
    let mut until: Option<NaiveDate> = None;
    let mut byday: Vec<Weekday> = Vec::new();
    for part in rule.split(';') {
        let Some((k, v)) = part.split_once('=') else { continue };
        match k {
            "FREQ" => freq = if v == "DAILY" { "daily" } else if v == "WEEKLY" { "weekly" } else { "" },
            "INTERVAL" => interval = v.parse().unwrap_or(1).max(1),
            "COUNT" => count = v.parse().ok(),
            "UNTIL" => until = NaiveDate::parse_from_str(&v[..8.min(v.len())], "%Y%m%d").ok(),
            "BYDAY" => byday = v.split(',').filter_map(weekday).collect(),
            _ => {}
        }
    }
    if freq.is_empty() {
        return vec![first];
    }
    if byday.is_empty() {
        byday = vec![first.weekday()];
    }
    let mut out = Vec::new();
    let mut produced = 0usize;
    let mut day = first.date();
    let last = until.unwrap_or(window.1).min(window.1);
    let week_of = |d: NaiveDate| (d - first.date()).num_days().div_euclid(7);
    while day <= last {
        let hit = match freq {
            "daily" => (day - first.date()).num_days() % interval == 0,
            _ => byday.contains(&day.weekday())
                && (week_of(day - Duration::days(day.weekday().num_days_from_monday() as i64)
                    + Duration::days(first.weekday().num_days_from_monday() as i64)) % interval == 0),
        };
        if hit && day >= first.date() {
            produced += 1;
            if count.is_some_and(|c| produced > c) {
                break;
            }
            if day >= window.0 {
                out.push(day.and_time(first.time()));
            }
        }
        day += Duration::days(1);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn d(s: &str) -> NaiveDateTime {
        NaiveDateTime::parse_from_str(s, "%Y-%m-%d %H:%M").unwrap()
    }

    fn window() -> (NaiveDate, NaiveDate) {
        (NaiveDate::from_ymd_opt(2026, 11, 30).unwrap(), NaiveDate::from_ymd_opt(2026, 12, 13).unwrap())
    }

    const BERLIN: Tz = chrono_tz::Europe::Berlin;

    #[test]
    fn copilot_markdown_table() {
        let text = "Hier sind deine Termine:\n\n| Beginn | Ende | Betreff |\n|---|---|---|\n\
| 2026-12-01 09:00 | 2026-12-01 10:30 | Projektmeeting |\n| 2026-12-01 13:00 | 2026-12-01 13:30 | 1:1 mit Anna |\n";
        let (ev, issues) = parse(text, BERLIN, window());
        assert!(issues.is_empty(), "{issues:?}");
        assert_eq!(ev.len(), 2);
        assert_eq!(ev[0], CalEvent { start: d("2026-12-01 09:00"), end: d("2026-12-01 10:30"), title: "Projektmeeting".into(), all_day: false, free: false });
        assert_eq!(ev[1].title, "1:1 mit Anna");
    }

    #[test]
    fn csv_with_date_and_time_columns() {
        let text = "Datum;Beginn;Ende;Betreff\n01.12.2026;9:00;10:00;\"Review; Teil 2\"\nMo., 30.11.2026;14 Uhr;15.30 Uhr;Telko\n02.12.2026;9:00;;Kaputt\n";
        let (ev, issues) = parse_table(text);
        assert_eq!(ev.len(), 2);
        assert_eq!(ev[0].title, "Review; Teil 2");
        assert_eq!(ev[1].start, d("2026-11-30 14:00"));
        assert_eq!(ev[1].end, d("2026-11-30 15:30"));
        assert_eq!(issues.iter().map(|i| i.line).collect::<Vec<_>>(), vec![4]);
    }

    #[test]
    fn headerless_and_us_formats() {
        let (ev, _) = parse_table("12/01/2026 9:00 AM,12/01/2026 10:15 AM,Standup\n");
        assert_eq!(ev[0].start, d("2026-12-01 09:00"));
        assert_eq!(ev[0].end, d("2026-12-01 10:15"));
    }

    #[test]
    fn ics_zones_all_day_and_weekly_repeats() {
        let ics = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART;TZID=W. Europe Standard Time:20261201T090000\r\n\
DTEND;TZID=W. Europe Standard Time:20261201T100000\r\nSUMMARY:Jour fixe\\, Team\r\n\
RRULE:FREQ=WEEKLY;BYDAY=TU,TH;COUNT=3\r\nEXDATE;TZID=W. Europe Standard Time:20261203T090000\r\nEND:VEVENT\r\n\
BEGIN:VEVENT\r\nDTSTART:20261202T120000Z\r\nDURATION:PT45M\r\nSUMMARY:Call New\r\n York\r\nEND:VEVENT\r\n\
BEGIN:VEVENT\r\nDTSTART;VALUE=DATE:20261204\r\nDTEND;VALUE=DATE:20261205\r\nSUMMARY:Messe\r\nTRANSP:TRANSPARENT\r\nEND:VEVENT\r\n\
BEGIN:VEVENT\r\nDTSTART:20261205T100000\r\nDTEND:20261205T110000\r\nSUMMARY:Abgesagt\r\nSTATUS:CANCELLED\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        let (ev, issues) = parse(ics, BERLIN, window());
        assert!(issues.is_empty());
        let got: Vec<(String, String)> = ev.iter().map(|e| (e.start.format("%Y-%m-%d %H:%M").to_string(), e.title.clone())).collect();
        assert_eq!(got, vec![
            ("2026-12-01 09:00".into(), "Jour fixe, Team".into()),
            ("2026-12-02 13:00".into(), "Call NewYork".into()),
            ("2026-12-04 00:00".into(), "Messe".into()),
            ("2026-12-08 09:00".into(), "Jour fixe, Team".into()),
        ]);
        assert!(ev[2].all_day && ev[2].free && !ev[2].is_meeting());
        assert_eq!(ev[1].end, d("2026-12-02 13:45"));
    }

    #[test]
    fn note_ids_are_stable() {
        let e = CalEvent { start: d("2026-12-01 09:00"), end: d("2026-12-01 10:30"), title: "X".into(), all_day: false, free: false };
        assert_eq!(e.note_id(), e.clone().note_id());
        assert!(e.note_id().starts_with("pc") && e.note_id().len() == 12);
    }
}
