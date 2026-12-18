# waybook

iOS + watchOS app that records work time, business trips and whereabouts without any cloud
service, plus a PC companion (later) and offline holiday presentations (later). The owner
has a Windows PC, an Ubuntu work PC, an iPhone 17 Pro and an Apple Watch SE 3, and **no
Mac**. The scope and every decision so far are in `docs/SPEC.md`; read it before changing
behaviour.

## Where things are

- `WaybookKit/` – Swift package without Apple frameworks: model, raw events, timeline
  builder, store, watch status projection, work-log text format, policy engine
  (`YamlLite`, `Policy`, `Holidays`, `DayData`, `EmployerEngine`, `Reports`), private holidays
  (`Vacation`, `Diary`, `Presentation`). Tested on Linux.
- `WaybookPhone/` – the iPhone app (main app: review, editing, detection, transcription,
  exports).
- `WaybookWatch/` – the watch app (quick actions, totals, dictation with the system text
  input, own journal when the phone is away).
- `WaybookWatchWidgets/` – Smart Stack widget and complications.
- `WatchShared/` – sources compiled into both watch targets (App Group access, intents).
- `WaybookPhoneWidgets/` – iOS widget extension: the Live Activity. `PhoneShared/` – its
  attributes, compiled into the app and the extension.
- `WaybookPhone/Resources/Presentation/` – the offline holiday presentation template
  (`index.html`, `presentation.css`, `presentation.js`; reads `data.js`), bundled as a folder
  reference. Check it in a browser with a generated `data.js` (Playwright works here).
- `WaybookPhone/Resources/Geodata/` – offline railway grid, stations, airports, towns, built
  by `tools/build_geodata.py` in `.github/workflows/geodata.yml` (commit with `[geodata]`;
  the sources are not reachable from the development container).
- `project.yml` – XcodeGen definition. `.xcodeproj`, `Info.plist` and `.entitlements` files
  are generated.
- `AppShared/` – sources compiled into the phone app and both watch targets (formatting,
  audio recorder, WatchConnectivity keys, notification categories).
- `tools/make_icons.py` – draws the app icons. `tools/make_catalogs.py` – writes the German
  String Catalogs from `tools/translations_de.json` (keys found by `tools/extract_strings.py`).
- `companion/` – the PC companion (milestone 3): Tauri 2, Rust in `src-tauri/` (`worklog.rs`
  the log contract, `merge.rs` phone + PC, `store.rs`, `lib.rs` tray/tracker/commands),
  `src-tauri/activity/` (idle and lock per platform, the span tracker; its own crate so it
  type-checks for Windows on Linux), `calendar.rs` (tables, .ics) and `outlook.rs`
  (PowerShell/COM), `describe.rs` (description times). Preact + TypeScript UI in `src/`
  (`app.tsx`, `calendar.tsx`, `map.tsx` with Leaflet) with a browser mock (`mock.ts`).
- `companion-vscode/` – the VS Code extension that hands the companion's prompts to GitHub
  Copilot (`vscode.lm`), listening on 127.0.0.1 with a token file in `~/.waybook/`.
- `fixtures/worklog/` – log files and the parse result both the Swift and the Rust tests
  must produce. `fixtures/descriptions/cases.json` – time references in descriptions
  ("die letzte halbe Stunde …"), resolved by `DescriptionTimes` (Swift) and `describe.rs`
  (Rust) alike; add a case for every rule change, in both.
- `docs/SPEC.md` – specification; `docs/usability/` – text prototypes for walkthroughs.

## Building and checking

Nothing Apple-specific can be built locally without a Mac. GitHub Actions is the compiler:

- `swift test --package-path WaybookKit` wherever a Swift toolchain exists. In a Linux
  session without one, Docker does it (start `dockerd` if it is not running):
  `docker run --rm -v "$PWD/WaybookKit":/pkg -w /pkg swift:6.2-noble swift test`.
- Every push runs `.github/workflows/build.yml`: WaybookKit tests on Linux and macOS,
  simulator build, ad-hoc signed device archive, bundle and entitlement checks.
- `.github/workflows/testflight.yml` is started by hand and needs the Apple Developer
  secrets. It archives **ad-hoc signed** (not unsigned as in pokit-watch) so the export
  keeps the watch targets' App Group entitlement. Besides the manual button (only once
  the workflow is on `main`), a commit on a `claude/**` branch with `[testflight]` in its
  message uploads, `[testflight-check]` only checks signing. The owner has allowed runs
  whenever a build is ready (2026-11-28); the repository secrets are set.
  Builds may go to external testers since 0.4.6 (`testFlightInternalTestingOnly` false;
  earlier builds can never be). `[testflight-external]` (or the dispatch input "external")
  adds the job *Give to external testers*: `tools/testflight_external.py` waits for
  processing, sets "What to test" (commit title), adds the build to the external group
  (repository variable `TESTFLIGHT_GROUP` if there are several) and submits it for
  TestFlight App Review. It reaches a person outside: use it only when the owner wants the
  external tester to get the build. `[testflight-handover]` does the same for the newest
  build already uploaded (job *Hand the newest build to external testers*, no upload).
  `tools/asc_status.py` (`[asc-status]`) shows both TestFlight states, the groups and which
  Test Information fields are filled (yes/no only).
  `tools/asc_feedback.py` (`[asc-feedback]`, also `[asc-crashes]`) fetches what testers sent
  from TestFlight: shared crash reports and feedback with screenshots. Each item is printed
  encrypted to `tools/crash_key.pem` (the logs are public); a session that wants to read
  them generates its own RSA key pair, commits the public half there and decrypts the job
  log with `--decrypt private.pem out_dir` (text plus screenshots as JPEG; the private half
  stays in the scratchpad, never in the repository). Reach for it first when the owner
  reports a crash or says they sent feedback.

- The simulators run a demo mode: `-WaybookDemo` (the walkthrough week, clock frozen at
  Fri 2026-11-20 14:20). Phone: `-WaybookTab today|inbox|month|settings`,
  `-WaybookDay 2026-11-17`, `-WaybookHoliday` (the demo's Harz weekend), `-WaybookScreen
  timeoff|holidays`. Watch: `-WaybookScreen running|dictate|prompt`. A commit message
  containing `[screenshots]` makes CI commit fresh screenshots to `docs/screenshots/`; pull
  before the next push.
- Before pushing app code, a free syntax check:
  `docker run --rm -v "$PWD":/src -w /src swift:6.2-noble bash -c 'for f in $(find WaybookPhone AppShared WaybookWatch WatchShared WaybookWatchWidgets -name "*.swift"); do swiftc -frontend -parse "$f"; done'`

Companion (Linux session; needs `libwebkit2gtk-4.1-dev libayatana-appindicator3-dev
librsvg2-dev libxdo-dev` from apt): `cd companion && npm ci && npm run build`,
`cargo test --manifest-path src-tauri/Cargo.toml` and `--manifest-path src-tauri/activity/Cargo.toml`,
`cargo check --target x86_64-pc-windows-msvc` in `src-tauri/activity` for the Win32 code,
`npx tauri build --no-bundle` for a binary (runs under `xvfb-run dbus-run-session`).
`npx vite` serves the UI with the mock backend for browser checks. CI:
`.github/workflows/companion.yml` builds `Waybook.exe`, `Waybook.AppImage` and the
extension's `.vsix` (`cd companion-vscode && npm ci && npm run package`) as artifacts.

A compile error costs a full CI round trip (~5–10 min): keep changes small, stay with APIs
that exist on iOS 26 / watchOS 26, read the surrounding code before editing. Swift
language mode 5 in the app targets. WaybookKit's `Timeline` clashes with WidgetKit's: write
`WidgetKit.Timeline` in widget code.

## How the data flows

- Every device appends raw `JournalEvent`s to its own journal (phone: Application Support;
  watch: App Group, shared with the widget). Raw events are never edited.
- The phone derives the timeline (`TimelineBuilder`), lays the user's corrections
  (`Overrides`) over it (`Timeline(derived:overrides:)`) and sends the watch a
  `WatchSnapshot` (application context). The watch shows `StatusProjector.project(...)`:
  snapshot plus its own events the phone hasn't confirmed yet.
- Watch → phone: events and dictated text notes as queued `transferUserInfo` (delivered
  whenever the phone is back). The phone's own dictations are audio, transcribed with
  `requiresOnDeviceRecognition`; audio from the watch (`transferFile`) only came from builds
  before 0.7.0.
- Segment ids come from the event that opened them ("s" + event id), so overrides keyed by
  id survive rebuilds. Pieces of a derived segment cut by an override get ".1", ".2"; editing
  a piece materializes all pieces (`TimelineEdit.swift`). Running segments can't be edited.
- The work log text format (`docs/LOG-FORMAT.md`) is the contract with the PC companion.
- Location (milestone 2a): visits and significant changes all day, detailed GPS only during
  trips (`LocationService.setTripTracking`). Track points, visits and the trip's Core
  Motion samples live in the store (`tracks/`, `visits.jsonl`, `motion/`). Trip start/end
  are detection events (`tripDetectedStart/End`, recorded by `AppModel.detectTripStart` and
  on arriving home or at a work site); the builder fills every trip with legs from
  `TripAnalyzer` + `TransportClassifier`, but only where no event explains the time. Driver
  answers are `driverAnswer` events matched by a time inside the car leg. The watch's
  optional track arrives later; `TripDetector` finds trips in it afterwards.
- Employer version (milestone 2b): `EmployerEngine.compute` runs day by day from the
  policy's `balances_start` (draw-downs depend on the balance before the day) and fits each
  day per SPEC 6.2; `AppModel.refreshEmployer` runs it on every rebuild. Invariant: real
  active = reported + `toSeparate` (except "leave out" days). Per-day decisions and
  absences live in `days.json` (`DayData`), never in the journal. Registered overtime
  ("Angemeldete Überstunden", 2026-12-16): `DayDecision.registeredOvertime` moves hh:mm of a
  day out of the overtime balance (`EmployerDay.registered`, `EmployerResult.registeredAfter`,
  `AppModel.registeredBalance`); the employer version itself doesn't change. `policy.yaml` is read from
  the backup folder's `Waybook/config/` when the app comes to the front and kept as a local
  copy; parse problems are shown by line, the rest keeps defaults. Reports: `ReportBuilder`
  + `ReportFormat` (CSV) in the Kit, `ReportPDF` on the phone; monthly ones are created on
  opening the app from the 1st on (`ReportService.createMonthlyIfDue`).
- Backups (`BackupService`) go through `BackupTarget`: `FolderTarget` (a Files folder by
  security-scoped bookmark; iOS doesn't allow folders inside third-party storage apps) and
  `WebDAVTarget` (`WebDAV.swift`: Keychain password, certificate pinned on first use). Both
  carry backups, logs, reports and `config/policy.yaml`.
- Holidays (milestone 4, SPEC 9.1): `vacationStart`/`vacationEnd` events pair into `Vacation`s
  (`Vacations.derive`), the user's edits and presentation settings in `vacations.json`
  (`VacationData`, "v" + start event id; `Vacation`, not "Holiday", because `HolidayCalendar`
  is the public holidays). Notes inside a holiday are the diary: `model.workNotes` (everything
  else) feeds the work log, reports and PC exchange. `DiaryBuilder` makes the days (stops via
  `TripAnalyzer`), `PresentationService` (phone) renders maps, exports media and writes
  `data.js` through `PresentationBuilder`. `LocationService.setVacationTracking` next to the
  trip tracking, switched by `AppModel.shouldRecordRoute`: during a holiday or on a day off
  (`isDayOff`: weekend/public holiday by policy, absence, holiday), only while farther than
  `awayRadiusKm` from home (SPEC 9.2). Planned time off is plain `DayData` absences
  (`AppModel+TimeOff`, `AbsenceRange`); `AwayDetector` finds trips away for "Make holiday".
  NAS photos (`NASPhotoSource`, `NASMedia` in the Kit): folders per holiday
  (`VacationEdit.nasFolders`), read over a second `WebDAVTarget` (photo address, own or the
  backup's login), header bytes for EXIF/movie dates, an index cache in Caches/NASPhotos;
  `LibraryMedia.source` is `.library(PHAsset)` or `.nas(NASFile)`.
- Calendar meetings (0.4.5, SPEC 7.2): `CalendarService` (EventKit, full access, read-only)
  reads the calendars in `settings.calendarIDs` (EventKitUI's `EKCalendarChooser`);
  `AppModel.importMeetings` (on coming to the front) turns past meetings into notes via
  `MeetingNotes` (Kit) in the PC's form "09:00–10:30 Title (Kalender)", ids "cal…",
  `settings.calendarHandled` so deleted ones don't return; `WorkLogImporter` skips a PC note
  with the same text and minute. `MeetingNotes.interval(of:)` reads meeting time back from
  both calendars' notes; `EmployerEngine.meetings` makes padding breaks wrap around them
  (`Policy.avoidMeetings`, `avoid: [calendar_meetings]`).
- 0.5.0 (owner's first test day): places have further circles (`Place.areas`, `circles`,
  `setCircle`; `Geo.place(at:)` checks all, nearest containing centre wins). Geofences are
  per circle ("placeID", "placeID#2" …) and `LocationService.regionCrossed` keeps the
  circles we are inside (UserDefaults "insideCircles") so a site is entered and left once.
  The log's place line carries the first circle only. Presumed lunch break: `LunchBreak`
  (Kit) proposes a detected break `lunch-<day>`; `AppModel.presumeLunchBreaks` (in
  `rebuild`) adds it as an override once per day (`DayData.lunchOffered`), length =
  `minimumBreak(on:)`, time `settings.lunchStart`. `settings.minBreakMinutes` overrides
  policy.yaml via `PolicySet.withMinimumBreak` in `loadLocalPolicy`. The Live Activity only
  runs with `settings.liveActivity` (off). The transcriber holds the recognizer and task
  while it runs and times out; it no longer needs the app exactly "active".
- Rules form (0.6.0): `PolicyFormView` (Employer version › Edit rules) edits a `PolicySet`
  parsed from the raw file (not `model.policies`, which carries the minimum-break override)
  and saves through `savePolicy`: in place with `PolicyPatcher.patch(text, to:)` (Kit, a
  line-based round-trip editor: rewrites only changed values' lines keeping trailing
  comments, inserts missing keys, matches versions/absence kinds to their lines; nil unless
  the result parses back to exactly the new set), else after asking with
  `PolicyWriter.write(set)` (template layout; parse(write(x)) == x). `PolicySet.parse`
  accepts CRLF files.
- policy.yaml editor (0.6.0): `PolicyEditorView` (Employer version › Edit policy.yaml) parses
  while typing (`PolicySet.parse`), saves only without issues via `AppModel.savePolicy`:
  local copy, then `BackupService.writePolicy` to `Waybook/config`; `settings.policyUploadPending`
  makes `reloadPolicyFromFolder` push the edit instead of pulling the older folder copy.
- Settings structs decode tolerantly (every key optional): a new field must get a line in
  their `init(from:)`, or an update resets the owner's settings. `DayData` too.

## State of things

- Milestone 2a (trips, transport, driver question, new places, places map, home-office
  morning question and reminders, watch track, Live Activity, audio clean-up) is built,
  version 0.2.0 (TestFlight build 2611281600, 2026-11-28); untested on the devices. Transport rules are first guesses
  (`TransportClassifier.classify`); expect to tune them with real trips.
- Milestone 1 (SPEC section 11) is built; nothing has run on a real device yet. To verify
  on the devices: geofence start/stop, watch recording without the phone and the later
  sync, widget buttons (App Group in the signed build), watch dictation → phone
  transcription (German on-device model), "Dictate" on a phone notification shown on the
  watch, backup into the Synology Drive folder, the NFC Shortcut.
- Milestone 2b (policy engine, employer version, both balances, draw-down proposals,
  weekend/holiday decisions, absences, reports, monthly generation) is built, version
  0.3.0 (TestFlight build 2611281741, 2026-11-28); untested on the devices. 0.3.1 makes the
  absence kinds configurable (`absence_types` in policy.yaml, `AbsenceType`). To verify: policy.yaml from the Synology folder, PDF
  layout on paper, monthly reports on the 1st (needs the app opened), German Excel opening
  the CSV.
- Milestones 3a (companion: tracking, prompt, merge, file export) and 3b (calendar from
  Copilot/files/classic Outlook, map review) are built; not tried on the work PC yet. The
  phone keeps `pc…` ids on import from 0.3.2 on and resolves description times from 0.3.3.
  3c is built: the Wi-Fi exchange (pairing QR, AES-GCM, `exchange.rs` /
  `PCExchange.swift`), the QR series (phone 0.3.6), the VS Code bridge
  (`companion-vscode/`, a .vsix from companion.yml) and label suggestions (`labels.rs`,
  `topics.tsx`). None of it has run on the work PC or with a real Copilot yet.
- Milestone 4 (holiday mode, diary, presentation from the Photos library; phone and watch)
  is built, version 0.4.0 (TestFlight upload 2026-11-28); untested on the devices. To verify: the holiday track's battery
  use, PhotoKit export of iCloud originals and 1080p video, MapKit snapshots, the
  presentation on a TV browser. Synology Photos as a source is not built yet (SPEC 9.1).
  0.4.1 (2026-11-29): the WebDAV password field no longer capitalizes and has a show button,
  and the login goes as a UTF-8 Basic header up front. The owner's sign-in failure turned out
  to be the NAS refusing a password with some special character (curl got 401 too); a
  letters/digits password works. WebDAV backup to the owner's Synology is set up.
  0.4.2 (2026-11-29): planned time off, route recording only far from home on days off and
  holidays, "Trips away" to make a holiday afterwards (SPEC 9.2). 0.4.3: photos on the NAS
  over WebDAV as a presentation source (4c; the owner chose WebDAV over the Photos API).
  To verify: EXIF from partial HEIC headers, @eaDir thumbnails over Synology WebDAV, RAW
  export, the time-off flow and away recording on real days off.
- `main` is fast-forwarded to the branch at the owner's request (2026-11-29, last on
  2026-12-02 with 0.4.6, external testers and the hand-over job), so the TestFlight
  workflow's manual button, with its "external" option, works. Keep developing on the
  `claude/…` branch; merge to `main` only when asked. Fast-forward when the branch head is
  a `[skip ci]` screenshot commit, so `main` doesn't take screenshots of its own and diverge.
- 0.6.1 (2026-12-03): tapping any notification crashed 0.6.0 on iOS 27.2.1 (two TestFlight
  crash reports): with the async `UNUserNotificationCenterDelegate` methods Swift calls the
  hidden completion handler from a background thread, and UIKit asserts the main thread for
  the tap's handler. Phone and watch delegates now use the completion-handler forms and call
  back on the main queue. Keep it that way for every UIKit/WatchKit delegate with a
  completion handler.
- 0.7.0 (2026-12-07, owner's wishes): quick switches fold (`TimelineBuilder.switchGrace`,
  120 s: a tap switching work/home office/travel within 2 min of the last such tap corrects
  it; one segment from the first tap with the last tap's kind and id; `TimelineMachine.lastTap`;
  the watch projection folds onto the snapshot's running segment by its start). Dictation
  reminders off unless `PromptSettings.enabled` (new key, so the owner's saved settings start
  off; the snapshot carries `prompts` so the watch's own reminders follow). The watch
  dictates with `TextFieldLink` (system input, as pokit-watch): `WatchModel.saveTextNote`
  keeps a finished, confirmed note (language guessed with `NLLanguageRecognizer`), sent as
  userInfo `LinkKey.notes`, stored by `AppModel.receiveWatchTextNotes`; the audio file path
  stays for older watch builds. The phone keeps its own audio dictation and transcription.
  The "without a note" interval is set with a stepper (`PromptSettings.noteGapSteps`, 20 min
  to 8 h; `Fmt.interval` words it in the phone's language, also in the notification title).
- 2026-12-18, critical: confirming the morning piece of a work entry while its afternoon piece
  still ran (the presumed lunch break cuts the running segment) copied the running piece into
  the overrides with no end and retired the derived original, so nothing could end it: leaving
  the office, Pause and Stop all acted on the hidden derived segment, and the open copy hid
  everything after it (the owner's entry ran 20 h). Now an open override whose id is a piece
  of a derived segment ends where that segment ends (`Timeline(derived:overrides:)`; this also
  repairs the stuck data on the next rebuild), and a manual Stop/Pause ends every open override
  at its time (`Overrides.endRunning`, in `AppModel.receive`). Tests: `RunningPieceTests`.
  The owner confirmed on the iPhone with build 2612180808 the same day: it works again.
- Latest TestFlight upload: build 2612180808, version 0.7.0 (2026-12-18, the stuck running
  entry fix), handed to the external group with `[testflight-handover]` on 2026-12-18 at the
  owner's request; it also carries registered overtime and the reminder interval stepper. Before: build 2612161602, version 0.7.0 (2026-12-16,
  registered overtime; internal only; the first try was cancelled because GitHub found no
  xcode-27 runner, "not acquired by Runner": re-run the failed jobs). Before: build
  2612070844, version 0.7.0 (2026-12-07, the reminder interval stepper, 20 min to 8 h;
  internal only). Before: build 2612070535, version
  0.7.0 (2026-12-07, quick switches,
  optional reminders, watch system dictation), handed to the external group with
  `[testflight-handover]` on 2026-12-07; 0.6.1 stays in the group so the tester can go back
  (TestFlight › Previous Builds). Before: build 2612031134,
  version 0.6.1 (2026-12-03, the notification crash fix), handed to the external group with
  `[testflight-handover]`. Before: build
  2612030716, version 0.6.0 (2026-12-03): the rules form
  saves in place keeping comments (`PolicyPatcher`); before: 2612030555 (rules form),
  2612030356 (text editor), all at the owner's request; 2612030716 is in the external group
  and submitted for TestFlight review (`[testflight-handover]`, 2026-12-03).
- Build 2612030237, version 0.5.1 (2026-12-03, at the owner's
  request a bugfix version: the code of build 2612030218); in the external group and
  submitted for TestFlight review with `[testflight-external]`.
- Build 2612030218 (0.5.0, breaks cut confirmed work, week target without days off;
  internal). Before: build 2612021800 (0.5.0, recording playback fix); in the external
  group and submitted for TestFlight review on 2026-12-02 (the first submission was refused
  with ANOTHER_BUILD_IN_REVIEW while 2612021723 was still in review; the re-run four hours
  later went through).
  Before: build 2612021723 (0.5.0, first-day feedback); handed to the
  external group (1 tester) with `[testflight-handover]` on 2026-12-02 and submitted for
  TestFlight App Review. Before it: build 2612020941 (0.4.6, the first one allowed for external
  testers; Xcode 27.2 / iOS 27.2 SDK). Handed to the external group on 2026-12-02 with
  `[testflight-handover]` (the first tries found the Test Information unsaved, then the
  API's "What to Test" field turned out to be `whatsNew`); state WAITING_FOR_BETA_REVIEW.
  The external group had 0 testers then: the owner adds the tester (or a public link).
  Before: 2611300556 (0.4.5), 2611300515 (0.4.4, the watch fix), 2611290534 (0.4.3); those
  are internal-only for good. An earlier 0.4.4 range calendar was reverted and its upload
  cancelled.
- 0.4.4 (2026-11-30): the watch hung, vanished at launch and always said the phone was away.
  Cause: the first track transfer asks `Store.track(from: .distantPast …)`, which walked every
  day since year 1 (740 000 file lookups, ~6 s and 60 MB even on a server core; watchdog or
  memory kill on the watch), on the main thread from `becameActive`/`record` and in the
  activation callback before it set `phoneReachable`. `trackSentUntil` stays at distantPast
  while no track exists, so it happened on every send. Fixed: long spans list the folder
  (`Store.dayNames`), `WatchLink` sends on its own serial queue, reachability is set first,
  the WatchConnectivity background task ends after 20 s. The owner confirmed on the watch
  (2026-11-30): it opens and connects to the iPhone. If hangs come back, ask for crash logs
  (iPhone: Settings › Privacy & Security › Analytics & Improvements › Analytics Data,
  "WaybookWatch…" or "JetsamEvent…").
- 0.4.5 (2026-11-30): meetings from the iPhone's own calendar. Padding breaks now wrap
  around meetings from either calendar. Tried on the device the same day: the owner's work
  calendars sit in a managed Exchange account ("Volkswagen Group"); EKCalendarChooser lists
  them, but Waybook's own EventKit access doesn't see them (iOS filters managed accounts
  for unmanaged apps under the "managed open in" restriction), so they vanish after
  choosing. Only the iCloud calendars work. The settings screen now names such calendars
  as not readable (next build). The work calendar keeps coming through the PC companion.
- 0.5.0 (2026-12-02), from the first real test day: watch dictations stayed "Wird
  umgewandelt …" (the recognizer was released mid-recognition and the transcriber stuck as
  busy; also it refused to start unless the app was exactly "active"), the Live Activity
  was unwanted on the watch, the lunch break in the canteen wasn't seen (a policy break "you
  worked" appeared instead), and the plant needs several circles. The owner pointed to
  pokit-watch for a dictation approach, but neither pokit-watch (Wristmeter) nor wristcue
  has speech code; offered the watch's system dictation as an alternative. The owner
  confirmed the transcription works in 2612021723; playing a recording stayed silent (the
  note view set the category but never activated the session and swallowed every error):
  `RecordingPlayer` in NotesViews activates `.playback`/`.spokenAudio` and shows a failure.
  Later builds of 0.5.0 keep the version so the external group needn't be reviewed again.
  2026-12-03 (owner's backup): the presumed lunch break was confirmed after the work entry
  had been confirmed, and user segments didn't cut each other, so work and break overlapped
  (8:33 work, +0:33 "not reported"). Now a user break/private segment cuts the user's own
  work/travel in `Timeline(derived:overrides:)`, and `materializeIfPiece` copies the visible
  piece, not the whole override. The Today week line used `weeklyTarget`; now
  `weekTarget(containing:)` (day targets less absence credits, as the month view does).
- 2026-12-02: the owner has an external tester; DEPLOYMENT.md step 6a describes the one-time
  Test Information and external group, `docs/PRIVACY.md` is there for the privacy URL field.
  0.4.6 = the calendar "not readable" list plus the first build allowed for external testing.
- TestFlight works: first upload 2026-11-28, version 0.1.0, build 2611281351 (App Group
  confirmed in the signed watch app and widget). Up to 0.4.3 the builds used the image's
  default Xcode 26.5 (iOS 26.5 SDK), which App Store Connect warns about (iOS 27 SDK
  required from April 2027). The `macos-26` image only has Xcode 26.0–26.6; GitHub ships
  Xcode 27 as its own image (`runs-on: xcode-27`, macOS 27, arm64), which both workflows
  use since 2026-11-29, selecting its newest stable Xcode ("Select the newest Xcode").
  The deployment targets stay iOS/watchOS 26.0.

## Conventions

- Code, comments, README and commit messages in English; `docs/DEPLOYMENT.md` in German.
  Talk to the owner in the language of their last message. UI strings English in code;
  after adding or changing one, add its German text to `tools/translations_de.json` and run
  `python3 tools/make_catalogs.py` (it reports missing translations). Interpolated keys use
  `%@` for strings and `%lld` for integers, as Xcode does.
- Comments explain why, not what.
- Use the system's controls. Where iOS has none (e.g. a date-range picker), say so; don't
  build a home-made one (the owner's wish, 2026-11-29).
- Never commit signing material or Apple ID details.
- A new target needs its bundle ID registered in the developer portal before the TestFlight
  workflow can sign it; tell the owner and add it to `docs/DEPLOYMENT.md`.
- Privacy: no network calls with position data; no Apple geocoding. See SPEC section 3.
