# Waybook – Specification

Status: **agreed** (2026-11-28). Built from two rounds of questions and the choices on the
UI sketch page; the assumptions in section 13 were confirmed. Milestones 1, 2a and 2b are
built; nothing has been tested on the devices yet.

Waybook records where you are and what you work on, from the iPhone and the Apple Watch,
without any cloud service. Out of that it produces two versions of your working time: the
**real** one, and an **employer** version that fits the company policy. Private holidays get
the same tracks plus diary entries and media, turned into offline HTML presentations.

## 1. Goals

1. Work time: when you worked, where (office, other sites, customer, home office).
2. Business trips: start/end, kinds of time (work, travel, break), means of transport,
   whether you drove yourself.
3. Topics: what you worked on, primarily as dictated descriptions. Labels are optional and
   may be suggested later by an LLM; "unassigned" is a valid end state.
4. Privacy: no cloud. Data lives on the devices, in a Synology Drive folder you choose, and
   on the work PC only by manual transfer.
5. Policy fitting: an employer version derived by configurable rules, while the real hours
   stay recorded, plus balances that track the difference.
6. Holidays: tracks + diary + photos/videos as HTML5 presentations that work offline.

Principle throughout: **detect automatically, keep the raw data, let you confirm or
correct.** Nothing you entered by hand is overwritten by detection.

Non-goals: per-diem/expense amounts, multiple users, Android, any server component.

## 2. Devices and platforms

| Device | Model / OS | Role |
|---|---|---|
| iPhone | 17 Pro, iOS 27 | Main app: recording, review, editing, policy engine, reports, backups, presentations |
| Apple Watch | SE 3 (GPS + Cellular), watchOS 27 | Quick actions, totals, dictation; keeps recording when the phone is left behind |
| Work PC | Windows and Ubuntu 24.04 (GNOME), no admin rights | PC companion: activity tracking, prompts, calendar, LLM, merge, map review |
| Synology NAS | Synology Drive app on iPhone; Synology Photos | Backup, config files, reports, presentations; photo source for holidays |

Minimum OS: iOS 26 / watchOS 26 (on-device speech APIs, interactive watch widgets). The
devices run 27.x.

## 3. Privacy and data flow

```mermaid
flowchart LR
  W["Apple Watch"] <-->|"WatchConnectivity (Bluetooth / Wi-Fi)"| P["iPhone"]
  P -->|"backup, logs, GPX, reports"| S[("Synology Drive folder")]
  S -->|"policy.yaml, places.yaml"| P
  P -->|"work log: email / OneDrive / local Wi-Fi"| C["PC companion (work PC)"]
  C -->|"corrected log: file / QR codes / local Wi-Fi"| P
  C <-->|"localhost"| V["VS Code extension (GitHub Copilot)"]
  C -.->|"copy & paste"| M["M365 Copilot"]
  NAS[("Synology Photos")] -->|"home Wi-Fi, read-only user"| P
```

- No third-party or Apple cloud service is used for app data. iCloud device backup of the
  app is allowed.
- **Position data is never sent to Apple by the app**: no Apple address lookup, no Apple
  route or place search. Place names come from your own places plus a bundled offline list
  of towns ("near Peine") and bundled country borders.
- Map tiles are loaded (Apple Maps on the iPhone, OpenStreetMap in the PC companion). That
  reveals the map area being viewed, not your track.
- iOS itself resolves Wi-Fi positions through Apple's location service. That is a system
  function every location app shares; Waybook adds nothing to it.
- Work content (descriptions, calendar titles) goes into the Synology backup too. The work
  PC never talks to the Synology; it only receives what you transfer by hand.
- The work log for the PC anonymises private data: private places and segments appear as
  `private`, without coordinates or details.
- Speech is transcribed on the iPhone (on-device model). The watch only records audio.
- LLM analysis happens only on the work PC, through the company's Copilot tools.

## 4. Concepts

**Raw observations** (never edited, kept as evidence): location samples, visits (stays),
geofence enter/exit, motion activity (walking, car, cycling …), NFC/manual actions, PC
activity intervals, calendar events, dictations (audio + transcript).

**Segments** (derived, editable): an interval with a *kind* – `work`, `travel`, `break`,
`private` – and attributes: place, transport mode, driver/passenger, description(s),
optional label. Each segment has a state:

- `detected` – produced by rules, shown dashed;
- `confirmed` – accepted by you (directly or by confirming the week);
- `edited` – changed by you; detection no longer touches it.

**Days** have a type – office, home office, business trip, vacation, sick, public holiday,
weekend – detected and confirmable like segments. Vacation and sick days are entered by
hand.

**Places**: name, kind (`home`, `work-site`, `customer`, `private`), a circle or polygon.
The main office and home are set up first; new places are proposed from repeated stays.

**Two versions of each day**: *real* (what happened) and *employer* (fitted by the policy,
section 6). Reports for the employer show only the employer version.

**Two balances**:

- *Overtime balance* (Gleitzeit): employer hours minus target hours.
- *Separate balance*: real hours minus employer hours. Goal: keep it at 0 by drawing it
  down on later days. Carried indefinitely.

Next to them, *registered overtime* ("Angemeldete Überstunden", owner's wish 2026-12-16):
on any day you can move hh:mm (quarter hours) out of the overtime balance, so it's clear
they are no longer flexitime (e.g. overtime that gets paid). It starts at 0 at the balance
start and only holds what was moved; the employer version itself doesn't change.

Invariant (tested): over any period, real active time = employer active time + change of the
separate balance.

## 5. Recording and detection

### 5.1 iPhone

- **Presence**: geofences (Core Location monitoring) for home, the main office and other
  places; they work while the app is not running.
- **Movement**: visits and significant location changes all day (battery-friendly).
  Detailed GPS track only during detected/started business trips and in holiday mode.
- **Transport mode**: an initial guess per leg from the movement profile: motion activity
  (car, walking, cycling, stationary), speed and stop pattern, and how much of the track
  runs along railway lines. Railway lines, stations and airports come from OpenStreetMap,
  prepared at build time and bundled with the app, so the check runs on the phone and no
  position is sent anywhere. Plane from speed and gaps between airports. Always `detected`
  until confirmed.
- **Driver or passenger**: after each car trip a notification asks *"Did you drive?"*
  (I drove / Passenger), answerable on the watch too. Unanswered trips go to the Inbox.
  Train and plane legs count as passenger without asking, so a trip without car legs gets
  the 14 h cap automatically; on mixed trips only the car legs are asked about.

### 5.2 Apple Watch

- With the phone nearby: actions and dictations are sent to the phone; the watch records no
  location of its own.
- Without the phone: the watch keeps its own journal (actions, dictated notes, geofence
  events where available). Optionally (setting, off by default) a coarse GPS track, one
  fix every few minutes, **only while the phone is out of reach**. Everything syncs when
  the phone is back; the phone merges and de-duplicates.

### 5.3 Automatic work detection

| Situation | Detection | Result |
|---|---|---|
| Office | Arriving at / leaving the main office (or another work site) geofence | Work starts/stops automatically, `detected` |
| Home office | NFC tag at the desk (tap to start, tap to stop) via a Shortcuts automation | Home office day, started by you |
| Home office | Still at home at **08:30** on a workday → notification *"Working from home today?"* | Start home office / Not working |
| Home office | Work PC active while the phone was at home (after importing the PC log) | Home office time, `detected` |
| Home office, forgotten stop | Home office still running when you leave home, or at 20:00 | *"Home office still running since 07:52. Stop at 16:20?"*; stopped at the window end (22:00) as `detected` |
| Business trip | Leaving home/office towards a place outside the usual area, return later | Trip `detected` → Inbox: Confirm / Edit, with the destination named in the same card |
| Breaks | Leaving the building around midday, stops, manual pause | `break` segments, `detected`, always visible in the day totals ("6:28 h after 0:30 break") |

### 5.4 Dictation and descriptions

- Dictate on the watch or the phone; language **German by default, switchable to English
  per note**.
- The watch uses its own text input (dictation, scribble or keyboard; `TextFieldLink`, as
  in pokit-watch, the owner's choice on 2026-12-07): the text is there at once and goes to
  the phone as a finished note. Apps can't choose its language; the user switches it in the
  input screen and watchOS remembers it, and the note's language is read from the text.
  watchOS opens the input only on a tap, so a prompt, the complication or the widget opens
  a sheet with the Dictate button. Until 0.6 the watch recorded audio for the phone to
  transcribe.
- The phone records audio and transcribes it on the device. Audio is kept until the
  transcript is confirmed (retention configurable).
- A dictation attaches to the segment running at that time; a dictation about "the whole
  day" attaches to the day.
- Every description keeps the minute it was recorded or typed. Time references in it are
  resolved from that minute: "Die letzte halbe Stunde X, davor 2 Stunden Y" at 17:00 gives
  X 16:30–17:00 and Y 14:30–16:30; also "von 9 bis 11 Uhr", "seit 14 Uhr", "danach eine
  Stunde", English equivalents. The day views show the resolved times, the real report lists
  them, and the text itself stays as dictated. Phone and PC share the rules
  (`fixtures/descriptions/cases.json`).
- Reminders to dictate are **off unless turned on** (Settings › Dictation prompts, one switch
  for phone and watch; the watch gets the phone's choice with the snapshot; owner's wish
  2026-12-07). When on, the watch asks for a dictation **when work ends** and **after a set time of
  work without a note** (20 min to 8 h with + and −, default 3 h; owner's wish 2026-12-07),
  with limits so the prompts don't nag:
  - no prompt if you dictated within the last hour (work end) or within the set time;
  - a work end after 20:00 moves the prompt to the next morning ("Yesterday: anything to
    add?");
  - *Not today* mutes all prompts until tomorrow; each prompt type can be switched off in
    Settings.
- Labels: optional. Suggestions come from the PC companion's LLM pass (section 7.3) and
  return with the corrected log; you accept them in the weekly review or ignore them.

## 6. Company policy and the employer version

### 6.1 Default rules (all configurable in `policy.yaml`)

| Rule | Default |
|---|---|
| Reporting window | 06:00–22:00 on every day type; time outside is never reported. Guarantees ≥ 8 h of rest at night |
| Minimum night rest | 8 h (checked across midnight and trips) |
| Daily cap on active time (work + travel) | 10 h; **14 h on trip days when you did not drive yourself** (A1) |
| Minimum breaks | 30 min after 6 h, 45 min after 9 h of active time |
| Travel time | counts fully as work time |
| Rounding | 15 min (A2) |
| Weekly target | 35 h, Mon–Fri (7 h per day) |
| Public holidays | Niedersachsen, computed offline |
| 24 and 31 December | normal workdays; a day off there counts as a full vacation day |
| Overtime balance at the start | +14 h as of 2026-11-30 (the first week with Waybook) |
| Separate balance at the start | 0 |
| Weekends and public holidays | flagged; you choose per day |

Policies carry a `valid_from` date, so a later rule change never rewrites past months.

Absences: the kinds are configurable in `policy.yaml` (`absence_types`: id, name, and
whether the day counts as its target). The template offers *Urlaub*, *Freistellungstag*
and *Arbeitsunfähigkeit*; without the list the built-in kinds are *vacation*, *sick*,
*overtime off* (doesn't count as the target, only marks the day as accounted for) and
*special leave*. Days store the id, so renaming a kind keeps past days. Reports count days
per kind. A past workday with neither work nor an absence is listed in the Inbox.

### 6.2 Fitting a day

1. Take the day's `work`, `travel` and `break` segments (real version). Private time is
   ignored.
2. Weekend or public holiday: the day is flagged and you choose: *report as is*, *move to
   the separate balance*, or *leave out*. The choice can be remembered as a rule ("Saturday
   work: always move to the separate balance"), still overridable per day.
3. Clip to the window (06:00–22:00). Clipped time goes to the separate balance.
4. Pick the cap: 10 h, or 14 h on a trip day without own driving.
5. Ensure the minimum breaks. Only pauses of 15 min or more count (ArbZG § 4). The
   minimum break can be set in the app (Settings › Breaks, e.g. 40 min); it replaces the
   first break rule of `policy.yaml`, and no later rule asks for less.
   A lunch break the geofence can't see (a canteen inside the work site) is **assumed** in
   the real timeline (0.5.0): on a day with at least 6 h of work, work all through the lunch
   time (default 12:00, set in the app) plus half an hour either side, and no break or
   private time from 90 min before to 2 h after, a break of the minimum length is added as a
   detected entry (`lunch-<day>`) to confirm, change or delete; each day only once.
6. If active time still exceeds the cap, turn the excess into a **padding break**. It always
   lies inside the day (at the start or end it would only shorten the day and not count as
   a break). Placement:
   - default **just before the return journey**;
   - never over fixed calendar meetings (imported from the PC or read from the iPhone's
     calendar): breaks wrap around them, skipping free bits under 15 min next to a meeting
     (they wouldn't count as a break); only when nothing else is free does a break cover
     a meeting. `avoid: []` in the policy turns this off; a break the user moved stays;
   - a real lunch break detected from location stays where it was;
   - otherwise in the middle of the longest stretch of work (`longest_still`), then after
     the longest real break;
   - you can move the padding break in the day view; the strategy order is configurable.
   The converted minutes go to the separate balance.
7. **Draw-down**: on proposed days (home office preferred), report up to the daily target
   from the separate balance (A3), by extending the day within the window and cap; if the
   longer day needs a break, it goes between the real end and the added time. Proposals
   appear in the Inbox, the weekly review and the day; they count only once taken.
8. Round to 15 min; rounding residue goes to the separate balance so the invariant holds.
   In practice the edges between reported and unreported time (start, end, real breaks)
   are rounded before step 4, so the padding break absorbs the residue and a capped day
   reports exactly the cap (10:00 h in the example below). Switches between work and
   travel inside a stretch keep their minute.
9. Check night rest against the previous day; violations are flagged, never silently
   shifted.

Example (trip day, driving yourself, cap 10 h). Real: drive 05:31–08:31, work 08:31–12:15,
lunch 12:15–12:45, work 12:45–18:02, drive 18:02–21:04 = 15:03 h active.

| Employer version | |
|---|---|
| 06:00–08:31 | travel (driving), start clipped to the window |
| 08:31–12:15 | work |
| 12:15–12:45 | real lunch break |
| 12:45–13:32 | work |
| 13:32–18:02 | padding break, placed before the return journey |
| 18:02–21:00 | travel (driving), end rounded |
| **10:00 h** | separate balance +5:03 h (0:29 before 06:00, 4:30 padding, 0:04 rounding) |

### 6.3 How the app shows it

- Every day view starts with one sentence: *"You worked 15:03 h. Your employer sees
  10:00 h. 5:03 h go to the separate balance."*
- In the app, the padding break reads **"Break (policy) · you worked"** and clipped time
  reads **"outside 06:00–22:00"**. Only the employer report calls the padding a plain break.
- The separate balance is shown as **"Not reported yet: +5:03 h · goal 0"** with the next
  draw-down proposal next to it. The overtime balance is shown separately against the 35 h
  target, with its sign spelled out ("+2:15 h overtime").
- Registered overtime: a stepper in the day view's "For the employer" part (plus "Move all
  of the day's overtime"); its balance appears on the Today card once it isn't 0, the week
  review shows the week's moves, and both reports list it at the start and end of the
  period and per day in the remark ("Registered overtime +1:30"), only when used. Moves
  count at once (today's too); the overtime balance stays "until yesterday" otherwise.

### 6.4 `policy.yaml` (sketch)

```yaml
version: 1
absence_types:                   # not versioned; days refer to the id
  - { id: vacation, name: Urlaub }
  - { id: release, name: Freistellungstag }
  - { id: sick, name: Arbeitsunfähigkeit }
  - { id: timeOff, name: Überstundenabbau, credits_target: false }
policies:
  - valid_from: 2026-01-01
    timezone: Europe/Berlin
    week:
      target_hours: 35
      workdays: [mon, tue, wed, thu, fri]
    public_holidays: DE-NI
    window: { start: "06:00", end: "22:00" }
    min_night_rest: 8h
    daily_cap:
      default: 10h
      trip_without_own_driving: 14h
    breaks:
      - { after: 6h, min: 30m }
      - { after: 9h, min: 45m }
    travel_time: full            # full | within_normal_hours | passive_factor
    rounding: { step: 15m, mode: nearest }
    padding_break:
      placement: [before_return, longest_still, after_real_break]
      avoid: [calendar_meetings]
    separate_balance:
      draw_down: { prefer: home_office, up_to: daily_target }
    balances_start: { date: 2026-11-30, overtime: 14h, separate: 0h }
    weekends_and_holidays: ask
```

A place on the phone is one or more circles, each with its own radius (0.5.0): a large site
is covered by several circles, inside any of them counts as there, and moving between
overlapping circles neither leaves nor enters it. Each circle is one geofence (iOS watches
20 in all). The work log carries only the first circle.
`places.yaml` lists places (name, kind, centre, radius or polygon); `topics.yaml` (later)
an optional label hierarchy. `policy.yaml` can also be edited in the app (0.6.0), as a form (every rule, versions by
`valid_from`, absence kinds) or as text. The form changes the file in place like a
round-trip YAML editor (`PolicyPatcher`): only the lines of changed values are rewritten,
each keeping its comment; missing keys are added to their block; the result must read back
as exactly the edited rules. Where that can't be done (an unusual layout, or problems in the
file) it asks before writing the file anew (`PolicyWriter`, template layout, no own
comments). Files with Windows line ends are read too. The text editor checks it while typing,
saves only without problems, and writes it back to `Waybook/config`; until the folder has
it, the folder's older copy doesn't replace the edit. The app validates every file on import and shows errors with
line numbers.

## 7. Apps

### 7.1 Apple Watch

- **Main screen: action list.** Totals on top (today, week); rows *Work · \<place\>* (with
  timer when running), *Home office*, *Business trip*, *Dictate*. Tapping the running row
  offers pause, stop, switch description/label.
- **Slips:** a tap that switches between work, home office and travel within 2 minutes of
  the last such tap corrects it (owner's wish, 2026-12-07): one entry from the first tap
  on, of the last tap's kind and place (`TimelineBuilder.switchGrace`). Pauses, stops and
  geofence entries are never folded.
- **Smart Stack widget**: status, today/week totals, buttons **Start/Stop** and **Dictate**
  (work without opening the app).
- **Complication**: today's hours.
- Prompts as in 5.4. Driver questions appear on the watch through the phone's notification.

### 7.2 iPhone

Tabs: **Today** (start screen), **Inbox**, **Month**, **Settings**.

- **Today**: map of today's movement, totals (work, break, travel), timeline with
  dictations attached; detected items dashed.
- **Day view** (any day): timeline + map; switch *Real / Employer / Both*; split, merge,
  move, relabel segments; drag the padding break; per-day decisions (weekend choice,
  refuse draw-down).
- **Inbox**: detected trips, driver questions, new places (*Name it / Not a place / Ask
  later*), weekend/holiday decisions, draw-down proposals, label suggestions.
- **Month**: **weekly review** (one screen per week; fix what's wrong, then *Confirm week*),
  balances, **places map** (name new places, move pins, mark private), reports.
- **Settings**: places, config import from the Synology folder, backup status and "Back up
  now", dictation language, watch GPS option, prompt times and per-type switches, delete
  all data.
- **Meetings from the iPhone's calendar** (0.4.5): the work calendar synced into Apple
  Calendar (Exchange account or Outlook's calendar sync), read with EventKit, read-only, on
  the device. The calendars are picked in EventKit's own chooser. Past meetings (from the
  first recorded day, at most 62 days back) become descriptions exactly like the PC's
  ("09:00–10:30 Title (Kalender)", written at the end, id "cal" + a hash of the event's
  external id and start), once each: a deleted one doesn't come back, and a meeting that
  also arrives from the PC (same text, same minute) is kept once. All-day, free, cancelled
  and declined entries don't count. Imported when the app comes to the front. The settings
  screen shows today's meetings, so it is visible whether the company shares titles or only
  busy times (then the descriptions say "Busy", and breaks still avoid them). A company
  can withhold the calendar from apps it didn't install or restrict access; then the PC
  route stays. That is the owner's case: the managed Exchange account's calendars appear in
  the system picker but not to Waybook's EventKit access; the screen lists them as not
  readable instead of dropping them silently.
- Live Activity on the lock screen while working (off by default since 0.5.0; iOS also
  shows it in the watch's Smart Stack); Shortcuts actions (start/stop work,
  toggle home office for the NFC tag, start trip, dictate); Control Center / Action button.

### 7.3 PC companion (work PC, Windows and Ubuntu)

Portable app, no installation, no admin rights. Tray icon (Windows tray, Ubuntu
AppIndicator).

- **Activity tracking**: keyboard/mouse idle time, screen lock/unlock, sleep/resume
  (Windows: Win32 API; Ubuntu 24.04 GNOME/Wayland: Mutter idle monitor and screensaver
  signals over D-Bus). Stored locally on the work PC.
- **Prompt**: after **30 min** of activity not covered by a calendar entry or description,
  a small window in the screen corner asks *"What are you working on?"*: text field, recent
  descriptions as one-tap chips, *Later*. It closes on its own after 2 minutes if ignored.
- **Calendar**:
  - M365 Copilot copy & paste: the companion shows a prompt ("list my events from … to …
    as CSV"), you paste Copilot's answer back;
  - manual paste/import of CSV or .ics;
  - classic Outlook, if installed on Windows: read directly.
  - or on the iPhone itself, if the work calendar is in Apple Calendar (7.2); the phone
    keeps a meeting once when both send it.
- **LLM**: a small VS Code extension uses GitHub Copilot's models through VS Code's language
  model API and talks to the companion on localhost. M365 Copilot copy & paste works as a
  fallback. Used for: grouping descriptions and calendar titles into suggested labels,
  summarising a week. Before each request the companion shows exactly what will be sent
  (descriptions and calendar titles, never places or coordinates); suggestions are reviewed
  before they are applied, never accepted wholesale without a preview. One switch turns
  LLM use off.
- **Merge**: import the phone's log; phone and PC data side by side per day. Rule: **either
  source counts**, disagreements are flagged as `detected` for a quick decision.
- **Map review**: month view on OpenStreetMap: name places, move pins.
- **Export** the corrected log back to the phone (file, QR codes, or local Wi-Fi).
- The PC shows real times. The employer version is computed on the iPhone (single policy
  engine).

## 8. Data exchange

### 8.1 Synology Drive folder

Chosen once in the Files app. Layout:

```
Waybook/
  config/    policy.yaml  places.yaml  topics.yaml
  backup/    waybook-2026-11-28.wbk      (full backup, last N kept, restorable on a new phone)
  logs/      2026-11.log                  (complete log, same format as the work log)
  tracks/    2026/2026-11-17.gpx
  reports/   Arbeitszeit 2026-11.pdf/.csv  Arbeitszeit (echt) 2026-11.pdf/.csv
  holidays/  2026-08-norway/index.html …
```

Backups run when the app is active; the Files provider may not allow writing in the
background (section 12). iOS doesn't allow picking a folder inside third-party storage apps
(Synology Drive, OneDrive): the folder is on the NAS itself, connected in Files over SMB, so
the backup runs whenever the NAS is reachable. Or, independent of the Files app, over
WebDAV straight to the NAS (Synology WebDAV Server), also away from home; a self-signed NAS
certificate is pinned on first use after the user confirms its fingerprint, the password
stays in the keychain. A one-off zip ("Create backup file") can be saved into any storage
app. Audio, tracks and motion are kept once (`Waybook/audio`, `tracks`, `motion`) and only
new or grown files are copied.

### 8.2 Work log file

A plain UTF-8 text file you could read and even edit by hand; the exact grammar goes into
`docs/LOG-FORMAT.md`. Sketch:

```
# waybook log v1 · exported 2026-11-28 18:02 from iPhone · 2026-11-16..2026-11-22 · Europe/Berlin
place  home      "Home"                home
place  office    "Office"              work-site  52.37590,9.73200 r150
place  cust-wob  "Customer Wolfsburg"  customer   52.42310,10.78650 r200

2026-11-17  05:31-08:31  travel  car driver  from=home to=cust-wob   detected   #a7f3
2026-11-17  08:31-12:15  work    at=cust-wob                          confirmed  #a7f4
2026-11-17  12:15-12:45  break                                        detected   #a7f5
2026-11-17  10:12        note    de "Vormittags Prüfstand-Auswertung …"          #a7f9
2026-11-18  17:45-18:20  work    at=home source=pc                    detected
```

- `#id` keeps the round trip stable; a line without an id is new (e.g. added on the PC).
- A line starting with `x` deletes that entry.
- If the phone changed an entry after exporting it, the phone asks which version wins.
- Coordinates appear only for work places and stays at work places (needed for the PC map).

### 8.3 Transfer routes between iPhone and work PC

Email to yourself, company OneDrive/Teams (share sheet), local Wi-Fi (the companion shows a
pairing code; phone and PC on the same network), and QR codes shown by the companion for
the corrections back to the phone. A QR import that stops halfway can be resumed; nothing is
applied until all codes are read.

As built (3c): the companion shows a pairing code (QR: address, one-time token, a fresh
256-bit key). The phone scans it, sends its log and receives the corrections in the same
request, both sealed with AES-256-GCM under that key, so nothing readable crosses the
network and the key never does. Without a shared network the companion runs the
corrections as a series of QR codes ("WB1:id:i:n:base64"); the phone collects them in any
order and imports once all are there. A work PC's firewall may refuse the incoming
connection; then QR codes or a file. Shared test vector: `fixtures/exchange/sealed.json`.

Recommended rhythm: **weekly**, as part of the weekly review (on a home-office day phone
and laptop share a network, so local Wi-Fi is one tap each way). The month end is then only
the final pass. Both sides show when the last exchange happened. PC-only findings (e.g.
laptop work at home) reach the phone with the next exchange, not earlier.

### 8.4 Reports

- Export any time, for any range, from the iPhone.
- Monthly on the 1st: both reports are generated, saved to the Synology folder, and a
  notification offers to share the employer report. If the month still has open items, the
  notification says how many and offers *Review first* or *Create anyway*.
- Ignored items never block anything: detected values count as they are. The real report
  marks unconfirmed days; the employer report doesn't.
- **Real report** (for you): real times, kinds of time, places, descriptions, both balances.
- **Employer report**: employer version only (start, end, breaks, totals, kinds of time,
  trips with means of transport, overtime balance, registered overtime when used). No real
  times, no separate balance.
- Formats: PDF (A4 landscape) and CSV (semicolon-separated with BOM, as German Excel
  expects) (A5). Labels follow the phone's language.
- The monthly reports are created when the app is opened on the 1st or later (iOS doesn't
  run apps at a set time); a notification on the 1st at 08:20 is the reminder.

## 9. Holiday presentations

- **Holiday mode** (manual start/stop): detailed GPS track on the phone; on the watch
  without the phone, the coarse track if enabled.
- **Diary**: one entry per day, more when you visit several places; text (typed or
  dictated, also on the watch), photos, videos, map of the movement.
- **Media sources**: Photos library; photo folders on the NAS, read over WebDAV (9.1).
  Media are matched to the track by time and location.
- **Output**: a folder (`index.html` + media) and a zip, viewable in any browser offline:
  - scrolling story per day (map, route, photos, text);
  - fullscreen slideshow for the TV, with the route animated between stops.
- Maps are rendered to images when the presentation is built, so viewing needs no network.
- Videos downscaled to 1080p (A6). Shared with family through a NAS share or the zip.

### 9.1 How it is built (milestone 4)

- **Start and end** are journal events (`vacationStart` with an optional title,
  `vacationEnd`) from the phone (Today, Settings › Holidays) or the watch, so a holiday
  started on the watch without the phone arrives later like any other event. A holiday that
  is over can be added afterwards with its dates. Title, dates, "deleted" and the
  presentation settings are the user's edits in `vacations.json`, keyed by "v" + the start
  event's id.
- **While it runs**: GPS track on the phone (precise ≈ 10 m, or ≈ 100 m to save battery)
  while farther from home than the away radius (9.2); no business-trip detection (a detected trip running when the holiday starts is dropped:
  it was the drive there); no home-office morning question; visits during holidays are
  never proposed as new places. The watch records its coarse track when the phone is away,
  if "Track without iPhone" is on.
- **Diary**: every note recorded during a holiday (dictated on the watch or phone, or typed
  on the holiday screen, also for a past day) is a diary entry. Diary entries stay out of
  the work log, the reports and the PC exchange. Per day: stops (stays of 10 minutes or
  more from the track and visits; named after your own places, else the nearest town of the
  bundled list; neighbouring stops of one town merged), the route, distances per transport
  mode, notes, photos and videos.
- **Employer version**: the holiday screen offers to mark its workdays without work as the
  absence `vacation` (or the first configured kind that keeps the target).
- **Media**: photos and videos of the Photos library taken during the holiday, screenshots
  left out; "favourites only" and per-item exclusion on the day screen. Each item goes to
  its day and to the stop it was taken at (within 15 minutes), else the nearest stop within
  1 km of its position, else "on the way".
- **Output** in `Documents/Holidays/<yyyy-mm-title>/` (visible in the Files app) and a zip
  next to it; "Save to backup folder" copies the folder to `Waybook/holidays/` on every
  backup target. `index.html`, `presentation.css`, `presentation.js` (the template, from the
  app bundle), `data.js` (all content; a script so `file://` pages can load it), `maps/`
  (MapKit snapshots, 1920×1080, muted, no points of interest; the route and stops are drawn
  by the page so they can be animated) and `media/` (photos 2048 px JPEG, videos MP4 at
  most 1920×1080 with a poster).
- **Story**: title over the whole route, a day index, then per day its map with numbered
  stops, and the notes and photo rows in time order, grouped by stop. Photos open in a
  lightbox.
- **Slideshow** (button or key S): title, the whole route drawn, then per day a title card,
  the route animated to each stop, the stop's photos (slow zoom), videos (to their end) and
  notes as quotes. Arrow keys / space / tap, P pause, F fullscreen, Esc back; the screen is
  kept awake.
- **Photos on the NAS** (0.4.3) as a second source, read as plain files over WebDAV (not
  the Synology Photos API): an address in the settings (e.g. the shared folder `photo`),
  with the backup's login by default (it then needs read access there) or a user of its
  own. Per holiday you choose folders; their photos and videos (JPEG, HEIC, PNG, common RAW,
  MOV/MP4; also in subfolders, `@eaDir` and `#recycle` skipped) taken during the holiday
  count. The first 256 KB of each file give the time (EXIF with its offset, else the movie
  header) and position, and the embedded preview; else the file name ("IMG_20260807_…"),
  else the server's file date. Synology's own small preview (`@eaDir`) is used when WebDAV
  shows it. What was read is cached by path, size and date. NAS files count as favourites
  and can be left out one by one; the whole file is fetched only when building.

### 9.2 Time off and trips away (0.4.2)

Not every day off is a trip worth a presentation, and the wish for one can come afterwards.

- **Time off** (Settings, the Weeks tab, the Holidays screen): absences entered ahead for a
  range of days, any kind from `absence_types`. Only workdays get the absence; weekends and
  public holidays in between stay free and don't split the range in the list. The list shows
  what is planned, this year's earlier time off and the vacation days taken and planned.
- **Days off** are weekends and public holidays (by the policy), absence days and holidays.
  On absence days and during holidays there is no business-trip detection; on days off no
  home-office morning question. Weekends and public holidays keep the detection, since
  business trips happen then too.
- **Recording**: during a holiday and on days off the phone records the route (holiday
  quality, 9.1) only while farther from home than the away radius (default 30 km, set on the
  Holidays screen); at home nothing beyond the usual visits. Every new position re-checks.
- **Trips away**: the Holidays screen lists the last 60 days' stretches far from home
  (from the last position at home to the first one back, at least 4 hours) that fall mostly
  on days off, aren't in a holiday or a business trip you kept, and weren't hidden. Named
  after the town farthest from home. *Make holiday* turns one into a holiday (a running one,
  started back then, if you are still away); business trips detected inside it are dropped
  with their legs, as when a holiday is entered afterwards or its dates change.
- **Presentation**: only when you ask for it on a holiday's screen, as before.

## 10. Technical architecture

### 10.1 Repository layout

```
project.yml              XcodeGen definition (the .xcodeproj is generated, not committed)
WaybookKit/              Swift package: model, log format, policy engine, holidays, merge
WaybookPhone/            iOS app
WaybookWatch/            watchOS app
WaybookWatchWidgets/     watch widgets + complications
WaybookPhoneWidgets/     iOS widgets, Live Activity, controls
companion/               PC companion (Tauri 2: Rust + TypeScript UI)
companion-vscode/        VS Code extension (Copilot bridge)
fixtures/                shared test vectors: logs, policies, expected employer days
docs/                    SPEC.md, LOG-FORMAT.md, DEPLOYMENT.md (German)
.github/workflows/       build.yml, testflight.yml, companion.yml
```

### 10.2 Choices

- **iOS/watchOS**: SwiftUI, SwiftData (or SQLite) store, WatchConnectivity, Core Location,
  Core Motion, App Intents, WidgetKit, ActivityKit, on-device speech (SpeechAnalyzer).
  Swift 6 toolchain, language mode as the code allows.
- **Single policy engine** in `WaybookKit`, pure Swift without Apple frameworks, so CI tests
  it on Linux. The PC works with real data only.
- **PC companion: Tauri 2.** Small portable binaries, a web UI (Leaflet + OpenStreetMap for
  the map), tray and notifications, native APIs from Rust (Win32, D-Bus). Windows: single
  `.exe` (uses the WebView2 runtime built into Windows 10/11). Ubuntu: AppImage or tarball.
- **Shared contract**: the log format, with fixtures in `fixtures/` that both the Swift
  tests and the Rust tests must pass.

### 10.3 Build and distribution

Same approach as pokit-watch, no Mac needed:

- `build.yml` on every push: `WaybookKit` tests on Linux, simulator build, unsigned device
  archive, bundle checks, simulator screenshots (demo data via launch arguments).
- `testflight.yml`, started by hand: archive unsigned, sign with Apple's cloud certificate,
  upload. Build number = UTC timestamp.
- `companion.yml`: Rust/TS tests, Windows `.exe` and Ubuntu packages as artifacts.

Bundle IDs to register (`docs/DEPLOYMENT.md` will list the steps):
`io.github.dionho.waybook`, `….waybook.widgets`, `….waybook.watchkitapp`,
`….waybook.watchkitapp.widgets`, and the App Group `group.io.github.dionho.waybook`.

## 11. Milestones

1. **Core** → first TestFlight build
   - data store, segments with states, sync watch ↔ phone;
   - manual start/stop (work, home office, trip), office geofence auto start/stop;
   - watch app (action list), Smart Stack widget, complication;
   - dictation (watch audio → phone transcription), prompts;
   - iPhone Today, day view with editing, Inbox, weekly review;
   - Synology folder backup and log export/import (file).
2. **Detection, policy, reports**, in two builds:
   - **2a detection**:
     - visits and new places, trip detection, transport guess per leg (speed profile and
       bundled railway/airport data), driver question;
     - home office: morning question and forgotten-stop reminder (the NFC action shipped
       with milestone 1);
     - places map on the phone, watch coarse track while the phone is away, Live
       Activity, audio clean-up after 30 days.
   - **2b policy and reports**:
     - policy engine + `policy.yaml`, employer version, both balances (start values in
       6.1), draw-down proposals, weekend/holiday decisions, Niedersachsen holidays,
       vacation and sick days;
     - reports (PDF/CSV), monthly generation.
     - Not in 2b: wrapping padding breaks around calendar meetings (needs the PC
       calendar, milestone 3); a side-by-side "both versions" day view (the day view
       switches between real and employer).
3. **PC companion**, in three steps:
   - **3a**: Tauri app (portable Windows `.exe`, Ubuntu AppImage) with tray and start at
     login; activity tracking (idle time, screen lock, sleep); the 30-minute prompt with
     recent descriptions; phone log import, merge view (PC activity in gaps proposed as
     detected work, conflicts with phone breaks to decide), export of the corrections as a
     file. Shared log fixtures for the Swift and Rust parsers.
   - **3b**: calendar (Copilot question and pasted answer, CSV/Markdown/.ics, classic
     Outlook through PowerShell/COM); meetings count as described time for the prompt, go
     to the phone as descriptions ("09:00–10:30 Title (Kalender)", stable `pc` ids, sent
     once), and meetings nobody recorded are proposed for a decision; map review on
     OpenStreetMap (move, rename, add work places; sent as `place` lines).
   - **3c**: QR codes and local Wi-Fi (both sides, see 8.3); VS Code Copilot bridge
     (`companion-vscode/`: a server on 127.0.0.1 that only the companion can call, with a
     token in `~/.waybook/vscode-bridge.json`) and label suggestions: the companion shows
     the exact text (numbered descriptions and meeting titles with day and time, no places),
     asks Copilot through VS Code or offers it for M365 Copilot, and turns the answer into
     a label per work entry (the label covering most of its time), reviewed before it is
     applied and sent to the phone like any other change.
4. **Holidays** (9.1)
   - holiday mode, diary, Photos (built); Synology Photos (next);
   - HTML5 story and slideshow with pre-rendered maps (built).

## 12. Risks and things to verify on the devices

| Risk | Plan |
|---|---|
| The watch noticing that the phone is out of reach while in the background, and watchOS limits on background GPS | Verify early in milestone 1. Fallback: a "phone not with me" toggle on the watch |
| Geofence latency (minutes) and misses | Raw events kept; times editable; weekly review |
| Train vs. car accuracy | Always `detected`; one tap to correct |
| Writing to the Synology Drive folder in the background | Back up when the app is active; manual "Back up now" |
| Unsigned portable `.exe` blocked by SmartScreen/AppLocker; VS Code extension policy; AppImage needs FUSE on Ubuntu 24.04 | Test on your PCs at the start of milestone 3; tarball as an alternative to the AppImage |
| Free-form Copilot answers when pasting | Strict output format in the prompt, tolerant parser, preview before import |
| German speech recognition with technical terms | Custom vocabulary from your descriptions where the API allows; transcripts editable |
| Synology Photos API is unofficial | Isolated adapter; Photos library always works |
| No Mac: UI only visible in simulator screenshots and on the devices | Demo mode with launch arguments; screenshots in CI; small steps |

## 13. Assumptions (confirmed 2026-11-28)

- **A1** Daily cap: 10 h on normal days and on trip days where you drove yourself at any
  point; 14 h on trip days without own driving.
- **A2** Rounding: employer times to the nearest 15 min.
- **A3** Draw-down: proposals on home-office days fill the day up to the daily target (7 h),
  never beyond, and are confirmed in the weekly review.
- **A4** Minimum breaks apply to the employer version only; the real version keeps the real
  breaks.
- **A5** Report formats: PDF and CSV; Excel only if the company needs it.
- **A6** Videos in presentations: 1080p.
- **A7** The 11 h rest from round 1 is replaced by the 8 h night rest that the 06:00–22:00
  window guarantees.

## 14. Walkthrough with a test user

Method: a text prototype of one week plus the month end
([`usability/walkthrough-week47.md`](usability/walkthrough-week47.md)), played through by a
Sonnet subagent. It had a persona matching your profile but no knowledge of this spec.

Adopted:

- **Day summary in plain words.** The padding break is labelled as worked time in the app,
  and the separate balance is shown with its goal (6.3).
- **Breaks visible in totals.** The test user couldn't explain 6:28 h vs. 6:58 h (5.3).
- **Train and plane legs count as passenger without asking.** The 14 h cap then applies
  automatically (5.1).
- **Reminder for a forgotten home-office stop** (5.3).
- **Limits on dictation prompts:** no prompt right after a dictation, late work ends moved
  to the next morning, *Not today*, per-type switches (5.4).
- **Weekend choice can be remembered as a rule** (6.2).
- **Inbox wording:** *Not a place / Ask later* instead of the ambiguous *Ignore*. Trip
  destinations get named in the trip card (5.3, 7.2).
- **Exactly what is sent to Copilot is shown before every request.** Suggestions are
  previewed before they are applied, and one switch turns LLM use off (7.3).
- **Weekly exchange rhythm with the PC.** The interrupted QR imports can be resumed (8.3).
- **Open items never block the monthly reports;** the reminder says how many are open (8.4).
- **Backup status and "delete all data"** in Settings (7.2).

Not adopted, because they contradict your choices; softened instead:

- *Drop the daily and 3 h dictation prompts.* Kept (your W3 choice), but with the limits
  above.
- *No cloud LLM.* GitHub and M365 Copilot stay (company tools you chose), with the preview
  and the off switch.
- *Guess the driver from history instead of asking.* You chose to be asked after every car
  trip. Only train and plane legs are no longer asked about.
- *Sync the work PC through the NAS folder.* Not possible, since work data reaches the PC
  only by manual transfer. The weekly rhythm makes the round trip smaller instead.
- *Read the calendar from an .ics file instead of Copilot.* An .ics import is already
  supported. New Outlook has no direct export, so the Copilot paste stays the main route.

When a milestone changes a flow, the walkthrough is updated and run again.

## Appendix: decisions from the sketch page

| | Choice |
|---|---|
| W1 Watch main screen | Action list |
| W2 Widget buttons | Start/Stop + Dictate |
| W3 Dictation prompts | When work ends; after 3 h without a note |
| P1 iPhone start screen | Today (Inbox as a tab) |
| P2 Confirmation | Weekly review |
| P3 Padding break | Before the return journey; wrap around fixed meetings; customisable; window 06:00–22:00 |
| P4 Home office | NFC tag, morning question at 08:30, work PC active while at home |
| P5 Map review | iPhone and PC |
| C1 PC prompt | Small corner window after 30 min |
| C2 GitHub Copilot | VS Code with Copilot |
| C3 Merge rule | Either source counts, flagged |
