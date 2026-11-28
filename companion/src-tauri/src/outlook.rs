//! Classic Outlook's calendar through COM, driven by PowerShell (comes with Windows, needs no
//! admin rights). The new Outlook for Windows has no COM interface; it can't be read.

use crate::calendar::CalEvent;
use chrono::{NaiveDate, NaiveDateTime};
use serde::Deserialize;

#[cfg_attr(not(windows), allow(dead_code))]
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Item {
    start: String,
    end: String,
    #[serde(default)]
    title: Option<String>,
    #[serde(default)]
    all_day: bool,
    /// Outlook's BusyStatus: 0 free, 1 tentative, 2 busy, 3 out of office, 4 elsewhere.
    #[serde(default)]
    busy: i32,
}

/// The script: Items.Restrict needs the dates in the user's own format ("g"), and the
/// recurrences only come out when the items are sorted first.
fn script(from: NaiveDate, to: NaiveDate) -> String {
    format!(
        r#"$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$from = [datetime]::ParseExact('{from}', 'yyyy-MM-dd', $null)
$to = [datetime]::ParseExact('{to}', 'yyyy-MM-dd', $null).AddDays(1)
$ol = New-Object -ComObject Outlook.Application
$items = $ol.GetNamespace('MAPI').GetDefaultFolder(9).Items
$items.IncludeRecurrences = $true
$items.Sort('[Start]')
$filter = "[Start] < '" + $to.ToString('g') + "' AND [End] > '" + $from.ToString('g') + "'"
$out = foreach ($i in $items.Restrict($filter)) {{
  [pscustomobject]@{{ start = $i.Start.ToString('yyyy-MM-ddTHH:mm:ss'); end = $i.End.ToString('yyyy-MM-ddTHH:mm:ss'); title = [string]$i.Subject; allDay = [bool]$i.AllDayEvent; busy = [int]$i.BusyStatus }}
}}
ConvertTo-Json -InputObject @($out) -Compress -Depth 3"#
    )
}

#[cfg_attr(not(windows), allow(dead_code))]
pub fn parse(json: &str) -> Result<Vec<CalEvent>, String> {
    let items: Vec<Item> = serde_json::from_str(json.trim()).map_err(|e| format!("Outlook gave an unexpected answer: {e}"))?;
    Ok(items
        .into_iter()
        .filter_map(|i| {
            let start = NaiveDateTime::parse_from_str(&i.start, "%Y-%m-%dT%H:%M:%S").ok()?;
            let end = NaiveDateTime::parse_from_str(&i.end, "%Y-%m-%dT%H:%M:%S").ok()?;
            Some(CalEvent { start, end, title: i.title.unwrap_or_default(), all_day: i.all_day, free: i.busy == 0 })
        })
        .collect())
}

#[cfg(windows)]
pub fn read(from: NaiveDate, to: NaiveDate) -> Result<Vec<CalEvent>, String> {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    let out = std::process::Command::new("powershell.exe")
        .args(["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", &script(from, to)])
        .creation_flags(CREATE_NO_WINDOW)
        .output()
        .map_err(|e| format!("PowerShell could not be started: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr);
        return Err(if err.contains("80040154") || err.contains("Klasse nicht registriert") || err.contains("Class not registered") {
            "Classic Outlook is not installed (the new Outlook can't be read). Use the Copilot or file import instead.".into()
        } else {
            format!("Outlook could not be read: {}", err.lines().next().unwrap_or("unknown error"))
        });
    }
    parse(&String::from_utf8_lossy(&out.stdout))
}

#[cfg(not(windows))]
pub fn read(_from: NaiveDate, _to: NaiveDate) -> Result<Vec<CalEvent>, String> {
    let _ = script;
    Err("Reading Outlook works only on Windows with classic Outlook.".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_the_script_output() {
        let json = r#"[{"start":"2026-12-01T09:00:00","end":"2026-12-01T10:30:00","title":"Projektmeeting","allDay":false,"busy":2},
                       {"start":"2026-12-02T00:00:00","end":"2026-12-03T00:00:00","title":"Messe","allDay":true,"busy":0}]"#;
        let ev = parse(json).unwrap();
        assert_eq!(ev.len(), 2);
        assert!(ev[0].is_meeting());
        assert!(!ev[1].is_meeting());
        assert!(parse("[]").unwrap().is_empty());
        assert!(script(NaiveDate::from_ymd_opt(2026, 12, 1).unwrap(), NaiveDate::from_ymd_opt(2026, 12, 7).unwrap()).contains("'2026-12-07'"));
    }
}
