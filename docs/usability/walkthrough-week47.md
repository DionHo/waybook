# Waybook – text prototype, week 47 (16–22 Nov 2026) and month end

You use three things: an Apple Watch, an iPhone, and the "Waybook" helper app on your work
laptop (Windows). Below is everything you see, moment by moment. Square brackets are
buttons. Text in quotes is exactly what appears on screen.

## Setup (done once, last week)
You set up Home and Office as places in the iPhone app, picked a folder on your Synology NAS
in the Files app for backups, and put an NFC sticker on your home desk. A Shortcuts
automation was offered by the app: "When this tag is tapped: toggle home office".

---

## Mon 16 Nov

**M1 – 07:58, you walk into the office.** Nothing pops up. Later you raise your wrist and open
Waybook on the watch:
```
14:20
Today 5:45 · Week 5:45
[● Work · Office      1:40]   (highlighted, timer running)
[  Home office          ]
[  Business trip        ]
[  Dictate              ]
```
(The "1:40" is the time since you came back from lunch.)

**M2 – 12:05–12:50 you leave the building for lunch.** Nothing pops up.

**M3 – 17:12 you leave the office.** The watch taps you:
```
WAYBOOK
"You left the office at 17:12. What did you work on today?"
[Dictate] [Later]
```
If you dictate: a screen with a language switch "[DE] EN", a live waveform, and [Done].

## Tue 17 Nov – business trip to a customer, by car

**M4 – 05:31 you drive off from home.** Nothing pops up.

**M5 – 08:33, arrived at the customer.** iPhone (and watch) notification:
```
WAYBOOK
"Car trip 05:31–08:31 · 142 km · Home → near Wolfsburg. Did you drive?"
[I drove] [Passenger]
```

**M6 – 18:02 you drive home, arrive 21:04.** Same question for the return trip. Then the
watch: "You're home. What did you work on today?" [Dictate] [Later]

**M7 – Wed morning you open the iPhone app.** The "Today" tab is the start screen. The Inbox
tab shows a red "2". Inbox:
```
BUSINESS TRIP DETECTED
Tue 17 Nov · 05:31–21:04
Home → near Wolfsburg · car · 2 × 142 km
[Confirm] [Edit]

NEW PLACE
1 visit · 9:31 h · near Wolfsburg
[Name it] [Ignore]
```
Tapping the trip opens the day view with a switch "Real | Employer | Both". Employer shows:
```
06:00–08:31  Travel · driving        2:31
08:31–12:15  Work · customer         3:44
12:15–12:45  Break                   0:30
12:45–13:32  Work · customer         0:47
13:32–18:02  Break (policy)          4:30
18:02–21:00  Travel · driving        2:58
Employer 10:00 h   of 15:03 h real
Separate balance +5:03 h
```
Real shows the actual times (05:31 start, 21:04 end, no 4:30 break).

## Wed 18 Nov – you forgot your iPhone at home

**M8 – 07:58 office, phone at home.** The watch works as usual. Its list shows a small line
"Phone not nearby · recording on watch".

**M9 – 17:12 you leave; prompt to dictate as on Monday.**

**M10 – 17:45–18:20 at home you answer a few mails on the work laptop.** The laptop app
counts this. Nothing on the phone.

## Thu 19 Nov

**M11 – 11:02, three hours into a long stretch at the office.** Watch:
```
WAYBOOK
"3 h of work without a note. What are you on?"
[Dictate] [Later]
```

## Fri 20 Nov – home office

**M12 – 07:52 you tap the NFC sticker with the iPhone.** Banner: "Home office started 07:52".

**M13 – on the work laptop, 09:30.** No calendar entry since 09:00. Small window in the corner:
```
Waybook                                   now
"Active for 30 min with no calendar entry. What are you working on?"
[ Type or pick… ]
(Prüfstand-Auswertung) (Angebot Lieferant) (Same as before)
[Later] [Save]
```
It closes by itself after 2 minutes if ignored.

**M14 – 14:50 you tap the sticker again.** Banner: "Home office stopped · 6:28 h today".

## Sat 21 Nov

**M15 – you spend 1 h on email on the work laptop.** (Nothing appears on the phone yet.)

## Sun 22 Nov – weekly review

**M16 – Notification: "Week 47 is ready for review."** Month tab → Week 47:
```
Mon 16   8:12            confirmed
Tue 17   15:03 → 10:00   trip · 2 open
Wed 18   7:40            1 open
Thu 19   7:55            confirmed
Fri 20   6:28            home office
Real 45:18 · employer 40:15 · target 35:00
Separate balance +5:03
PROPOSAL: Fri 20 Nov – report 7:00 h instead of 6:28 h (+0:32 from the separate balance)
[Accept] [Refuse]
[Confirm week]
```
"open" items are things the app detected but you haven't confirmed (e.g. the trip, a break).

## Mon 30 Nov – month end

**M17 – iPhone: Settings → Export work log → November.** Share sheet → you email it to your
work address.

**M18 – Work laptop, Waybook app → Import.** It shows each day with three lanes "Phone",
"PC", "Result". Wed 18 is flagged:
```
17:45–18:20 · PC active at home after you left the office. Count it as home office?
[Ignore] [Count as work]
```
Sat 21 is flagged: "Saturday · 1:05 h PC activity. [Report as is] [Move to separate balance] [Leave out]"

**M19 – Calendar.** The laptop app: "1. Copy this prompt into Microsoft 365 Copilot: 'List
all my calendar events from 01.11.2026 to 30.11.2026 as CSV with the columns start, end,
subject, location. Output only the CSV.' [Copy prompt]  2. Paste Copilot's answer: [ … ]"
→ "41 events matched to 26 work periods".

**M20 – Labels.** [Suggest labels] (uses GitHub Copilot through a VS Code extension) →
"Suggested: Prüfstand (14 h), Lieferant Angebot (9 h), Projekt-Meetings (11 h), unassigned
(6 h). [Accept all] [Review]"

**M21 – Map.** A month map with pins; two grey "?" pins: "Unnamed place · near Peine · 3 visits
· 6:10 h [Work site] [Customer] [Private]".

**M22 – Send corrections back.** [Export to iPhone] → choose "QR codes": the laptop shows 3 QR
codes one after another; on the iPhone: Settings → Import corrections → camera → "Imported:
2 changes, 4 labels".

**M23 – 1 Dec, 07:00.** iPhone notification: "November reports are ready. [Share employer
report]" → share sheet with "2026-11-employer.pdf". The real report is in the NAS folder.
