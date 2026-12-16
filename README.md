# Waybook

Records work time, business trips and whereabouts on the iPhone and the Apple Watch,
without any cloud service. Built for one person's needs: real hours stay on record, and an
employer version is fitted to the company policy by configurable rules.

<p>
  <img src="docs/screenshots/phone-1-today.png" width="200" alt="Today: totals, running entry, timeline">
  <img src="docs/screenshots/phone-2-inbox.png" width="200" alt="Inbox: detected trip, driver question, new place">
  <img src="docs/screenshots/phone-4-trip-day.png" width="200" alt="A detected business trip with its route">
  <img src="docs/screenshots/phone-8-trip-employer.png" width="200" alt="The same trip day in the employer version">
  <img src="docs/screenshots/watch-1-list.png" width="150" alt="Watch: totals and actions">
</p>

<sub>Screenshots are rendered by CI in the simulators, in the app's demo mode.</sub>

## What works (milestone 1)

- **Automatic office time**: arriving at and leaving your workplaces starts and stops work
  (geofences; positions stay on the phone).
- **Manual actions** on phone and watch: work at a place, home office, business trip with
  travel/work legs, pause/resume, stop. Shortcuts actions, e.g. an NFC tag on the desk
  that toggles home office.
- **Watch without the phone**: the watch keeps its own journal and sends it when the phone
  is back. Smart Stack widget with Start/Stop and Dictate; complications with today's hours.
- **Dictation** on the phone (German or English per note, transcribed on the iPhone only)
  and with the watch's own text input. Optional reminders when work ends and after 3 h
  without a note, with limits so they don't nag.
- **Review and correct**: detected entries are shown dashed; confirm, edit, split, merge,
  delete, add; confirm a whole week at once.
- **Backup** to a folder of your choice (e.g. Synology Drive) and a plain-text **work log**
  (`docs/LOG-FORMAT.md`) for the PC companion, with corrections imported back.

## Milestone 2a

- **Business trips detected** beyond a set distance from home and work sites; detailed GPS
  only during the trip. Each leg gets a transport guess (car, train, plane, bike, walk) from
  speed, stops and offline OpenStreetMap railway data, all on the phone.
- **"Did you drive?"** after car legs (it decides 10 h vs. 14 h later); train and plane
  count as passenger.
- **New places** proposed from repeated stays, a places map, maps of each day's route.
- **Home office**: morning question when still at home on a workday, reminders when it
  is still running after leaving home or at 20:00.
- **Live Activity** while working; optional coarse watch track while the iPhone is away.

## Milestone 2b

- **Employer version** of every day, next to the real one: clipped to 06:00–22:00, capped
  at 10 h (14 h on trips without driving), minimum breaks, the excess shown as
  "Break (policy) · you worked" and movable. Rules come from `policy.yaml` in the backup
  folder (validated, problems shown by line); German public holidays offline.
- **Two balances**: overtime against the 35 h week, and the separate balance of hours not
  reported yet (goal 0), with draw-down proposals on home-office days. Hours of a day can
  be moved out of the overtime balance to registered overtime (e.g. paid overtime).
- **Decisions**: weekend and holiday work (report, move to the separate balance, leave
  out; can be remembered), vacation, sick days, overtime off, special leave.
- **Reports** as PDF and CSV, real and employer, for any range; last month's created on
  the 1st and saved to the backup folder.

## Milestone 3

- **PC companion** (Windows `.exe`, Ubuntu AppImage): activity tracking, the 30-minute
  prompt, phone log import and merge, calendar (Copilot, files, classic Outlook), map review,
  exchange over Wi-Fi or QR codes, label suggestions through GitHub Copilot in VS Code.

- **Meetings from the iPhone's calendar** (0.4.5): if the work calendar is in Apple
  Calendar, past meetings become descriptions on the phone itself, and policy breaks wrap
  around them, without going through the PC.

## Milestone 4

- **Holiday mode** on the iPhone or the watch: a detailed (or battery-saving) GPS track, no
  business-trip detection, no home-office question; dictations and typed entries become
  the diary and stay out of the work log and reports. Workdays can be marked as vacation.
- **Diary** per day: stops named from your places or the offline town list, the route,
  notes, the day's photos and videos (each can be left out).
- **Presentation**: a folder with `index.html` that opens in any browser offline, built on
  the iPhone: a scrolling story per day and a fullscreen slideshow for the TV with the route
  animated from stop to stop. Maps are MapKit images, photos 2048 px, videos 1080p. Shared
  as a zip or copied to `Waybook/holidays/` on the NAS.

- **Time off** planned ahead (vacation and the other absence kinds, as date ranges). On days
  off and during holidays the route is recorded only while you are far from home, and
  **trips away** can be made a holiday afterwards.

- **Photos on the NAS**, read as files over WebDAV, join the Photos library: choose folders
  per holiday, and their pictures and videos from the holiday's days go into the
  presentation.

See `docs/SPEC.md`.

## Building

No Mac needed: GitHub Actions builds and tests everything (`.github/workflows/build.yml`)
and ships to TestFlight on request (`testflight.yml`, setup in `docs/DEPLOYMENT.md`, German).
The logic lives in `WaybookKit`, a Swift package that tests on Linux:

```bash
swift test --package-path WaybookKit
```
