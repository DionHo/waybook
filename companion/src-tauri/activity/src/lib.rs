//! What the work PC can tell about presence: seconds since the last keyboard or mouse input
//! and whether the screen is locked (SPEC 7.3). `Tracker` turns samples into activity spans;
//! sleep shows up as a gap between samples. Nothing here leaves the PC.

use chrono::{DateTime, Duration, Utc};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Sample {
    /// Seconds since the last input; None when the desktop doesn't tell.
    pub idle_secs: Option<u64>,
    /// Some(true) while the screen is locked; None when unknown.
    pub locked: Option<bool>,
}

pub trait Probe: Send {
    fn sample(&mut self) -> Sample;
    /// Which interface answered, for the status line ("Windows", "GNOME", …).
    fn source(&self) -> &'static str;
}

pub fn probe() -> Box<dyn Probe> {
    platform::probe()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Span {
    pub start: DateTime<Utc>,
    pub end: DateTime<Utc>,
}

impl Span {
    pub fn duration(&self) -> Duration {
        self.end - self.start
    }
}

/// Folds samples into spans of activity. Active means: unlocked and an input within
/// `idle_limit`. A span ends at the last input before the idle time ran out, or at the last
/// sample before a lock or a gap (sleep, suspended app).
pub struct Tracker {
    pub idle_limit: Duration,
    /// Samples further apart than this mean the PC slept in between.
    pub max_gap: Duration,
    /// Shorter spans are dropped (a mouse nudged in passing).
    pub min_span: Duration,
    current: Option<Span>,
    last_sample: Option<DateTime<Utc>>,
}

impl Default for Tracker {
    fn default() -> Self {
        Tracker {
            idle_limit: Duration::minutes(5),
            max_gap: Duration::seconds(90),
            min_span: Duration::minutes(1),
            current: None,
            last_sample: None,
        }
    }
}

impl Tracker {
    /// The span still open, if any.
    pub fn current(&self) -> Option<Span> {
        self.current
    }

    /// Continues a span saved before the app was closed, if it ended recently enough.
    pub fn resume(&mut self, span: Span, now: DateTime<Utc>) -> Option<Span> {
        if now - span.end <= self.max_gap {
            self.current = Some(span);
            self.last_sample = Some(span.end);
            None
        } else {
            self.keep(span)
        }
    }

    /// Feeds one sample taken at `now`; returns the span that ended, if one did.
    pub fn feed(&mut self, now: DateTime<Utc>, sample: Sample) -> Option<Span> {
        let mut closed = None;
        if let (Some(last), Some(span)) = (self.last_sample, self.current) {
            if now - last > self.max_gap {
                closed = self.keep(span);
                self.current = None;
            }
        }
        self.last_sample = Some(now);

        let idle = sample.idle_secs.map(|s| Duration::seconds(s as i64));
        let active = sample.locked != Some(true) && idle.is_some_and(|i| i < self.idle_limit);
        let last_input = idle.map(|i| now - i);

        match (self.current, active) {
            (None, true) => {
                let start = last_input.unwrap_or(now).min(now);
                self.current = Some(Span { start, end: now });
            }
            (Some(mut span), true) => {
                span.end = now;
                self.current = Some(span);
            }
            (Some(span), false) => {
                let mut end = span.end;
                if sample.locked != Some(true) {
                    if let Some(input) = last_input {
                        end = end.min(input).max(span.start);
                    }
                }
                self.current = None;
                closed = closed.or(self.keep(Span { start: span.start, end }));
            }
            (None, false) => {}
        }
        closed
    }

    fn keep(&self, span: Span) -> Option<Span> {
        (span.duration() >= self.min_span).then_some(span)
    }
}

#[cfg(windows)]
mod platform {
    use super::{Probe, Sample};
    use windows::core::PWSTR;
    use windows::Win32::System::RemoteDesktop::{
        WTSFreeMemory, WTSQuerySessionInformationW, WTSSessionInfoEx, WTSINFOEXW, WTS_CURRENT_SERVER_HANDLE,
        WTS_CURRENT_SESSION, WTS_SESSIONSTATE_LOCK,
    };
    use windows::Win32::System::SystemInformation::GetTickCount;
    use windows::Win32::UI::Input::KeyboardAndMouse::{GetLastInputInfo, LASTINPUTINFO};

    struct Win;

    impl Probe for Win {
        fn sample(&mut self) -> Sample {
            Sample { idle_secs: idle_secs(), locked: locked() }
        }

        fn source(&self) -> &'static str {
            "Windows"
        }
    }

    fn idle_secs() -> Option<u64> {
        let mut info = LASTINPUTINFO { cbSize: std::mem::size_of::<LASTINPUTINFO>() as u32, dwTime: 0 };
        // SAFETY: plain Win32 calls with a correctly sized struct.
        unsafe {
            if !GetLastInputInfo(&mut info).as_bool() {
                return None;
            }
            Some((GetTickCount().wrapping_sub(info.dwTime) / 1000) as u64)
        }
    }

    /// The session's lock state from the Terminal Services API (works without a window).
    fn locked() -> Option<bool> {
        let mut buffer = PWSTR::null();
        let mut bytes = 0u32;
        // SAFETY: the buffer is allocated by WTS and freed below; it holds a WTSINFOEXW.
        unsafe {
            WTSQuerySessionInformationW(Some(WTS_CURRENT_SERVER_HANDLE), WTS_CURRENT_SESSION, WTSSessionInfoEx,
                                        &mut buffer, &mut bytes).ok()?;
            if buffer.is_null() || (bytes as usize) < std::mem::size_of::<WTSINFOEXW>() {
                return None;
            }
            let info = &*(buffer.0 as *const WTSINFOEXW);
            let flags = if info.Level == 1 { Some(info.Data.WTSInfoExLevel1.SessionFlags) } else { None };
            WTSFreeMemory(buffer.0 as *mut _);
            flags.map(|f| f == WTS_SESSIONSTATE_LOCK as i32)
        }
    }

    pub fn probe() -> Box<dyn Probe> {
        Box::new(Win)
    }
}

#[cfg(target_os = "linux")]
mod platform {
    use super::{Probe, Sample};
    use zbus::blocking::Connection;

    /// GNOME (Mutter idle monitor, GNOME screensaver); KDE and others through the
    /// freedesktop screensaver interface.
    struct Dbus {
        conn: Option<Connection>,
        source: &'static str,
    }

    impl Dbus {
        fn conn(&mut self) -> Option<&Connection> {
            if self.conn.is_none() {
                self.conn = Connection::session().ok();
            }
            self.conn.as_ref()
        }

        fn call_u64(&mut self, dest: &str, path: &str, iface: &str, method: &str) -> Option<u64> {
            let conn = self.conn()?;
            let reply = conn.call_method(Some(dest), path, Some(iface), method, &()).ok()?;
            reply.body().deserialize::<u64>().ok()
        }

        fn call_u32(&mut self, dest: &str, path: &str, iface: &str, method: &str) -> Option<u32> {
            let conn = self.conn()?;
            let reply = conn.call_method(Some(dest), path, Some(iface), method, &()).ok()?;
            reply.body().deserialize::<u32>().ok()
        }

        fn call_bool(&mut self, dest: &str, path: &str, iface: &str, method: &str) -> Option<bool> {
            let conn = self.conn()?;
            let reply = conn.call_method(Some(dest), path, Some(iface), method, &()).ok()?;
            reply.body().deserialize::<bool>().ok()
        }
    }

    impl Probe for Dbus {
        fn sample(&mut self) -> Sample {
            let gnome = self.call_u64("org.gnome.Mutter.IdleMonitor", "/org/gnome/Mutter/IdleMonitor/Core",
                                      "org.gnome.Mutter.IdleMonitor", "GetIdletime");
            let idle_secs = match gnome {
                Some(ms) => {
                    self.source = "GNOME";
                    Some(ms / 1000)
                }
                None => {
                    let kde = self.call_u32("org.freedesktop.ScreenSaver", "/org/freedesktop/ScreenSaver",
                                            "org.freedesktop.ScreenSaver", "GetSessionIdleTime");
                    if kde.is_some() {
                        self.source = "freedesktop";
                    }
                    kde.map(u64::from)
                }
            };
            let locked = self
                .call_bool("org.gnome.ScreenSaver", "/org/gnome/ScreenSaver", "org.gnome.ScreenSaver", "GetActive")
                .or_else(|| self.call_bool("org.freedesktop.ScreenSaver", "/org/freedesktop/ScreenSaver",
                                           "org.freedesktop.ScreenSaver", "GetActive"));
            if idle_secs.is_none() {
                // The session bus may have restarted; reconnect next time.
                self.conn = None;
            }
            Sample { idle_secs, locked }
        }

        fn source(&self) -> &'static str {
            self.source
        }
    }

    pub fn probe() -> Box<dyn Probe> {
        Box::new(Dbus { conn: None, source: "none" })
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
mod platform {
    use super::{Probe, Sample};

    struct Unsupported;

    impl Probe for Unsupported {
        fn sample(&mut self) -> Sample {
            Sample::default()
        }

        fn source(&self) -> &'static str {
            "none"
        }
    }

    pub fn probe() -> Box<dyn Probe> {
        Box::new(Unsupported)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;

    fn at(h: u32, m: u32, s: u32) -> DateTime<Utc> {
        Utc.with_ymd_and_hms(2026, 11, 30, h, m, s).unwrap()
    }

    fn active(idle: u64) -> Sample {
        Sample { idle_secs: Some(idle), locked: Some(false) }
    }

    /// Samples every 15 s from `from` to `to` with the given idle function.
    fn run(t: &mut Tracker, from: DateTime<Utc>, to: DateTime<Utc>, idle: impl Fn(DateTime<Utc>) -> Sample) -> Vec<Span> {
        let mut out = Vec::new();
        let mut now = from;
        while now <= to {
            out.extend(t.feed(now, idle(now)));
            now += Duration::seconds(15);
        }
        out
    }

    #[test]
    fn idle_ends_the_span_at_the_last_input() {
        let mut t = Tracker::default();
        let last_input = at(9, 40, 0);
        let spans = run(&mut t, at(9, 0, 0), at(9, 50, 0), |now| {
            if now <= last_input { active(3) } else { active((now - last_input).num_seconds() as u64) }
        });
        assert_eq!(spans, vec![Span { start: at(8, 59, 57), end: last_input }]);
    }

    #[test]
    fn lock_ends_the_span_at_the_last_sample() {
        let mut t = Tracker::default();
        let spans = run(&mut t, at(9, 0, 0), at(9, 30, 0), |now| {
            if now < at(9, 20, 0) { active(1) } else { Sample { idle_secs: Some(0), locked: Some(true) } }
        });
        assert_eq!(spans, vec![Span { start: at(8, 59, 59), end: at(9, 19, 45) }]);
    }

    #[test]
    fn a_gap_between_samples_means_sleep() {
        let mut t = Tracker::default();
        let mut spans = run(&mut t, at(9, 0, 0), at(9, 10, 0), |_| active(0));
        // Lid closed at 09:10, opened at 11:00 with fresh input.
        spans.extend(run(&mut t, at(11, 0, 0), at(11, 5, 0), |_| active(0)));
        assert_eq!(spans, vec![Span { start: at(9, 0, 0), end: at(9, 10, 0) }]);
        assert_eq!(t.current(), Some(Span { start: at(11, 0, 0), end: at(11, 5, 0) }));
    }

    #[test]
    fn unknown_idle_time_tracks_nothing() {
        let mut t = Tracker::default();
        let spans = run(&mut t, at(9, 0, 0), at(9, 10, 0), |_| Sample::default());
        assert!(spans.is_empty());
        assert_eq!(t.current(), None);
    }

    #[test]
    fn short_spans_are_dropped() {
        let mut t = Tracker::default();
        let spans = run(&mut t, at(9, 0, 0), at(9, 10, 0), |now| {
            if now < at(9, 0, 30) { active(0) } else { active(400) }
        });
        assert!(spans.is_empty());
    }

    #[test]
    fn resume_continues_or_closes() {
        let mut t = Tracker::default();
        let saved = Span { start: at(8, 0, 0), end: at(9, 0, 0) };
        assert_eq!(t.resume(saved, at(9, 1, 0)), None);
        assert_eq!(t.current(), Some(saved));
        let mut t = Tracker::default();
        assert_eq!(t.resume(saved, at(12, 0, 0)), Some(saved));
    }
}
