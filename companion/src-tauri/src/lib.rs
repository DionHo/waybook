//! The Waybook PC companion (SPEC 7.3): tracks activity on the work PC, asks what you are
//! working on, and merges the iPhone's work log with what the PC saw. Everything stays in
//! the user's app data folder; nothing goes over the network.

pub mod calendar;
pub mod describe;
pub mod exchange;
pub mod labels;
pub mod merge;
mod outlook;
pub mod store;
pub mod worklog;

use chrono::{DateTime, Duration, NaiveDate, NaiveDateTime, Utc};
use merge::{DayView, DaySummary, EntryInput, Merge};
use serde::Serialize;
use std::sync::{Arc, Mutex, MutexGuard};
use store::{Settings, Store};
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, WebviewUrl, WebviewWindowBuilder, WindowEvent};
use waybook_activity::{Sample, Span, Tracker};

pub struct Core {
    pub store: Store,
    pub tracker: Tracker,
    pub source: &'static str,
    pub available: bool,
    /// The running Wi-Fi exchange, to stop it.
    pub exchange: Option<Arc<std::sync::atomic::AtomicBool>>,
}

#[derive(Clone)]
pub struct Shared(Arc<Mutex<Core>>);

impl Shared {
    fn lock(&self) -> MutexGuard<'_, Core> {
        // A panic while holding the lock must not take tracking down with it.
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }
}

const SAMPLE_SECONDS: u64 = 15;

// MARK: commands

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Overview {
    tracking_source: String,
    tracking_available: bool,
    active_since: Option<NaiveDateTime>,
    paused_until: Option<NaiveDateTime>,
    phone_exported_at: Option<String>,
    phone_imported_at: Option<NaiveDateTime>,
    phone_range: Option<(NaiveDate, NaiveDate)>,
    phone_entries: usize,
    pending: usize,
    last_export: Option<NaiveDateTime>,
    timezone: String,
    today: NaiveDate,
    settings: Settings,
    data_folder: String,
}

#[tauri::command]
fn overview(state: tauri::State<'_, Shared>) -> Overview {
    let core = state.lock();
    let now = Utc::now();
    let m = Merge::new(&core.store, core.tracker.current(), now);
    let st = &core.store.state;
    let phone = m.phone.as_ref();
    let dates: Vec<NaiveDate> = phone.map(|l| l.segments.iter().map(|s| s.start.date()).collect()).unwrap_or_default();
    Overview {
        tracking_source: core.source.to_string(),
        tracking_available: core.available,
        active_since: core.tracker.current().map(|s| merge::local(m.tz, s.start)),
        paused_until: st.paused_until.filter(|p| *p > now).map(|p| merge::local(m.tz, p)),
        phone_exported_at: phone.and_then(|l| l.exported_at).map(|t| t.to_rfc3339()),
        phone_imported_at: st.phone_imported_at.map(|t| merge::local(m.tz, t)),
        phone_range: dates.iter().min().zip(dates.iter().max()).map(|(a, b)| (*a, *b)),
        phone_entries: phone.map(|l| l.segments.len()).unwrap_or(0),
        pending: m.pending_count(),
        last_export: st.last_export.map(|t| merge::local(m.tz, t)),
        timezone: m.tz.name().to_string(),
        today: merge::local(m.tz, now).date(),
        settings: st.settings.clone(),
        data_folder: core.store.dir().display().to_string(),
    }
}

#[tauri::command]
fn day(state: tauri::State<'_, Shared>, day: NaiveDate) -> DayView {
    let core = state.lock();
    Merge::new(&core.store, core.tracker.current(), Utc::now()).day(day)
}

/// `count` days ending with `last`, newest first.
#[tauri::command]
fn days(state: tauri::State<'_, Shared>, last: NaiveDate, count: i64) -> Vec<DaySummary> {
    let core = state.lock();
    let m = Merge::new(&core.store, core.tracker.current(), Utc::now());
    (0..count.clamp(1, 62)).map(|i| m.summary(last - Duration::days(i))).collect()
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ImportResult {
    entries: usize,
    notes: usize,
    issues: Vec<worklog::Issue>,
}

#[tauri::command]
fn import_phone_log(app: AppHandle, state: tauri::State<'_, Shared>, text: String) -> Result<ImportResult, String> {
    let (log, issues) = worklog::parse(&text);
    if log.segments.is_empty() && log.notes.is_empty() {
        return Err("This file has no entries. Is it a Waybook work log?".into());
    }
    let mut core = state.lock();
    let (log, issues2) = core.store.import_phone_log(&text, Utc::now());
    drop(core);
    let _ = app.emit("changed", ());
    let _ = issues;
    Ok(ImportResult { entries: log.segments.len(), notes: log.notes.len(), issues: issues2 })
}

#[tauri::command]
fn save_entry(app: AppHandle, state: tauri::State<'_, Shared>, entry: EntryInput) -> Result<String, String> {
    let id = state.lock().store.save_entry(entry)?;
    let _ = app.emit("changed", ());
    Ok(id)
}

#[tauri::command]
fn delete_entry(app: AppHandle, state: tauri::State<'_, Shared>, id: String) {
    state.lock().store.delete_entry(&id);
    let _ = app.emit("changed", ());
}

#[tauri::command]
fn confirm_entries(app: AppHandle, state: tauri::State<'_, Shared>, ids: Vec<String>) {
    state.lock().store.confirm(&ids);
    let _ = app.emit("changed", ());
}

#[tauri::command]
fn accept_proposal(app: AppHandle, state: tauri::State<'_, Shared>, start: NaiveDateTime, end: NaiveDateTime,
                   label: Option<String>) -> String {
    let id = state.lock().store.accept(start, end, label);
    let _ = app.emit("changed", ());
    id
}

#[tauri::command]
fn dismiss_proposal(app: AppHandle, state: tauri::State<'_, Shared>, start: NaiveDateTime, end: NaiveDateTime) {
    state.lock().store.dismiss(start, end);
    let _ = app.emit("changed", ());
}

/// A description, now (prompt, quick entry) or at a given time.
#[tauri::command]
fn add_note(app: AppHandle, state: tauri::State<'_, Shared>, text: String, at: Option<NaiveDateTime>) -> Result<String, String> {
    if text.trim().is_empty() {
        return Err("Empty description.".into());
    }
    let mut core = state.lock();
    let now = Utc::now();
    let tz = Merge::new(&core.store, None, now).tz;
    let lang = if is_german() { "de" } else { "en" };
    let id = core.store.add_note(at.unwrap_or_else(|| merge::local(tz, now)), &text, lang);
    core.store.state.prompt_covered_until = Some(now);
    core.store.save();
    drop(core);
    let _ = app.emit("changed", ());
    Ok(id)
}

#[tauri::command]
fn recent_descriptions(state: tauri::State<'_, Shared>) -> Vec<String> {
    let core = state.lock();
    Merge::new(&core.store, None, Utc::now()).recent_descriptions(8)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ExportResult {
    text: String,
    count: usize,
    file_name: String,
}

#[tauri::command]
fn export_log(app: AppHandle, state: tauri::State<'_, Shared>) -> ExportResult {
    let mut core = state.lock();
    let now = Utc::now();
    let current = core.tracker.current();
    let (text, count) = core.store.export(current, now);
    let tz = Merge::new(&core.store, None, now).tz;
    drop(core);
    let _ = app.emit("changed", ());
    ExportResult { text, count, file_name: format!("waybook-pc-{}.log", merge::local(tz, now).format("%Y-%m-%d-%H%M")) }
}

/// Saves the export in Documents/Waybook (no save dialog: keeps the app free of extra
/// plugins); returns the path.
#[tauri::command]
fn save_export(app: AppHandle, file_name: String, text: String) -> Result<String, String> {
    let dir = app.path().document_dir().map_err(|e| e.to_string())?.join("Waybook");
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let name: String = file_name.chars().filter(|c| c.is_ascii_alphanumeric() || "-_.".contains(*c)).collect();
    let path = dir.join(name);
    std::fs::write(&path, text).map_err(|e| e.to_string())?;
    Ok(path.display().to_string())
}

/// Opens the file manager at a file this app wrote.
#[tauri::command]
fn show_in_folder(path: String) -> Result<(), String> {
    let path = std::path::PathBuf::from(path);
    #[cfg(windows)]
    let result = std::process::Command::new("explorer").arg(format!("/select,{}", path.display())).spawn();
    #[cfg(not(windows))]
    let result = std::process::Command::new("xdg-open").arg(path.parent().unwrap_or(&path)).spawn();
    result.map(|_| ()).map_err(|e| e.to_string())
}

#[tauri::command]
fn read_text_file(path: String) -> Result<String, String> {
    let bytes = std::fs::read(&path).map_err(|e| e.to_string())?;
    String::from_utf8(bytes).map_err(|_| "The file is not UTF-8 text.".to_string())
}

#[tauri::command]
fn pause_tracking(app: AppHandle, state: tauri::State<'_, Shared>, minutes: i64) {
    pause(&state, minutes);
    let _ = app.emit("changed", ());
}

#[tauri::command]
fn resume_tracking(app: AppHandle, state: tauri::State<'_, Shared>) {
    let mut core = state.lock();
    core.store.state.paused_until = None;
    core.store.save();
    drop(core);
    let _ = app.emit("changed", ());
}

#[tauri::command]
fn save_settings(app: AppHandle, state: tauri::State<'_, Shared>, settings: Settings) {
    let mut core = state.lock();
    core.tracker.idle_limit = Duration::minutes(settings.idle_minutes.clamp(1, 60));
    core.store.state.settings = settings;
    core.store.save();
    drop(core);
    let _ = app.emit("changed", ());
}

/// "Later" in the prompt, or the prompt closing itself after two minutes.
#[tauri::command]
fn prompt_later(state: tauri::State<'_, Shared>) {
    let mut core = state.lock();
    core.store.state.prompt_covered_until = Some(Utc::now());
    core.store.save();
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct CalendarResult {
    count: usize,
    from: Option<NaiveDate>,
    to: Option<NaiveDate>,
    issues: Vec<calendar::Issue>,
}

/// A pasted table (Copilot, CSV, Markdown) or an .ics file. With `from`/`to` (the range
/// asked from Copilot) those days are replaced; else the days the entries cover.
#[tauri::command]
fn calendar_import(app: AppHandle, state: tauri::State<'_, Shared>, text: String, from: Option<NaiveDate>,
                   to: Option<NaiveDate>) -> Result<CalendarResult, String> {
    let mut core = state.lock();
    let now = Utc::now();
    let tz = Merge::new(&core.store, None, now).tz;
    let today = merge::local(tz, now).date();
    let window = (from.unwrap_or(today - Duration::days(62)), to.unwrap_or(today + Duration::days(14)));
    let (events, issues) = calendar::parse(&text, tz, window);
    if events.is_empty() {
        return Err(if issues.is_empty() { "No calendar entries found in this text.".into() } else { format!("No calendar entries found ({} lines not readable).", issues.len()) });
    }
    let first = events.iter().map(|e| e.start.date()).min();
    let last = events.iter().map(|e| e.end.date()).max();
    let range = (from.or(first).unwrap(), to.or(last).unwrap());
    let count = core.store.import_calendar(events, range);
    drop(core);
    let _ = app.emit("changed", ());
    Ok(CalendarResult { count, from: Some(range.0), to: Some(range.1), issues })
}

/// Classic Outlook on Windows, through its COM interface (PowerShell, no admin rights).
#[tauri::command]
async fn calendar_outlook(app: AppHandle, state: tauri::State<'_, Shared>, from: NaiveDate, to: NaiveDate) -> Result<CalendarResult, String> {
    let events = outlook::read(from, to)?;
    let count = state.lock().store.import_calendar(events, (from, to));
    let _ = app.emit("changed", ());
    Ok(CalendarResult { count, from: Some(from), to: Some(to), issues: Vec::new() })
}

#[tauri::command]
fn calendar_events(state: tauri::State<'_, Shared>, from: NaiveDate, to: NaiveDate) -> Vec<calendar::CalEvent> {
    let core = state.lock();
    let (a, b) = (merge::day_bounds(from).0, merge::day_bounds(to).1);
    core.store.state.calendar.iter().filter(|e| e.start < b && e.end > a).cloned().collect()
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct PlaceView {
    id: String,
    name: String,
    kind: String,
    lat: Option<f64>,
    lon: Option<f64>,
    radius: Option<f64>,
    /// Days with an entry there in the last 62 days.
    days: usize,
    pending: bool,
}

#[tauri::command]
fn places(state: tauri::State<'_, Shared>) -> Vec<PlaceView> {
    let core = state.lock();
    let m = Merge::new(&core.store, None, Utc::now());
    let entries = m.entries();
    let since = merge::local(m.tz, Utc::now()).date() - Duration::days(62);
    m.places()
        .into_iter()
        .map(|p| {
            let mut days: Vec<NaiveDate> = entries
                .iter()
                .filter(|e| e.at.as_deref() == Some(p.id.as_str()) && e.start.date() >= since)
                .map(|e| e.start.date())
                .collect();
            days.dedup();
            let pending = core.store.state.place_edits.get(&p.id).is_some_and(|c| c.exported_at.is_none());
            PlaceView { id: p.id, name: p.name, kind: p.kind, lat: p.lat, lon: p.lon, radius: p.radius, days: days.len(), pending }
        })
        .collect()
}

#[tauri::command]
fn save_place(app: AppHandle, state: tauri::State<'_, Shared>, place: worklog::Place) -> Result<String, String> {
    let id = state.lock().store.save_place(place)?;
    let _ = app.emit("changed", ());
    Ok(id)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ExchangeStarted {
    code: String,
    url: String,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct ExchangeDone {
    received: usize,
    sent: usize,
}

/// Waits (up to ten minutes) for the iPhone to scan the code and send its log; answers with
/// the corrections. One exchange per start.
#[tauri::command]
fn exchange_start(app: AppHandle, state: tauri::State<'_, Shared>) -> Result<ExchangeStarted, String> {
    let shared = state.inner().clone();
    if let Some(old) = shared.lock().exchange.take() {
        old.store(true, std::sync::atomic::Ordering::Relaxed);
    }
    let handler_shared = shared.clone();
    let handler_app = app.clone();
    let session = exchange::start(move |text| {
        let (log, _) = worklog::parse(&text);
        if log.segments.is_empty() && log.notes.is_empty() {
            return Err("No entries in the log from the iPhone.".into());
        }
        let mut core = handler_shared.lock();
        let now = Utc::now();
        core.store.import_phone_log(&text, now);
        let current = core.tracker.current();
        let (corrections, sent) = core.store.export(current, now);
        core.exchange = None;
        drop(core);
        let _ = handler_app.emit("changed", ());
        let _ = handler_app.emit("exchange-done", ExchangeDone { received: log.segments.len() + log.notes.len(), sent });
        Ok(corrections)
    })?;
    shared.lock().exchange = Some(session.stop.clone());
    Ok(ExchangeStarted { code: session.code, url: session.url })
}

#[tauri::command]
fn exchange_stop(state: tauri::State<'_, Shared>) {
    if let Some(stop) = state.lock().exchange.take() {
        stop.store(true, std::sync::atomic::Ordering::Relaxed);
    }
}

/// The corrections as a series of QR codes, for when phone and PC share no network.
#[tauri::command]
fn export_qr(app: AppHandle, state: tauri::State<'_, Shared>) -> Vec<String> {
    let mut core = state.lock();
    let current = core.tracker.current();
    let (text, _) = core.store.export(current, Utc::now());
    drop(core);
    let _ = app.emit("changed", ());
    exchange::qr_chunks(&text, 420)
}

#[tauri::command]
fn labels_prepare(state: tauri::State<'_, Shared>, from: NaiveDate, to: NaiveDate) -> labels::Prepared {
    let core = state.lock();
    labels::prepare(&Merge::new(&core.store, None, Utc::now()), from, to, is_german())
}

/// Sends the previewed text to Copilot through VS Code; runs off the UI thread.
#[tauri::command]
async fn labels_ask(prompt: String) -> Result<labels::BridgeAnswer, String> {
    tauri::async_runtime::spawn_blocking(move || labels::ask_vscode(&prompt)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
fn labels_suggest(state: tauri::State<'_, Shared>, from: NaiveDate, to: NaiveDate, answer: String) -> Result<Vec<labels::Suggestion>, String> {
    let core = state.lock();
    let m = Merge::new(&core.store, None, Utc::now());
    let items = labels::items(&m, from, to);
    labels::suggest(&m.entries(), &items, &answer)
}

#[derive(serde::Deserialize)]
struct LabelChange {
    id: String,
    label: String,
}

#[tauri::command]
fn labels_apply(app: AppHandle, state: tauri::State<'_, Shared>, changes: Vec<LabelChange>) -> Result<usize, String> {
    let mut core = state.lock();
    for c in &changes {
        core.store.set_label(&c.id, &c.label)?;
    }
    drop(core);
    let _ = app.emit("changed", ());
    Ok(changes.len())
}

#[tauri::command]
fn open_main(app: AppHandle) {
    show_main(&app);
}

fn pause(state: &Shared, minutes: i64) {
    let mut core = state.lock();
    core.store.state.paused_until = Some(Utc::now() + Duration::minutes(minutes));
    core.store.save();
}

// MARK: windows and tray

pub(crate) fn is_german() -> bool {
    sys_locale::get_locale().is_some_and(|l| l.starts_with("de"))
}

fn tr(en: &'static str, de: &'static str) -> &'static str {
    if is_german() { de } else { en }
}

fn show_main(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
}

/// The small "What are you working on?" window in the bottom-right corner.
fn open_prompt(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("prompt") {
        let _ = w.show();
        let _ = w.set_focus();
        return;
    }
    let (width, height) = (400.0, 230.0);
    let built = WebviewWindowBuilder::new(app, "prompt", WebviewUrl::App("index.html#prompt".into()))
        .title("Waybook")
        .inner_size(width, height)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .decorations(false)
        .visible(false)
        .build();
    if let Ok(w) = built {
        if let Ok(Some(monitor)) = w.primary_monitor() {
            let scale = monitor.scale_factor();
            let size = monitor.size();
            let pos = monitor.position();
            let x = pos.x + size.width as i32 - ((width + 24.0) * scale) as i32;
            let y = pos.y + size.height as i32 - ((height + 72.0) * scale) as i32;
            let _ = w.set_position(PhysicalPosition::new(x, y));
        }
        let _ = w.show();
        let _ = w.set_focus();
    }
}

fn build_tray(app: &tauri::App, shared: Shared) -> tauri::Result<()> {
    let open = MenuItem::with_id(app, "open", tr("Open Waybook", "Waybook öffnen"), true, None::<&str>)?;
    let ask = MenuItem::with_id(app, "ask", tr("What are you working on?", "Woran arbeitest du?"), true, None::<&str>)?;
    let pause_item = MenuItem::with_id(app, "pause", tr("Pause tracking for 1 hour", "Aufzeichnung 1 Stunde pausieren"), true, None::<&str>)?;
    let resume = MenuItem::with_id(app, "resume", tr("Resume tracking", "Aufzeichnung fortsetzen"), true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", tr("Quit Waybook", "Waybook beenden"), true, None::<&str>)?;
    let separator = PredefinedMenuItem::separator(app)?;
    let menu = Menu::with_items(app, &[&open, &ask, &pause_item, &resume, &separator, &quit])?;
    let mut builder = TrayIconBuilder::with_id("waybook")
        .tooltip("Waybook")
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(move |app, event| match event.id.as_ref() {
            "open" => show_main(app),
            "ask" => open_prompt(app),
            "pause" => {
                pause(&shared, 60);
                let _ = app.emit("changed", ());
            }
            "resume" => {
                let mut core = shared.lock();
                core.store.state.paused_until = None;
                core.store.save();
                drop(core);
                let _ = app.emit("changed", ());
            }
            "quit" => app.exit(0),
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            // Windows only; on Ubuntu the AppIndicator shows the menu instead.
            if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. } = event {
                show_main(tray.app_handle());
            }
        });
    if let Some(icon) = app.default_window_icon() {
        builder = builder.icon(icon.clone());
    }
    builder.build(app)?;
    Ok(())
}

// MARK: tracking

/// Seconds of activity between `since` and `now`.
fn active_seconds(spans: &[Span], since: DateTime<Utc>, now: DateTime<Utc>) -> i64 {
    spans.iter().map(|s| (s.end.min(now) - s.start.max(since)).num_seconds().max(0)).sum()
}

/// Meetings (from the calendar) as UTC spans: time in a meeting counts as described.
fn meetings(core: &Core, since: DateTime<Utc>, now: DateTime<Utc>) -> Vec<Span> {
    use chrono::TimeZone;
    let tz = Merge::new(&core.store, None, now).tz;
    core.store
        .state
        .calendar
        .iter()
        .filter(|e| e.is_meeting())
        .filter_map(|e| {
            let start = tz.from_local_datetime(&e.start).earliest()?.with_timezone(&Utc);
            let end = tz.from_local_datetime(&e.end).earliest()?.with_timezone(&Utc);
            (end > since && start < now).then_some(Span { start, end })
        })
        .collect()
}

fn prompt_due(core: &Core, now: DateTime<Utc>) -> bool {
    let st = &core.store.state;
    if !st.settings.prompts || st.paused_until.is_some_and(|p| p > now) {
        return false;
    }
    // Only while someone is at the PC to answer.
    let Some(current) = core.tracker.current() else { return false };
    let since = st.prompt_covered_until.unwrap_or(now);
    let mut spans: Vec<Span> = core.store.spans.iter().rev().take(100).copied().collect();
    spans.push(current);
    let meetings = meetings(core, since, now);
    // Activity during a meeting is described by the meeting.
    let in_meetings: i64 = spans
        .iter()
        .flat_map(|s| meetings.iter().map(move |m| (s.start.max(m.start).max(since), s.end.min(m.end).min(now))))
        .map(|(a, b)| (b - a).num_seconds().max(0))
        .sum();
    active_seconds(&spans, since, now) - in_meetings >= st.settings.prompt_minutes.max(5) * 60
}

fn spawn_tracker(app: AppHandle, shared: Shared) {
    std::thread::spawn(move || {
        let mut probe = waybook_activity::probe();
        let mut tick: u64 = 0;
        loop {
            let now = Utc::now();
            let sample = probe.sample();
            let mut changed = false;
            let mut ask = false;
            {
                let mut core = shared.lock();
                core.source = probe.source();
                core.available = sample.idle_secs.is_some();
                let paused = core.store.state.paused_until.is_some_and(|p| p > now);
                let fed = if paused { Sample { idle_secs: None, locked: Some(true) } } else { sample };
                if let Some(span) = core.tracker.feed(now, fed) {
                    core.store.append_span(span);
                    changed = true;
                }
                if tick.is_multiple_of(4) {
                    let current = core.tracker.current();
                    core.store.save_current(current);
                }
                if prompt_due(&core, now) {
                    core.store.state.prompt_covered_until = Some(now);
                    core.store.save();
                    ask = true;
                }
            }
            if ask {
                let handle = app.clone();
                let _ = app.run_on_main_thread(move || open_prompt(&handle));
            }
            if changed || tick.is_multiple_of(4) {
                let _ = app.emit("activity", ());
            }
            tick += 1;
            std::thread::sleep(std::time::Duration::from_secs(SAMPLE_SECONDS));
        }
    });
}

pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| show_main(app)))
        .plugin(tauri_plugin_autostart::init(tauri_plugin_autostart::MacosLauncher::LaunchAgent, Some(vec!["--hidden"])))
        .setup(|app| {
            let dir = app.path().app_data_dir()?;
            let mut store = Store::open(dir);
            let now = Utc::now();
            let mut tracker = Tracker::default();
            tracker.idle_limit = Duration::minutes(store.state.settings.idle_minutes.clamp(1, 60));
            if let Some(saved) = store.load_current() {
                if let Some(closed) = tracker.resume(saved, now) {
                    store.append_span(closed);
                }
            }
            // Activity from before the first start doesn't trigger a prompt.
            store.state.prompt_covered_until.get_or_insert(now);
            if !store.state.autostart_offered {
                use tauri_plugin_autostart::ManagerExt;
                let _ = app.autolaunch().enable();
                store.state.autostart_offered = true;
            }
            store.save();
            let shared = Shared(Arc::new(Mutex::new(Core { store, tracker, source: "none", available: false, exchange: None })));
            app.manage(shared.clone());
            build_tray(app, shared.clone())?;
            if !std::env::args().any(|a| a == "--hidden") {
                show_main(app.handle());
            }
            spawn_tracker(app.handle().clone(), shared);
            Ok(())
        })
        .on_window_event(|window, event| {
            // Closing the main window keeps tracking in the tray; Quit is in the tray menu.
            if let WindowEvent::CloseRequested { api, .. } = event {
                if window.label() == "main" {
                    api.prevent_close();
                    let _ = window.hide();
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            overview, day, days, import_phone_log, save_entry, delete_entry, confirm_entries, accept_proposal,
            dismiss_proposal, add_note, recent_descriptions, export_log, save_export, show_in_folder, read_text_file,
            pause_tracking, resume_tracking, save_settings, prompt_later, open_main, calendar_import,
            calendar_outlook, calendar_events, places, save_place, exchange_start, exchange_stop, export_qr, labels_prepare, labels_ask, labels_suggest,
            labels_apply
        ])
        .run(tauri::generate_context!())
        .expect("error while running Waybook");
}
