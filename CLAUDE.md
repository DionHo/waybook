# waybook

iOS + watchOS app that records work time, business trips and whereabouts without any cloud
service, plus a PC companion (later) and offline holiday presentations (later). The owner
has a Windows PC, an Ubuntu work PC, an iPhone 17 Pro and an Apple Watch SE 3, and **no
Mac**. The scope and every decision so far are in `docs/SPEC.md`; read it before changing
behaviour.

## Where things are

- `WaybookKit/` – Swift package without Apple frameworks: model, raw events, timeline
  builder, store, watch status projection, work-log text format. Tested on Linux.
- `WaybookPhone/` – the iPhone app (main app: review, editing, detection, transcription,
  exports).
- `WaybookWatch/` – the watch app (quick actions, totals, dictation, own journal when the
  phone is away).
- `WaybookWatchWidgets/` – Smart Stack widget and complications.
- `WatchShared/` – sources compiled into both watch targets (App Group access, intents).
- `project.yml` – XcodeGen definition. `.xcodeproj`, `Info.plist` and `.entitlements` files
  are generated.
- `tools/make_icons.py` – draws the app icons.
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
  keeps the watch targets' App Group entitlement. Start a run only when the owner asks.

A compile error costs a full CI round trip (~10 min): keep changes small, stay with APIs
that exist on iOS 26 / watchOS 26, read the surrounding code before editing. Swift
language mode 5 in the app targets.

## Conventions

- Code, comments, README and commit messages in English; `docs/DEPLOYMENT.md` in German.
  Talk to the owner in the language of their last message. UI strings English in code,
  German in `Localizable.xcstrings`.
- Comments explain why, not what.
- Never commit signing material or Apple ID details.
- A new target needs its bundle ID registered in the developer portal before the TestFlight
  workflow can sign it; tell the owner and add it to `docs/DEPLOYMENT.md`.
- Privacy: no network calls with position data; no Apple geocoding. See SPEC section 3.
