# Work log format (v1)

The work log carries the timeline from the iPhone to the PC companion and the corrections
back. It is a UTF-8 text file you can read, and edit by hand if you must. Implementations:
`WaybookKit/Sources/WaybookKit/WorkLog.swift` (phone) and
`companion/src-tauri/src/worklog.rs` (PC). Both must parse every `fixtures/worklog/*.log` to
the `.json` next to it; add a fixture for every change to the format.

## Example

```
# waybook log v1
# exported 2026-11-28T18:02:00+01:00 by phone
# range 2026-11-16 2026-11-22
# timezone Europe/Berlin

place cust-wob "Customer Wolfsburg" customer 52.42310,10.78650 r200
place home "Home" home
place office "Office" work-site 52.37590,9.73200 r150

trip 2026-11-17 05:31-21:04 confirmed #t3f2a91c04b1e
2026-11-17 05:31-08:31 travel transport=car driver confirmed #s3f2a91c04b1e
2026-11-17 08:31-12:15 work at=cust-wob confirmed #s88d0e2b7c113
2026-11-17 10:12 note de "Vormittags Prüfstand-Auswertung" #n0c1d2e3f4a5b
2026-11-17 12:15-12:45 break at=cust-wob confirmed #s1a2b3c4d5e6f
2026-11-18 23:30-01:15+1 work at=office detected #s77aa00bb11cc
2026-11-19 08:05-? work at=office detected #s99ee88dd77cc
```

## Lines

| Line | Meaning |
|---|---|
| `# …` | Header or comment. Headers: `waybook log v<N>`, `exported <ISO time> by <device>`, `range <first day> <last day>`, `timezone <IANA id>`. All times in the file are wall-clock times in that time zone. |
| `place <id> "<name>" <kind> [<lat>,<lon> r<radius m>]` | A place. Kinds: `home`, `work-site`, `customer`, `private`. Coordinates only for workplaces on the work-PC export: the place's first circle (further circles stay on the phone, and a moved place keeps them). |
| `trip <span> <state> #<id>` | A business trip. |
| `<span> <kind> [attributes] [state] #<id>` | A segment. Kinds: `work`, `travel`, `break`, `private`. |
| `<date> <HH:MM> note <lang> "<text>" #<id>` | A transcribed note (`de` or `en`). |
| `x <any line with #id>` | Deletes that entry. |

**Span**: `<date> <HH:MM>-<HH:MM>`, e.g. `2026-11-17 08:31-12:15`. An end on a later day
gets `+<days>` (`23:30-01:15+1`); a segment still running ends in `?` (`08:05-?`).

**Attributes**: `at=<place id>`, `transport=car|train|plane|bus|bike|walk|other`, `driver`
or `passenger` (car legs), `label="<text>"`, `source=pc|import` (lines that came from
outside the phone).

**State**: `detected` (found by rules, not yet checked), `confirmed`, `edited`.

**Quotes**: text in double quotes; `\"`, `\\` and `\n` inside.

## Round trip rules

- `#id` ties a line to an entry on the phone. A line without an id is new.
- Ids starting with `pc` are made by the PC companion for entries it adds (`pc` + 10 hex
  characters). The phone keeps them, so importing the same file twice doesn't add the entry
  twice, and the phone's next log carries them back.
- In a file from the PC, `# exported` is the time of the phone log the corrections are based
  on (the phone compares it with its own later changes), and `by pc`.
- Times have minute precision; a time whose minute is unchanged keeps the phone's seconds.
- An entry missing from the file is left alone. Only `x` deletes.
- If the phone changed an entry after the export time, the import shows both versions and
  asks which one wins.
- Running segments can't be changed from the file (stop them on the phone first).
- Lines the parser can't read are listed with their line number and skipped; everything
  else is still imported.
- The export for the work PC leaves out private places and writes private segments as
  plain `private`, without place or label.
