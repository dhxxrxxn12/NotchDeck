# NotchDeck

A native macOS "Dynamic Island" for the MacBook notch — Swift 5.9+, SwiftUI +
AppKit, macOS 14+. Menu-bar-only app with a notch-merging panel (collapsed /
live / expanded states, spring morph, hover + swipe pages), Liquid Glass UI,
and tabs for Now Playing, Shelf, Timer, System Stats, Calendar, Color Picker,
and Clipboard history — plus a lock-screen-style Now Playing overlay with
lyrics and an optional interactive desktop wallpaper.

## Download

Grab the signed app from the [v0.1.0 release](../../releases/tag/v0.1.0)
(`NotchDeck-0.1.0.dmg` or `.zip`, checksums in `SHA256SUMS.txt`), drag it to
Applications, and launch it. First-run prompts for Calendar/Automation appear
lazily, only when you use those features. To build from source instead, see
[Build & run](#build--run) below.

## Screenshots

| Home (Now Playing) | System Stats |
|---|---|
| ![Home](docs/screenshots/home.jpg) | ![Stats](docs/screenshots/stats.jpg) |

| Timer | Shelf |
|---|---|
| ![Timer](docs/screenshots/timer.jpg) | ![Shelf](docs/screenshots/shelf.jpg) |

| Calendar | Color Picker |
|---|---|
| ![Calendar](docs/screenshots/calendar.jpg) | ![Color](docs/screenshots/color.jpg) |

| Clipboard | Now Playing overlay |
|---|---|
| ![Clipboard](docs/screenshots/clipboard.jpg) | ![Overlay](docs/screenshots/overlay.jpg) |

| Interactive wallpaper |
|---|
| ![Interactive wallpaper](docs/screenshots/wallpaper.jpg) |

## File tree

```
NotchDeck/
├── Package.swift                 (SwiftPM manifest — also the Xcode project)
├── NotchDeck-Info.plist          (LSUIElement, usage descriptions)
├── README.md
├── Sources/
│   ├── NotchDeckCore/            (library: testable, no AppKit windows)
│   │   ├── NotchGeometry.swift   (sizes / frames / shape params per state)
│   │   ├── NotchShape.swift      (animatable SwiftUI notch Shape)
│   │   ├── NotchViewModel.swift  (@Observable state machine)
│   │   └── Phase1Tab.swift       (placeholder tab definitions)
│   └── NotchDeck/                (executable)
│       ├── main.swift            (pure AppKit bootstrap)
│       ├── NotchDeckApp.swift    (explains why there is no SwiftUI App scene)
│       ├── AppDelegate.swift     (status item, settings window, menus)
│       ├── PanelController.swift (NSPanel ownership, notch detection,
│       │                          frame sync, global/local hover monitors)
│       ├── NotchPanel.swift      (borderless non-activating NSPanel)
│       ├── NotchView.swift       (island SwiftUI: live pill, expanded tabs)
│       └── SettingsWindow.swift  (settings window + form)
└── Tests/
    └── NotchDeckTests/           (geometry + state-machine unit tests)
```

## Build & run

Requirements: macOS 14+, Swift 5.9+ toolchain.

```sh
cd NotchDeck
swift build          # debug binary in .build/debug/NotchDeck
swift run            # build + launch
```

In Xcode: **File → Open…** and select `Package.swift` — SwiftPM packages are
Xcode's native project format, so no separate `.xcodeproj` is needed. Run with
⌘R (scheme `NotchDeck`). For a distributable build, add an app target/scheme
signing identity there; `NotchDeck-Info.plist` carries `LSUIElement` (no Dock
icon) and the usage-description strings. Notarization: archive, then
`xcrun notarytool submit` + stapling — note the Apple Events (`NSAppleScript`)
and Calendars entitlements/exceptions arrive with the Home/Calendar phases,
and `SMAppService` launch-at-login needs a real signed bundle (it no-ops
gracefully in the bare SwiftPM binary).

> **CLT build note:** this machine has Command Line Tools only (no full
> Xcode). The CLT SwiftUI macro plugin is missing there, so the code avoids
> `@State` (manual `State` backing storage / view-model-held UI state) —
> everything compiles identically under full Xcode, where `@State` would
> also be fine. `XCTest` likewise ships only with Xcode: `swift test` works
> there; under CLT the test target is skipped by `swift build`.

## Phase 1 features

- Menu-bar-only app (accessory policy) with a status item: left-click toggles
  the panel, right-click opens a menu (Toggle Panel, Preview Live Activity,
  Settings…, Quit).
- Borderless, transparent, non-activating `NSPanel` at `.statusBar` level,
  `canJoinAllSpaces + fullScreenAuxiliary + stationary`, pinned top-center.
- Notch detection via `NSScreen.safeAreaInsets` + `auxiliaryTopLeft/RightArea`;
  notch-less/external displays get a simulated 190×32 black pill.
- Three states with a 0.35s AppKit frame animation synced to a SwiftUI spring
  (response 0.4, damping 0.8) morphing the custom `NotchShape` (animatable
  top inset / scoop fillet / bottom radius):
  collapsed = exact notch size and invisible against the bezel;
  live = notch + 176pt of wings (placeholder art left, audio-bars right);
  expanded = 640×180 black panel with concave top scoops, 24pt bottom
  corners, soft shadow.
- Hover to expand (global/local mouse monitors are used instead of SwiftUI
  `onHover`, which is unreliable in non-activating menu-bar panels), with the
  configurable hover delay; collapse on mouse-leave; click toggles; expand
  fires a subtle haptic. Reduce Motion disables the spring.
- Settings window with working controls wired to the panel: launch at login
  (SMAppService), display selection (built-in / mouse / primary), hover delay,
  haptics, show/hide status icon.
- Display-change, sleep, and wake handling in PanelController.

## Phase 2 — Home (Now Playing + next event)

- `MediaProvider` protocol (NotchDeckCore) with Apple Music and Spotify
  implementations in `Services/MediaProviders.swift`, driven by AppleScript.
  State arrives primarily via distributed notifications
  (`com.apple.Music.playerInfo`, `com.spotify.client.PlaybackStateChanged`),
  parsed by pure, unit-tested parsers in `MediaModels.swift`. The private
  MediaRemote framework is intentionally not used.
- Automation permission is requested **lazily**: the first AppleScript fetch
  against a running player triggers the system prompt. A denial (-1743)
  shows an inline message in Home with an "Open Settings" shortcut, and that
  provider is not retried in a loop.
- Album art (12pt rounded) with a shadow tinted by the art's dominant color,
  placeholder fallback; scrubbable progress with elapsed + remaining;
  prev/play-pause/next; audio-bars visualizer that animates only while
  playing and freezes for Reduce Motion.
- Live pill while collapsed: album art left of the notch, visualizer right
  (`hasLiveActivity` priority arrives with a later phase; music drives it now).
- Next-event strip via EventKit (`CalendarService`): access is requested only
  from the strip's button, denial degrades inline.
- Polling: 1s position polls (full fetch every 5s) run **only** while music
  is playing or the panel is expanded; otherwise the task is cancelled.
- Debug aid: run with `NOTCHDECK_DEMO_TRACK=1` to seed a fake playing track.

## Phase 3 — Timer + signed bundle

- `./script/build-app.sh` builds a release binary, assembles `NotchDeck.app`
  (Info.plist with `LSUIElement` + usage strings), and ad-hoc signs it with
  `NotchDeck.entitlements` (hardened runtime). Ad-hoc signing is for dev;
  replace `-` with a Developer ID identity + notarization for distribution.
  The bundle identity (`com.dharunm.notchdeck`) is what Calendar/Automation
  TCC permissions attach to — the bare SwiftPM binary's prompts do not
  persist reliably.
- `TimerManager` (NotchDeckCore) is a pure, clock-injected state machine
  (idle/running/paused/finished): deadline-based (`endDate`), so sleep/wake
  and UI hiding cannot drift it. Steppers clamp to 0–99h/0–59m/0–59s and
  Start is disabled at 00:00:00 (Start becomes Pause/Resume while running).
- Presets (Focus 25m, Break 5m, Deep Work 50m seeded) with coloured dots:
  tap to load (auto-start is a setting), add/edit/delete, reorder (↑/↓ —
  macOS SwiftUI has no EditButton/editMode), persisted.
- Live pill while running/paused: progress ring + countdown (seconds shown
  per the setting), outranking music. On finish: bundled-system chime at the
  configured volume, `UNUserNotification` (authorized lazily on first start;
  tapping it expands to the Timer tab), haptic, and a 5s "Timer done" pill
  pulse. A running timer persists its end date across restarts; an expired
  one restores as finished without firing the finish effects.
- Settings → Timer: sound on/off, finish sound, volume, auto-start presets,
  show-seconds-in-pill.
- Debug aid: `NOTCHDECK_DEMO_TIMER=<seconds>` starts a timer at launch.

## Signing (stable identity so TCC permissions persist)

`script/build-app.sh` picks a signing identity in this order:
`$NOTCHDECK_SIGN_IDENTITY` → a **Developer ID Application** identity if one
is in your keychain → the self-signed **"NotchDeck Dev Signing"** certificate
(created for this project). Signing always uses the hardened runtime +
`NotchDeck.entitlements`; `--timestamp` is added only for Developer ID.

To (re)create the self-signed identity on a new Mac:

```sh
openssl req -x509 -newkey rsa:2048 -keyout key.pem -out cert.pem -days 3650 -nodes \
  -subj "/CN=NotchDeck Dev Signing/O=NotchDeck Dev/C=US" \
  -addext "keyUsage=digitalSignature" -addext "extendedKeyUsage=codeSigning"
openssl pkcs12 -export -legacy -inkey key.pem -in cert.pem \
  -name "NotchDeck Dev Signing" -passout pass:<choose-a-password> -out identity.p12
security import identity.p12 -k ~/Library/Keychains/login.keychain-db \
  -P <your-password> -T /usr/bin/codesign -A
security add-trusted-cert -d -r trustRoot \
  -k ~/Library/Keychains/login.keychain-db cert.pem
security find-identity -v -p codesigning   # should list it as valid
```

Because the bundle id + signing identity are now stable across rebuilds,
Calendar/Automation TCC grants persist instead of re-prompting every build.
For distribution, replace with a Developer ID identity and notarize
(`xcrun notarytool submit` + stapling) — the script picks it up automatically.

## Phase 4 — Shelf (file tray)

- Drag-in detection does **not** rely on view drop targets alone: a global
  leftMouseDown/Dragged/Up monitor (active only while the button is down and
  the cursor nears the notch) checks `NSPasteboard(name: .drag)` types and
  auto-expands to the Shelf tab; the panel's content view is also a real
  `NSDraggingDestination` (file URLs, promised files, URLs, strings, images).
  Leaving/cancelling collapses again.
- Files/folders already on disk are kept by **reference** (security-scoped
  bookmark; stale/missing originals show greyed-out with a remove button).
  Promised files (`NSFilePromiseReceiver`, received into Application Support
  with progress status) and in-memory images are **copied** (streamed
  `copyItem`, never loaded whole into memory) and count toward the storage
  cap (default 2 GB, configurable). Text/links are virtual items.
  The index persists as JSON (`shelf-index.json`) and restores on launch.
  Dotfiles are skipped; duplicates are filtered by stable dedup keys.
- Grid UI: QuickLook thumbnails (`QLThumbnailGenerator`, generic-icon
  fallback), middle-truncated names, hover-× remove, click/Cmd/Shift
  multi-select, count badge on the Shelf tab, dashed empty-state drop zone.
- Drag out via a real AppKit `NSDraggingSource` per tile (file URLs via
  `NSDraggingItem`, multi-selection supported); "remove after drag out" is
  a setting honored on successful drop. Actions: AirDrop, Copy, Reveal,
  Open, Quick Look (space), Clear All (confirm). Shelf contents never leave
  this Mac.
- Settings → Shelf: auto-expand on drag, remove-after-drag-out, max copied
  storage, auto-clear older than N days (off by default), Clear All.

## Bugfix pass + Liquid Glass + Phase 5 — Stats

- **Panel animation (single clock):** the window jumps to its final frame
  instantly on expand/grow and SwiftUI morphs the shape/content inside it;
  on shrink the morph completes first (≈0.38s) and only then does the window
  shrink. `NotchShape` draws at an explicit size with a flat top edge
  overdrawn 2pt above the screen top (no AA seam/sliver), scoop fillets only
  at the top corners, and no window shadow anywhere (SwiftUI shadows the
  shape only when expanded). Content fades/scales out in the first ~40% of
  collapse and in during the last ~60% of expand. Hover is edge-triggered
  (AppKit global/local monitors with hysteresis) — SwiftUI `onHover` was
  removed after it caused an expand/collapse flicker loop. The visualizer
  is flat/dim when nothing is playing, and the Automation-denied message is
  a single full-width row under the player.
- **Liquid Glass:** the black shell stays pure black; glass floats *inside*
  it — morphing selected-tab capsule (`glassEffectID` + shared namespace,
  inside a `GlassEffectContainer` on macOS 26+), play button, Timer
  start/preset chips, event card, shelf tiles, stat cards. macOS 26+ uses
  real `glassEffect`/`glassProminent`; macOS 14–15 falls back to
  ultraThinMaterial + specular stroke; Reduce Transparency or the
  Settings → Appearance toggle swaps in solid fills with visible borders.
  Label contrast on tinted capsules is chosen by WCAG relative luminance.
- **Stats:** `StatsSampler` protocol (IOKit/host/getifaddrs in the app
  target, fakeable in tests) feeding `StatsManager` with 60-sample ring
  buffers. CPU tick deltas (+per-core), memory used/app/wired/compressed
  with pressure level, GPU via IOKit `Device Utilization %`, network
  bytes/s via `getifaddrs` 32-bit counter deltas (loopback skipped,
  wraparound handled), disk via URLResourceValues. Unreadable metrics show
  `n/a`. Sampling (1/2/5s) runs only while expanded on the Stats tab.
  Settings → Stats picks cards, interval, bits/bytes, interface filter.

## Now Playing overlay + lyrics (from the reference video)

- Full-screen overlay at screen-saver level (status menu → *Now Playing
  Overlay*, or automatically while the screen saver runs): giant clock/date,
  blurred-artwork ambient backdrop, huge artwork or the current lyric line
  with the next line as a chip, and a floating glass player card
  (scrubber, elapsed/remaining, controls, favorite, AirPlay glyph).
  Ordinary apps cannot draw into the secure lock-screen session itself;
  this covers the screen-saver/display-sleep experience like the
  reference apps do. `NOTCHDECK_DEMO_OVERLAY=1` forces it for testing.
- Lyrics come from Apple Music's AppleScript `lyrics` property (Spotify
  exposes no lyrics API). AppleScript provides no per-line timestamps, so
  the current line is estimated proportionally by elapsed/duration.
- Home gained the video's heart (favorite, Apple Music) and AirPlay
  (opens Sound settings) buttons beside the transport controls.
- **Feasibility (checked in the macOS 27 SDK):** there is no lock-screen
  widget API for macOS apps (WidgetKit has no accessory/lock-screen families
  on macOS, and the secure lock-screen session excludes ordinary apps).
  The legitimate paths are a ScreenSaver bundle (`ScreenSaverView`) — our
  saver-level overlay covers that moment — and a desktop-level window.
  The latter is implemented as the optional interactive wallpaper
  (Settings → Appearance, off by default): particles + lyric-word
  constellation at `CGWindowLevelForKey(.desktopIconWindow) - 1`,
  click-through, 30fps, paused on display sleep.

## Known limitations (by phase design)

- Tab contents are placeholders; Home (Now Playing), Shelf, Timer, Stats,
  Calendar, Color Picker, Clipboard, full Settings, and prioritised Live
  Activities land in subsequent phases, in that order.
- No global hotkey yet (KeyboardShortcuts package arrives with Shortcuts).
- `swift test` requires full Xcode (XCTest unavailable under CLT).

## Next phases

Home (MediaProvider protocol: Music/Spotify via distributed notifications +
AppleScript, pluggable for restricted MediaRemote) → Timer → Shelf
(QuickLook thumbnails, security-scoped bookmarks) → Stats (host/vm stats,
IOKit) → Calendar (EventKit) → Color Picker (NSColorSampler) → Clipboard
(changeCount polling, Concealed/Transient exclusion) → Settings (full
sidebar) → Live Activities priority (recording > timer > music).
