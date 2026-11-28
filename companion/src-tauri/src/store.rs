//! The companion's own files in the user's app data folder (no admin rights needed):
//!
//! ```text
//! state.json      the imported phone log, changes made here, settings
//! activity.jsonl  finished activity spans, one JSON object per line (UTC)
//! current.json    the span still open, so a crash or restart loses nothing
//! ```

use crate::calendar::CalEvent;
use crate::worklog::{Note, Place, Segment};
use chrono::{DateTime, NaiveDateTime, Utc};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs;
use std::io::Write;
use std::path::PathBuf;
use waybook_activity::Span;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Settings {
    /// "What are you working on?" after this much activity without a description.
    pub prompt_minutes: i64,
    pub prompts: bool,
    /// No input for this long ends a stretch of activity.
    pub idle_minutes: i64,
    /// PC activity shorter than this isn't proposed as work.
    pub min_proposal_minutes: i64,
    /// Calendar entries go to the phone as descriptions ("09:00–10:30 Title (Kalender)").
    pub send_calendar: bool,
    /// Topic suggestions through Copilot (VS Code or M365); off hides them.
    pub llm: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Settings { prompt_minutes: 30, prompts: true, idle_minutes: 5, min_proposal_minutes: 10, send_calendar: true, llm: true }
    }
}

/// A change made here, and when it went into an export (None: not exported yet).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Change<T> {
    pub item: T,
    pub exported_at: Option<DateTime<Utc>>,
}

impl<T> Change<T> {
    pub fn new(item: T) -> Self {
        Change { item, exported_at: None }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct State {
    /// The last work log from the iPhone, as imported.
    pub phone_log: Option<String>,
    pub phone_imported_at: Option<DateTime<Utc>>,
    /// Phone entries changed here, by id.
    pub edits: BTreeMap<String, Change<Segment>>,
    /// Entries added here, with "pc…" ids.
    pub added: Vec<Change<Segment>>,
    /// Descriptions typed here, with "pc…" ids.
    pub notes: Vec<Change<Note>>,
    /// Phone entries deleted here.
    pub deleted: BTreeMap<String, Option<DateTime<Utc>>>,
    /// PC activity the user said wasn't work (wall-clock spans in the log's time zone).
    pub dismissed: Vec<(NaiveDateTime, NaiveDateTime)>,
    /// Calendar entries (Outlook, Copilot, files), wall-clock.
    pub calendar: Vec<CalEvent>,
    /// Calendar descriptions already sent to the phone, by their stable id.
    pub calendar_sent: BTreeMap<String, DateTime<Utc>>,
    /// Places moved, renamed or added on the map.
    pub place_edits: BTreeMap<String, Change<Place>>,
    pub last_export: Option<DateTime<Utc>>,
    /// Activity before this counts as described (answer, "Later", or a prompt shown).
    pub prompt_covered_until: Option<DateTime<Utc>>,
    pub paused_until: Option<DateTime<Utc>>,
    /// Start at login is switched on once, on the first run; after that it's the user's.
    pub autostart_offered: bool,
    pub settings: Settings,
}

pub struct Store {
    dir: PathBuf,
    pub state: State,
    pub spans: Vec<Span>,
}

impl Store {
    pub fn open(dir: PathBuf) -> Store {
        let _ = fs::create_dir_all(&dir);
        let state = fs::read_to_string(dir.join("state.json"))
            .ok()
            .and_then(|t| serde_json::from_str(&t).ok())
            .unwrap_or_default();
        let spans = fs::read_to_string(dir.join("activity.jsonl"))
            .map(|t| t.lines().filter_map(|l| serde_json::from_str(l).ok()).collect())
            .unwrap_or_default();
        Store { dir, state, spans }
    }

    /// A store that writes nothing (tests).
    #[cfg(test)]
    pub fn memory() -> Store {
        Store { dir: PathBuf::new(), state: State::default(), spans: Vec::new() }
    }

    pub fn save(&self) {
        if self.dir.as_os_str().is_empty() {
            return;
        }
        if let Ok(text) = serde_json::to_string_pretty(&self.state) {
            // Write then rename, so a crash never leaves half a file.
            let tmp = self.dir.join("state.json.tmp");
            if fs::write(&tmp, text).is_ok() {
                let _ = fs::rename(&tmp, self.dir.join("state.json"));
            }
        }
    }

    pub fn append_span(&mut self, span: Span) {
        self.spans.push(span);
        if self.dir.as_os_str().is_empty() {
            return;
        }
        if let (Ok(line), Ok(mut file)) = (
            serde_json::to_string(&span),
            fs::OpenOptions::new().create(true).append(true).open(self.dir.join("activity.jsonl")),
        ) {
            let _ = writeln!(file, "{line}");
        }
    }

    pub fn save_current(&self, span: Option<Span>) {
        if self.dir.as_os_str().is_empty() {
            return;
        }
        let path = self.dir.join("current.json");
        match span {
            Some(s) => {
                let _ = fs::write(path, serde_json::to_string(&s).unwrap_or_default());
            }
            None => {
                let _ = fs::remove_file(path);
            }
        }
    }

    pub fn load_current(&self) -> Option<Span> {
        fs::read_to_string(self.dir.join("current.json")).ok().and_then(|t| serde_json::from_str(&t).ok())
    }

    pub fn dir(&self) -> &PathBuf {
        &self.dir
    }
}
