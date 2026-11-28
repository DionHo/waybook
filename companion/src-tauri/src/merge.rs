//! Phone and PC side by side (SPEC 7.3 "Merge"): the phone's entries with the changes made
//! here, plus the PC's activity where no entry explains it. Either source counts: activity
//! in a gap is proposed as work and goes to the phone as `detected` unless dismissed;
//! activity during a phone break or private time is a conflict for the user to decide.

use crate::store::{Change, Store};
use crate::worklog::{self, Note, Segment, WorkLog};
use chrono::{DateTime, Duration, FixedOffset, NaiveDate, NaiveDateTime, Offset, TimeZone, Utc};
use chrono_tz::Tz;
use serde::{Deserialize, Serialize};
use waybook_activity::Span;

pub type Interval = (NaiveDateTime, NaiveDateTime);

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EntryView {
    pub id: String,
    pub start: NaiveDateTime,
    pub end: Option<NaiveDateTime>,
    pub kind: String,
    pub at: Option<String>,
    pub place_name: Option<String>,
    pub transport: Option<String>,
    pub driver: Option<bool>,
    pub label: Option<String>,
    pub state: String,
    pub source: Option<String>,
    /// "phone" or "pc".
    pub origin: &'static str,
    /// Changed or added here and not exported yet.
    pub pending: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Proposal {
    pub start: NaiveDateTime,
    pub end: NaiveDateTime,
    /// "gap": PC activity, nothing on the phone; "conflict": PC activity during a phone break
    /// or private time; "calendar": a meeting with nothing on the phone or the PC.
    pub kind: &'static str,
    pub overlaps: Option<String>,
    /// The meeting's title for "calendar".
    pub title: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct NoteView {
    pub id: Option<String>,
    /// When it was written (or the time chosen for a past day).
    pub at: NaiveDateTime,
    pub lang: String,
    pub text: String,
    pub origin: &'static str,
    /// The times the text refers to ("die letzte halbe Stunde …"); empty for a plain note.
    pub pieces: Vec<crate::describe::Piece>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DayView {
    pub day: NaiveDate,
    pub entries: Vec<EntryView>,
    pub proposals: Vec<Proposal>,
    pub notes: Vec<NoteView>,
    /// The PC's activity that day (merged across short breaks).
    pub activity: Vec<Interval>,
    pub events: Vec<crate::calendar::CalEvent>,
    pub worked_minutes: i64,
    pub pc_minutes: i64,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DaySummary {
    pub day: NaiveDate,
    pub worked_minutes: i64,
    pub pc_minutes: i64,
    pub proposals: usize,
    pub conflicts: usize,
    pub detected: usize,
    pub pending: usize,
}

/// What the UI sends to change or add an entry.
#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EntryInput {
    pub id: Option<String>,
    pub start: NaiveDateTime,
    pub end: NaiveDateTime,
    pub kind: String,
    pub at: Option<String>,
    pub label: Option<String>,
    pub transport: Option<String>,
    pub driver: Option<bool>,
}

pub fn new_id() -> String {
    format!("pc{}", &uuid::Uuid::new_v4().simple().to_string()[..10])
}

/// The time zone of the phone's log, else the PC's.
pub fn time_zone(phone: Option<&WorkLog>) -> Tz {
    phone
        .and_then(|l| l.timezone.as_deref())
        .and_then(|z| z.parse().ok())
        .or_else(|| iana_time_zone::get_timezone().ok().and_then(|z| z.parse().ok()))
        .unwrap_or(chrono_tz::UTC)
}

pub fn local(tz: Tz, t: DateTime<Utc>) -> NaiveDateTime {
    t.with_timezone(&tz).naive_local()
}

/// The merged view over a store.
pub struct Merge<'a> {
    pub store: &'a Store,
    pub phone: Option<WorkLog>,
    pub tz: Tz,
    pub current: Option<Span>,
    pub now: DateTime<Utc>,
}

impl<'a> Merge<'a> {
    pub fn new(store: &'a Store, current: Option<Span>, now: DateTime<Utc>) -> Self {
        let phone = store.state.phone_log.as_deref().map(|t| worklog::parse(t).0);
        let tz = time_zone(phone.as_ref());
        Merge { store, phone, tz, current, now }
    }

    fn now_local(&self) -> NaiveDateTime {
        local(self.tz, self.now)
    }

    /// The phone's entries with the changes made here, plus entries added here.
    pub fn entries(&self) -> Vec<EntryView> {
        let st = &self.store.state;
        let places = self.places();
        let place_name = |id: &Option<String>| {
            id.as_ref().and_then(|id| places.iter().find(|p| &p.id == id).map(|p| p.name.clone()))
        };
        let view = |seg: &Segment, origin: &'static str, pending: bool| EntryView {
            id: seg.id.clone().unwrap_or_default(),
            start: seg.start,
            end: seg.end,
            kind: seg.kind.clone(),
            place_name: place_name(&seg.at),
            at: seg.at.clone(),
            transport: seg.transport.clone(),
            driver: seg.driver,
            label: seg.label.clone(),
            state: seg.state.clone().unwrap_or_else(|| "detected".into()),
            source: seg.source.clone(),
            origin,
            pending,
        };
        let mut out = Vec::new();
        if let Some(log) = &self.phone {
            for seg in &log.segments {
                let Some(id) = &seg.id else { continue };
                if st.deleted.contains_key(id) {
                    continue;
                }
                match st.edits.get(id) {
                    Some(c) => out.push(view(&c.item, "phone", c.exported_at.is_none())),
                    None => out.push(view(seg, "phone", false)),
                }
            }
        }
        for c in &st.added {
            out.push(view(&c.item, "pc", c.exported_at.is_none()));
        }
        out.sort_by_key(|a| a.start);
        out
    }

    /// The phone's places with the map edits made here, plus places added here.
    pub fn places(&self) -> Vec<worklog::Place> {
        let edits = &self.store.state.place_edits;
        let mut out: Vec<worklog::Place> = self
            .phone
            .iter()
            .flat_map(|l| l.places.iter())
            .map(|p| edits.get(&p.id).map(|c| c.item.clone()).unwrap_or_else(|| p.clone()))
            .collect();
        for c in edits.values() {
            if !out.iter().any(|p| p.id == c.item.id) {
                out.push(c.item.clone());
            }
        }
        out
    }

    /// PC activity as wall-clock intervals, short breaks closed.
    pub fn activity(&self) -> Vec<Interval> {
        let mut spans: Vec<Span> = self.store.spans.clone();
        spans.extend(self.current);
        let mut list: Vec<Interval> =
            spans.iter().map(|s| (local(self.tz, s.start), local(self.tz, s.end))).collect();
        list.sort();
        merge_close(list, Duration::minutes(self.store.state.settings.idle_minutes))
    }

    pub fn day(&self, day: NaiveDate) -> DayView {
        let (from, to) = day_bounds(day);
        let now = self.now_local();
        let entries: Vec<EntryView> = self
            .entries()
            .into_iter()
            .filter(|e| e.start < to && e.end.unwrap_or(now) > from)
            .collect();
        let activity = clip(&self.activity(), from, to);
        let events: Vec<crate::calendar::CalEvent> =
            self.store.state.calendar.iter().filter(|e| e.start < to && e.end > from).cloned().collect();
        let proposals = self.proposals_in(&entries, &activity, &events);
        let mut notes: Vec<NoteView> = Vec::new();
        if let Some(log) = &self.phone {
            notes.extend(log.notes.iter().filter(|n| n.at >= from && n.at < to).map(|n| note_view(n, "phone")));
        }
        notes.extend(self.store.state.notes.iter().map(|c| &c.item).filter(|n| n.at >= from && n.at < to).map(|n| note_view(n, "pc")));
        notes.sort_by_key(|a| a.at);
        let worked = clip(&active_intervals(&entries, now), from, to);
        DayView {
            day,
            worked_minutes: minutes(&worked),
            pc_minutes: minutes(&activity),
            entries,
            proposals,
            notes,
            activity,
            events,
        }
    }

    pub fn summary(&self, day: NaiveDate) -> DaySummary {
        let d = self.day(day);
        DaySummary {
            day,
            worked_minutes: d.worked_minutes,
            pc_minutes: d.pc_minutes,
            proposals: d.proposals.iter().filter(|p| p.kind == "gap").count(),
            conflicts: d.proposals.iter().filter(|p| p.kind != "gap").count(),
            detected: d.entries.iter().filter(|e| e.state == "detected").count(),
            pending: d.entries.iter().filter(|e| e.pending).count(),
        }
    }

    fn proposals_in(&self, entries: &[EntryView], activity: &[Interval], events: &[crate::calendar::CalEvent]) -> Vec<Proposal> {
        let now = self.now_local();
        let min = Duration::minutes(self.store.state.settings.min_proposal_minutes);
        let covered = active_intervals(entries, now);
        let mut uncovered = subtract(activity, &covered);
        uncovered = subtract(&uncovered, &self.store.state.dismissed);
        let mut out = Vec::new();
        for (s, e) in uncovered {
            // Split at breaks and private time: those parts are conflicts.
            let mut gaps = vec![(s, e)];
            for entry in entries.iter().filter(|x| x.kind == "break" || x.kind == "private") {
                let soft = (entry.start, entry.end.unwrap_or(now));
                let inside = intersect(&[(s, e)], &[soft]);
                for (a, b) in inside {
                    if b - a >= min {
                        out.push(Proposal { start: a, end: b, kind: "conflict", overlaps: Some(entry.id.clone()), title: None });
                    }
                }
                gaps = subtract(&gaps, &[soft]);
            }
            for (a, b) in gaps {
                if b - a >= min {
                    out.push(Proposal { start: a, end: b, kind: "gap", overlaps: None, title: None });
                }
            }
        }
        // Meetings nobody recorded: not on the phone, no PC activity (a meeting room, the
        // laptop closed). A calendar entry doesn't prove you were there, so it waits for you.
        let busy: Vec<Interval> = covered.iter().chain(activity.iter()).copied().collect();
        for ev in events.iter().filter(|e| e.is_meeting()) {
            let left = subtract(&subtract(&[(ev.start, ev.end)], &busy), &self.store.state.dismissed);
            for (a, b) in left {
                if b - a >= min {
                    out.push(Proposal { start: a, end: b, kind: "calendar", overlaps: None, title: Some(ev.title.clone()) });
                }
            }
        }
        out.sort_by_key(|p| p.start);
        out
    }

    /// Days with PC activity or entries, newest first, within `days` back from today.
    pub fn recent_days(&self, days: i64) -> Vec<NaiveDate> {
        let today = self.now_local().date();
        (0..days).map(|i| today - Duration::days(i)).collect()
    }

    /// Recent descriptions for the prompt's chips, newest first, without duplicates.
    pub fn recent_descriptions(&self, limit: usize) -> Vec<String> {
        let mut all: Vec<(NaiveDateTime, String)> = self.store.state.notes.iter().map(|c| (c.item.at, c.item.text.clone())).collect();
        if let Some(log) = &self.phone {
            all.extend(log.notes.iter().map(|n| (n.at, n.text.clone())));
        }
        all.sort_by_key(|n| std::cmp::Reverse(n.0));
        let mut out: Vec<String> = Vec::new();
        for (_, text) in all {
            let t = text.trim().to_string();
            if !t.is_empty() && t.chars().count() <= 80 && !out.contains(&t) {
                out.push(t);
            }
            if out.len() == limit {
                break;
            }
        }
        out
    }

    /// Past meetings not sent to the phone yet, as descriptions with their time range.
    pub fn calendar_notes(&self) -> Vec<Note> {
        let st = &self.store.state;
        if !st.settings.send_calendar {
            return Vec::new();
        }
        let now = self.now_local();
        let suffix = if crate::is_german() { "Kalender" } else { "calendar" };
        st.calendar
            .iter()
            .filter(|e| e.is_meeting() && e.end <= now && e.start >= now - Duration::days(62))
            .filter(|e| !st.calendar_sent.contains_key(&e.note_id()))
            .map(|e| Note {
                id: Some(e.note_id()),
                // Written at the end: "09:00–10:30 …" then reads as that range on the phone.
                at: e.end,
                lang: if crate::is_german() { "de".into() } else { "en".into() },
                text: format!("{}–{} {} ({suffix})", e.start.format("%H:%M"), e.end.format("%H:%M"), e.title.trim()),
            })
            .collect()
    }

    /// Changes not exported yet, plus activity that would be proposed.
    pub fn pending_count(&self) -> usize {
        let st = &self.store.state;
        let changes = st.edits.values().filter(|c| c.exported_at.is_none()).count()
            + st.added.iter().filter(|c| c.exported_at.is_none()).count()
            + st.notes.iter().filter(|c| c.exported_at.is_none()).count()
            + st.deleted.values().filter(|e| e.is_none()).count()
            + st.place_edits.values().filter(|c| c.exported_at.is_none()).count()
            + self.calendar_notes().len();
        let gaps: usize = self.recent_days(62).into_iter().map(|d| self.summary(d).proposals).sum();
        changes + gaps
    }
}

// MARK: changes

impl Store {
    fn phone_segment(&self, id: &str) -> Option<Segment> {
        let text = self.state.phone_log.as_deref()?;
        worklog::parse(text).0.segments.into_iter().find(|s| s.id.as_deref() == Some(id))
    }

    pub fn save_entry(&mut self, input: EntryInput) -> Result<String, String> {
        if input.end <= input.start {
            return Err("The end must be after the start.".into());
        }
        if !worklog::SEGMENT_KINDS.contains(&input.kind.as_str()) {
            return Err(format!("Unknown kind {}", input.kind));
        }
        let label = input.label.map(|l| l.trim().to_string()).filter(|l| !l.is_empty());
        let make = |id: Option<String>, base: Option<&Segment>, state: &str| Segment {
            id,
            start: input.start,
            end: Some(input.end),
            kind: input.kind.clone(),
            at: input.at.clone().or_else(|| base.and_then(|b| b.at.clone())),
            transport: if input.kind == "travel" { input.transport.clone() } else { None },
            driver: if input.transport.as_deref() == Some("car") { input.driver } else { None },
            label: label.clone(),
            state: Some(state.into()),
            source: base.and_then(|b| b.source.clone()).or(Some("pc".into())),
        };
        match input.id {
            Some(id) if id.starts_with("pc") => {
                let c = self.state.added.iter_mut().find(|c| c.item.id.as_deref() == Some(&id)).ok_or("Entry not found")?;
                let base = c.item.clone();
                c.item = make(Some(id.clone()), Some(&base), "edited");
                c.exported_at = None;
                self.save();
                Ok(id)
            }
            Some(id) => {
                let base = self.phone_segment(&id).ok_or("Entry not found")?;
                if base.end.is_none() {
                    return Err("A running entry can't be changed. Stop it on the iPhone first.".into());
                }
                let mut seg = make(Some(id.clone()), Some(&base), "edited");
                seg.source = base.source.clone();
                self.state.edits.insert(id.clone(), Change::new(seg));
                self.save();
                Ok(id)
            }
            None => {
                let id = new_id();
                self.state.added.push(Change::new(make(Some(id.clone()), None, "edited")));
                self.save();
                Ok(id)
            }
        }
    }

    /// Sets an entry's label, keeping everything else (phone entries become changes).
    pub fn set_label(&mut self, id: &str, label: &str) -> Result<(), String> {
        let label = Some(label.trim().to_string()).filter(|l| !l.is_empty());
        if let Some(c) = self.state.added.iter_mut().find(|c| c.item.id.as_deref() == Some(id)) {
            c.item.label = label;
            c.exported_at = None;
        } else {
            let mut seg = self.state.edits.get(id).map(|c| c.item.clone()).or_else(|| self.phone_segment(id)).ok_or("Entry not found")?;
            if seg.end.is_none() {
                return Err("A running entry can't be changed.".into());
            }
            seg.label = label;
            if seg.state.as_deref() == Some("detected") {
                seg.state = Some("edited".into());
            }
            self.state.edits.insert(id.to_string(), Change::new(seg));
        }
        self.save();
        Ok(())
    }

    pub fn delete_entry(&mut self, id: &str) {
        if id.starts_with("pc") {
            self.state.added.retain(|c| c.item.id.as_deref() != Some(id));
        } else {
            self.state.edits.remove(id);
            self.state.deleted.insert(id.to_string(), None);
        }
        self.save();
    }

    /// Marks detected phone entries as confirmed (the phone confirms them on import).
    pub fn confirm(&mut self, ids: &[String]) {
        for id in ids {
            if let Some(c) = self.state.added.iter_mut().find(|c| c.item.id.as_deref() == Some(id.as_str())) {
                c.item.state = Some("confirmed".into());
                c.exported_at = None;
                continue;
            }
            let current = self.state.edits.get(id).map(|c| c.item.clone()).or_else(|| self.phone_segment(id));
            if let Some(mut seg) = current {
                if seg.end.is_none() || seg.state.as_deref() == Some("confirmed") {
                    continue;
                }
                seg.state = Some("confirmed".into());
                self.state.edits.insert(id.clone(), Change::new(seg));
            }
        }
        self.save();
    }

    pub fn accept(&mut self, start: NaiveDateTime, end: NaiveDateTime, label: Option<String>) -> String {
        let id = new_id();
        self.state.added.push(Change::new(Segment {
            id: Some(id.clone()), start, end: Some(end), kind: "work".into(), at: None, transport: None, driver: None,
            label: label.filter(|l| !l.trim().is_empty()), state: Some("confirmed".into()), source: Some("pc".into()),
        }));
        self.save();
        id
    }

    /// Replaces the calendar entries of the days `range` covers with `events`.
    pub fn import_calendar(&mut self, events: Vec<crate::calendar::CalEvent>, range: (NaiveDate, NaiveDate)) -> usize {
        let (from, to) = (day_bounds(range.0).0, day_bounds(range.1).1);
        self.state.calendar.retain(|e| e.end <= from || e.start >= to);
        let n = events.len();
        self.state.calendar.extend(events);
        self.state.calendar.sort_by_key(|e| e.start);
        self.save();
        n
    }

    pub fn save_place(&mut self, place: worklog::Place) -> Result<String, String> {
        if place.name.trim().is_empty() {
            return Err("A place needs a name.".into());
        }
        if !worklog::PLACE_KINDS.contains(&place.kind.as_str()) {
            return Err(format!("Unknown kind {}", place.kind));
        }
        let mut place = place;
        if place.id.is_empty() {
            place.id = new_id();
        }
        let id = place.id.clone();
        self.state.place_edits.insert(id.clone(), Change::new(place));
        self.save();
        Ok(id)
    }

    pub fn dismiss(&mut self, start: NaiveDateTime, end: NaiveDateTime) {
        self.state.dismissed.push((start, end));
        self.save();
    }

    pub fn add_note(&mut self, at: NaiveDateTime, text: &str, lang: &str) -> String {
        let id = new_id();
        self.state.notes.push(Change::new(Note { id: Some(id.clone()), at, lang: lang.into(), text: text.trim().into() }));
        self.save();
        id
    }

    /// Takes a new log from the phone. Changes already exported before the phone made this
    /// log are now in it (or were overruled there), so they are dropped here.
    pub fn import_phone_log(&mut self, text: &str, now: DateTime<Utc>) -> (WorkLog, Vec<worklog::Issue>) {
        let (log, issues) = worklog::parse(text);
        let made = log.exported_at.map(|t| t.with_timezone(&Utc)).unwrap_or(now);
        let delivered = |c: &Option<DateTime<Utc>>| c.is_some_and(|e| e <= made);
        let st = &mut self.state;
        st.edits.retain(|_, c| !delivered(&c.exported_at));
        st.added.retain(|c| !delivered(&c.exported_at));
        st.notes.retain(|c| !delivered(&c.exported_at));
        st.deleted.retain(|_, e| !delivered(e));
        st.place_edits.retain(|_, c| !delivered(&c.exported_at));
        // Anything the phone already has under the same id is the phone's now.
        let ids: Vec<String> = log.segments.iter().chain(std::iter::empty()).filter_map(|s| s.id.clone()).collect();
        st.added.retain(|c| !c.item.id.as_ref().is_some_and(|id| ids.contains(id)));
        let note_ids: Vec<String> = log.notes.iter().filter_map(|n| n.id.clone()).collect();
        st.notes.retain(|c| !c.item.id.as_ref().is_some_and(|id| note_ids.contains(id)));
        st.phone_log = Some(text.to_string());
        st.phone_imported_at = Some(now);
        self.save();
        (log, issues)
    }

    /// The corrections for the phone: every change not yet delivered, plus PC activity in
    /// gaps as `detected` work. Returns the file text and how many lines it carries.
    pub fn export(&mut self, current: Option<Span>, now: DateTime<Utc>) -> (String, usize) {
        let (gaps, tz, phone_made, calendar_notes) = {
            let m = Merge::new(self, current, now);
            let gaps: Vec<Proposal> = m
                .recent_days(62)
                .into_iter()
                .flat_map(|d| m.day(d).proposals)
                .filter(|p| p.kind == "gap")
                .collect();
            (gaps, m.tz, m.phone.as_ref().and_then(|l| l.exported_at), m.calendar_notes())
        };
        for p in gaps {
            // Kept with an id, so exporting again doesn't add the same activity twice.
            self.state.added.push(Change::new(Segment {
                id: Some(new_id()), start: p.start, end: Some(p.end), kind: "work".into(), at: None, transport: None,
                driver: None, label: None, state: Some("detected".into()), source: Some("pc".into()),
            }));
        }
        let st = &mut self.state;
        let mut log = WorkLog {
            version: worklog::VERSION,
            // The phone compares this with its own changes: it is the time of the phone log
            // the corrections are based on (now, when there is none).
            exported_at: Some(phone_made.unwrap_or_else(|| {
                let offset = tz.offset_from_utc_datetime(&now.naive_utc()).fix();
                now.with_timezone(&offset)
            })),
            exported_by: Some("pc".into()),
            timezone: Some(tz.name().to_string()),
            ..Default::default()
        };
        log.segments = st.edits.values().map(|c| c.item.clone()).chain(st.added.iter().map(|c| c.item.clone())).collect();
        log.notes = st.notes.iter().map(|c| c.item.clone()).chain(calendar_notes.iter().cloned()).collect();
        log.deletions = st.deleted.keys().cloned().collect();
        log.places = st.place_edits.values().map(|c| c.item.clone()).collect();
        let dates: Vec<NaiveDate> = log.segments.iter().map(|s| s.start.date()).chain(log.notes.iter().map(|n| n.at.date())).collect();
        let range = dates.iter().min().zip(dates.iter().max()).map(|(a, b)| (*a, *b));
        let count = log.segments.len() + log.notes.len() + log.deletions.len() + log.places.len();
        let text = worklog::write(&log, range);
        for c in st.edits.values_mut() {
            c.exported_at.get_or_insert(now);
        }
        for c in st.added.iter_mut() {
            c.exported_at.get_or_insert(now);
        }
        for c in st.notes.iter_mut() {
            c.exported_at.get_or_insert(now);
        }
        for e in st.deleted.values_mut() {
            e.get_or_insert(now);
        }
        for c in st.place_edits.values_mut() {
            c.exported_at.get_or_insert(now);
        }
        for n in &calendar_notes {
            if let Some(id) = &n.id {
                st.calendar_sent.insert(id.clone(), now);
            }
        }
        st.last_export = Some(now);
        self.save();
        (text, count)
    }
}

fn note_view(n: &Note, origin: &'static str) -> NoteView {
    NoteView {
        id: n.id.clone(), at: n.at, lang: n.lang.clone(), text: n.text.clone(), origin,
        pieces: crate::describe::pieces(&n.text, n.at),
    }
}

// MARK: intervals

pub fn day_bounds(day: NaiveDate) -> Interval {
    let from = day.and_hms_opt(0, 0, 0).unwrap();
    (from, from + Duration::days(1))
}

fn active_intervals(entries: &[EntryView], now: NaiveDateTime) -> Vec<Interval> {
    let mut list: Vec<Interval> = entries
        .iter()
        .filter(|e| e.kind == "work" || e.kind == "travel")
        .map(|e| (e.start, e.end.unwrap_or(now)))
        .filter(|(a, b)| b > a)
        .collect();
    list.sort();
    merge_close(list, Duration::zero())
}

pub fn merge_close(sorted: Vec<Interval>, gap: Duration) -> Vec<Interval> {
    let mut out: Vec<Interval> = Vec::new();
    for (s, e) in sorted {
        match out.last_mut() {
            Some(last) if s <= last.1 + gap => last.1 = last.1.max(e),
            _ => out.push((s, e)),
        }
    }
    out
}

pub fn clip(list: &[Interval], from: NaiveDateTime, to: NaiveDateTime) -> Vec<Interval> {
    list.iter().map(|(s, e)| ((*s).max(from), (*e).min(to))).filter(|(s, e)| e > s).collect()
}

pub fn subtract(list: &[Interval], cuts: &[Interval]) -> Vec<Interval> {
    let mut out = list.to_vec();
    for (cs, ce) in cuts {
        out = out
            .into_iter()
            .flat_map(|(s, e)| {
                if *ce <= s || *cs >= e {
                    vec![(s, e)]
                } else {
                    let mut parts = Vec::new();
                    if *cs > s {
                        parts.push((s, *cs));
                    }
                    if *ce < e {
                        parts.push((*ce, e));
                    }
                    parts
                }
            })
            .collect();
    }
    out
}

pub fn intersect(a: &[Interval], b: &[Interval]) -> Vec<Interval> {
    let mut out = Vec::new();
    for (s1, e1) in a {
        for (s2, e2) in b {
            let s = (*s1).max(*s2);
            let e = (*e1).min(*e2);
            if e > s {
                out.push((s, e));
            }
        }
    }
    out
}

fn minutes(list: &[Interval]) -> i64 {
    list.iter().map(|(s, e)| (*e - *s).num_minutes()).sum()
}

/// For the export header: an offset for the time zone at `now`.
pub fn offset(tz: Tz, now: DateTime<Utc>) -> FixedOffset {
    tz.offset_from_utc_datetime(&now.naive_utc()).fix()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn n(s: &str) -> NaiveDateTime {
        NaiveDateTime::parse_from_str(s, "%Y-%m-%d %H:%M").unwrap()
    }

    fn utc(s: &str) -> DateTime<Utc> {
        // Berlin in November: UTC+1.
        Utc.from_utc_datetime(&(n(s) - Duration::hours(1)))
    }

    const PHONE: &str = "# waybook log v1\n# exported 2026-12-01T20:00:00+01:00 by phone\n# timezone Europe/Berlin\n\
place office \"Office\" work-site 52.37590,9.73200 r150\n\
2026-12-01 08:00-12:00 work at=office detected #sa\n\
2026-12-01 12:00-12:45 break at=office detected #sb\n\
2026-12-01 12:45-16:30 work at=office detected #sc\n\
2026-12-01 09:00 note de \"Prüfstand\" #na\n";

    fn store() -> Store {
        let mut s = Store::memory();
        s.import_phone_log(PHONE, utc("2026-12-01 20:05"));
        // PC active 07:40-08:30 (before the phone's start), 12:10-12:40 (during the break),
        // 19:00-19:50 (evening at home, nothing on the phone).
        for (a, b) in [("2026-12-01 07:40", "2026-12-01 08:30"), ("2026-12-01 12:10", "2026-12-01 12:40"),
                       ("2026-12-01 19:00", "2026-12-01 19:50")] {
            s.spans.push(Span { start: utc(a), end: utc(b) });
        }
        s
    }

    #[test]
    fn proposals_fill_gaps_and_flag_breaks() {
        let s = store();
        let m = Merge::new(&s, None, utc("2026-12-01 21:00"));
        let d = m.day(NaiveDate::from_ymd_opt(2026, 12, 1).unwrap());
        assert_eq!(d.entries.len(), 3);
        assert_eq!(d.entries[0].place_name.as_deref(), Some("Office"));
        let p: Vec<(String, String, &str)> =
            d.proposals.iter().map(|p| (p.start.format("%H:%M").to_string(), p.end.format("%H:%M").to_string(), p.kind)).collect();
        assert_eq!(p, vec![
            ("07:40".into(), "08:00".into(), "gap"),
            ("12:10".into(), "12:40".into(), "conflict"),
            ("19:00".into(), "19:50".into(), "gap"),
        ]);
        assert_eq!(d.proposals[1].overlaps.as_deref(), Some("sb"));
        assert_eq!(d.worked_minutes, 4 * 60 + 3 * 60 + 45);
        assert_eq!(d.notes.len(), 1);
        assert!(d.notes[0].pieces.is_empty());
    }

    #[test]
    fn export_carries_changes_and_gaps_once() {
        let mut s = store();
        s.save_entry(EntryInput { id: Some("sc".into()), start: n("2026-12-01 12:45"), end: n("2026-12-01 17:00"),
                                  kind: "work".into(), at: None, label: Some("Angebot".into()), transport: None, driver: None }).unwrap();
        s.delete_entry("sb");
        s.add_note(n("2026-12-01 19:10"), "Mails beantwortet", "de");
        let now = utc("2026-12-01 21:00");
        let (text, count) = s.export(None, now);
        let (log, issues) = worklog::parse(&text);
        assert!(issues.is_empty(), "{issues:?}");
        assert_eq!(log.exported_at.unwrap().to_rfc3339(), "2026-12-01T20:00:00+01:00");
        assert_eq!(log.deletions, vec!["sb".to_string()]);
        let edited = log.segments.iter().find(|x| x.id.as_deref() == Some("sc")).unwrap();
        assert_eq!(edited.label.as_deref(), Some("Angebot"));
        assert_eq!(edited.at.as_deref(), Some("office"));
        // The break is gone, so 12:10-12:40 is a gap now; 07:40-08:00 and 19:00-19:50 too.
        let pc: Vec<&Segment> = log.segments.iter().filter(|x| x.source.as_deref() == Some("pc")).collect();
        assert_eq!(pc.len(), 3);
        assert!(pc.iter().all(|x| x.id.as_deref().unwrap().starts_with("pc") && x.state.as_deref() == Some("detected")));
        assert_eq!(count, 1 + 3 + 1 + 1);

        // Exporting again sends the same ids, nothing new.
        let (again, _) = s.export(None, now);
        let (log2, _) = worklog::parse(&again);
        assert_eq!(log2.segments.len(), log.segments.len());
        assert_eq!(Merge::new(&s, None, now).pending_count(), 0);
    }

    #[test]
    fn a_newer_phone_log_absorbs_delivered_changes() {
        let mut s = store();
        s.delete_entry("sb");
        let (_, _) = s.export(None, utc("2026-12-01 21:00"));
        assert_eq!(s.state.deleted.len(), 1);
        let newer = PHONE.replace("2026-12-01T20:00:00", "2026-12-02T08:00:00").replace("2026-12-01 12:00-12:45 break at=office detected #sb\n", "");
        s.import_phone_log(&newer, utc("2026-12-02 08:05"));
        assert!(s.state.deleted.is_empty());
        assert!(s.state.added.is_empty());
    }

    #[test]
    fn calendar_meetings_propose_and_travel_as_descriptions() {
        let mut s = store();
        let ev = |a: &str, b: &str, t: &str| crate::calendar::CalEvent { start: n(a), end: n(b), title: t.into(), all_day: false, free: false };
        s.import_calendar(vec![
            ev("2026-12-01 09:00", "2026-12-01 10:00", "Jour fixe"),
            ev("2026-12-01 17:00", "2026-12-01 18:00", "Abendcall"),
        ], (NaiveDate::from_ymd_opt(2026, 12, 1).unwrap(), NaiveDate::from_ymd_opt(2026, 12, 1).unwrap()));
        let now = utc("2026-12-01 21:00");
        let d = Merge::new(&s, None, now).day(NaiveDate::from_ymd_opt(2026, 12, 1).unwrap());
        assert_eq!(d.events.len(), 2);
        // The 09:00 meeting lies inside phone work; the evening call has nothing: proposed.
        let cal: Vec<&Proposal> = d.proposals.iter().filter(|p| p.kind == "calendar").collect();
        assert_eq!(cal.len(), 1);
        assert_eq!(cal[0].title.as_deref(), Some("Abendcall"));

        let (text, _) = s.export(None, now);
        let (log, _) = worklog::parse(&text);
        let texts: Vec<String> = log.notes.iter().map(|n| n.text.clone()).collect();
        assert!(texts.iter().any(|t| t.starts_with("09:00–10:00 Jour fixe")), "{texts:?}");
        // The phone reads the range back out of the description.
        let note = log.notes.iter().find(|n| n.text.starts_with("09:00")).unwrap();
        let pieces = crate::describe::pieces(&note.text, note.at);
        assert_eq!(pieces[0].start, Some(n("2026-12-01 09:00")));
        // Sent once.
        assert!(Merge::new(&s, None, now).calendar_notes().is_empty());
    }

    #[test]
    fn place_edits_are_exported() {
        let mut s = store();
        let mut office = Merge::new(&s, None, utc("2026-12-01 21:00")).places().into_iter().find(|p| p.id == "office").unwrap();
        office.name = "Werk 2".into();
        office.lat = Some(52.38);
        s.save_place(office).unwrap();
        let m = Merge::new(&s, None, utc("2026-12-01 21:00"));
        assert_eq!(m.day(NaiveDate::from_ymd_opt(2026, 12, 1).unwrap()).entries[0].place_name.as_deref(), Some("Werk 2"));
        let (text, _) = s.export(None, utc("2026-12-01 21:00"));
        assert!(text.contains("place office \"Werk 2\" work-site 52.38000,9.73200 r150"), "{text}");
    }

    #[test]
    fn dismissed_activity_is_not_proposed() {
        let mut s = store();
        s.dismiss(n("2026-12-01 19:00"), n("2026-12-01 19:50"));
        let m = Merge::new(&s, None, utc("2026-12-01 21:00"));
        let d = m.day(NaiveDate::from_ymd_opt(2026, 12, 1).unwrap());
        assert_eq!(d.proposals.len(), 2);
    }
}
