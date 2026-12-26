# OpenSwissknife

Menu bar app for macOS 14+ (Swift 6, SwiftUI inside AppKit panels). It combines a drop field for dragged files (OpenShelf-style tools), a clipboard history popup (Clipbara-style), and a notch with today's calendar, reminders and a Pomodoro timer (boring.notch-style). Open source under GPL-3.0, without an Apple Developer account.

- **Spec:** `../FEATURES.md`, one level above the repo and not part of it. Read it before adding or changing features. Some ideas were deliberately dropped: iCloud sync, auto-paste, HUD replacement, auto-scheduling.
- **Design:** Figma file `O2EHE0StYfZM5x6HUfHpTA` (Section `1:2`), with screens for Light and Dark mode.

## Build and run

Xcode is **not** installed. Only the Command Line Tools are, so everything goes through SwiftPM.

```bash
make run       # debug build, starts in the terminal
make install   # release build → sign → /Applications, restarts the app
make cert      # once per machine: self-signed signing identity
```

- Build products go to `~/Library/Caches/OpenSwissknife/build` (`--scratch-path`). The repo lives in a SynologyDrive folder, so never put `.build/` or other large artifacts inside it.
- Quick compile check:
  ```bash
  swift build --scratch-path "$HOME/Library/Caches/OpenSwissknife/build"
  ```
- There's no test target yet. To verify, build, run `make install`, and read the debug log (see below).

## Layout

```
Sources/OpenSwissknife/
  App/        Main (entry, .accessory), AppDelegate (slim status menu, hotkeys, timebox ↔ Pomodoro wiring),
              Settings (@Observable, UserDefaults, login item, FieldKey, disabled drop-field tools, shortcuts,
              notch close delay, AppInfo with repo URL + ready-to-go AI prompt),
              SettingsView (settings window with four tabs – General: login, tour, accent, "Make it yours"
              PromptBox, about · Notch: shortcut, close delay, permissions, timeboxes, Pomodoro · Clipboard:
              shortcuts, exceptions · Drop field: key, FieldLayoutEditor, AdvancedEditor, exceptions),
              HotKey (Carbon, Shortcut, KeyboardLayout lookup)
  Onboarding/ IntroEffects (IntroPhase/IntroLayout, IntroStage tiles + wordmark, AuroraBackground, StaggerText,
              .rise, DimWindow), OnboardingView (7 pages), OnboardingController (intro sequence + haptics,
              replayIntro, FirstSteps tracking)
  Shared/     Theme (colours, Accent, spacing/radii, GlassBackground, Format), Components (Tile, SwitchRow, pill buttons,
              Haptics, GlassWindow, ToolIcon/ToolGlyph, .hoverLift/HoverTracker, PermissionRow,
              PomodoroSettingsView), Toast (result capsule + Outcome), Log (os.Logger)
  Calendar/   CalendarService (EventKit → AgendaItem/TodoItem, all-day events, TimeboxState + actions), PomodoroTimer
  Notch/      NotchController (states, pages, window vs. fixed canvas, hover/click/swipe), NotchView
              (NotchMetrics, NotchShape, focus page + overview tiles), ReminderListPicker
  Clipboard/  ClipboardStore + ShelfStore + Thumbnails, ClipboardArchive (history and shelf on disk),
              ClipboardPanelController (keyboard), ClipboardView, StackFolder
  DropField/  DropActions (FileKind, DraggedFiles, MainAction, ToolGroup/DropTool catalogue, OutputFormat,
              FieldItem/FieldContent), DropFieldController (drag detection, panel, hit testing, expansion),
              DropFieldView (FieldLayout geometry, feathered glass, tiles), ToolRunner (dispatch, background
              runs, DocumentPrinter), Processing (ImageIO/Vision/PDFKit/AVFoundation/CLI work, OutputPath),
              ToolWindows (choice, colour, metadata, image editor)
Resources/Info.plist   __VERSION__ is replaced by build-app.sh
scripts/               build-app.sh, create-signing-cert.sh, install.sh, ci-import-cert.sh
.github/workflows/     release.yml (tag v* → universal build → GitHub release)
```

## Hard rules

### Energy

Energy use is a core goal. Don't add timers that tick.
- **Calendar:** reload only on `EKEventStoreChanged`, `NSCalendarDayChanged` and when the user opens the notch. Timeboxes: one scheduled wake-up for the next block start, last stretch or end (`updateTimebox`), never a tick.
- **Pomodoro:** one timer per phase end, never a per-second tick. The UI counts down via `TimelineView`, and only while it's visible.
- **Clipboard:** polling `changeCount` (0.5 s, tolerance 0.25) is the single allowed poll.
- **Drop field:** checks the modifier keys only while the mouse button is down in a drag.
- **Notch:** the global scroll monitor exists only while the notch is hovered or open.
- **Animations** run only while visible. The onboarding's `AuroraBackground` runs at max. 20 fps and pauses when its window is inactive or "Reduce motion" is on.

### Permissions

The app asks only for Calendar and Reminders. Don't add anything that needs Accessibility, Input Monitoring or Screen Recording.
- Global monitors are fine for mouse events only.
- The hotkey uses Carbon `RegisterEventHotKey`. It registers a **key code**, i.e. a physical key, so the code for "Y" is looked up in the current layout (`KeyboardLayout.keyCode(for:)`; on QWERTZ it's the key US keyboards call Z) and re-registered when the input source changes. Never hard-code `kVK_ANSI_*` for letters: on a German keyboard that silently grabbed ⌘⇧Z (Redo).
- Enter only copies to the clipboard. There's no simulated ⌘V.

### First launch and onboarding

- On first launch (`Settings.onboardingDone == false`), **no system dialog appears on its own**. `CalendarService.start(prompt: false)` only reads the status, and the onboarding asks for access with context.
- **Intro** (Arc-style mechanics, the app's own motif), about 6 s, all inside the onboarding window:
  1. `DimWindow` darkens the desktop (click-through, menu bar stays free). The window has no chrome yet.
  2. `folded`: a small stack of the three tool tiles fades in. No pulsing.
  3. `fanned`: they swing out around a pivot below the stack, like a pocket knife.
  4. `row` → `snapped`: they line up and snap into one block (outer corners 26, inner corners 10). The glass shows in the gaps.
  5. `wordmark`: "OpenSwissknife" + tagline, white (it sits on the dimmed desktop).
  6. `revealed`: the glass grows from the block to the window, and the tiles fly into the welcome cards' icons via `matchedGeometryEffect` (namespace in the environment, `introMatch`). Chrome comes back, the dim fades, the window drops to `.normal`.
- **Geometry:** `IntroLayout` holds fixed positions, so tiles, glass and mask agree. Tiles are positioned by `HStack` spacing (layout), never by `.offset`, otherwise the matched geometry starts from the wrong place. The glass is *sized*, not masked; only pure SwiftUI content is masked.
- **Headline:** the letter-by-letter `StaggerText` only runs for the welcome headline right after the intro (`OnboardingModel.staggerHeadline`). Everything else fades in with `.rise` (a plain opacity fade, no movement), and pages cross-fade.
- **Haptics:** soft on appear, tap on unfold, thud on snap, soft on wordmark and reveal.
- **Timing:** the sequence lives in `OnboardingController.playIntroSequence`. It ends when the window closes (Task cancellation).
- **Replay:** `OnboardingController.replayIntro()` replays it in the open window (or opens one). Reachable from the welcome page and the settings (the menu bar menu is kept to the essentials: clipboard, shelf, settings, quit). `.rise` and `StaggerText` reset when `active` turns false, which is what makes a replay work.
- **Reduce motion:** no intro, the window opens directly.
- **Done:** closing the window counts as done. "Tour" in the settings replays everything.
- **Try-it-out step:** notch, clipboard and drop field report through `onOpen` / `onShow` to `FirstSteps`.
- **Activation:** `NSApp.activate()` is cooperative since macOS 14, so it may be refused when the app is launched in the background. `GlassWindow.present()` therefore also calls `orderFrontRegardless()`.
- **Pages:** welcome → privacy ("Your data stays on your Mac.", comes before any permission is asked) → permissions → timebox calendar → first steps → extras → open source.
- **Repo link:** `AppInfo.repoURL` = https://github.com/freundlocke/OpenSwissknife (also in `README.md` and `scripts/install.sh`). The AI prompt (`AppInfo.aiPrompt`, shown in onboarding and Settings → Make it yours) builds the link from it.

### Switching apps off

`Settings.disabledApps` (stores the *off* ones; `isOn`/`setOn` by `ToolIcon.Tool`), switches in the settings' tab bar. `AppDelegate.applyApps()` runs at launch and on every flip: off removes the notch's window and controller (`shutDown()`, a new one is made later), stops `CalendarService` and the Pomodoro, the clipboard poll and the drag monitor, and `registerHotKeys` skips that app's shortcuts. With the clipboard off, the Shelf tile leaves the drop field (its files would be unreachable). A new window, monitor, timer or hotkey has to go through here too.

### Panels

The panels are non-activating `NSPanel`s, so the previous app stays frontmost and a later ⌘V lands there.
- **Clipboard:** slides up from below the screen edge (window frame animation, 0.34 s, ease-out curve), slides back down towards its start in 0.2 s while fading. A `generation` counter keeps a late hide from ordering out a new show. Picking a card freezes the row (`frozenCards`): copying moves the pick to the front of the history, which reshuffled the cards mid-slide. Files, text and links can be dragged out of the cards (`PopupCard.dragProvider`).
- **Notch** (boring.notch-style): states `closed` → `hovered` (swells a little + trackpad tick) → `open` (click or two-finger swipe down). Closes `Settings.notchCloseDelay` after the pointer left (default 0.5 s), or on a swipe up over the menu-bar strip (it lands on `hovered` when the pointer still rests on the notch, in one smooth motion). Closed/hovered it's a black `NotchShape`; open, the whole shape (menu-bar strip included) is frosted `NotchGlass` (blur + tint clipped to the outline – no Liquid Glass here, it can't follow the concave ears) with a soft shadow drawn only *outside* the outline.
  - **Window vs. canvas:** the SwiftUI view is a fixed-size canvas (`NotchMetrics.canvasSize`) inside a plain container view; the window only reveals the part the state needs and the canvas is re-positioned so it never moves on screen. Never let a window resize change the SwiftUI layout: in the same transaction as an animated state change it made the notch grow from the top-left corner. The window grows *before* an opening animation and shrinks ~0.65 s *after* a closing one (the closing spring needs ~0.6 s), so it never blocks clicks it doesn't need. Size the window against the real `panel.frame`, never the old state: a hover arriving while the shape still shrinks from `open` once snapped the window small and clipped the glass mid-animation. A `closed → hovered` within 0.6 s of a close uses the calm closing spring, not the bouncy hover one.
  - **Top edge:** the window pokes `overhang` (2 pt) above the screen (`constrainFrameRect` is overridden), so hover/click/swipe work with the pointer pressed against the top edge. Scrolls there can also go to the menu bar, so a global scroll monitor (mouse events, no permission) runs while hovered/open.
  - **Hover** tracks only the outline (+ the 4 pt catch strip below a closed notch), via `NotchHostingView.hoverRect` in screen coordinates – not the shadow margin.
  - **Pages:** with a timebox running (or just ended) it opens on `focus` (the timebox tile takes most of it: countdown with seconds, progress, Done · +15 · Move; Pomodoro and "Up next" step back into a narrow column; both pages have the same size); a horizontal two-finger swipe switches to `overview`, anywhere on the notch. Swipes are handled in `NotchPanel.sendEvent`, before the view under the pointer: the agenda's SwiftUI scroll view swallowed sideways swipes when they arrived through `scrollWheel`. Each gesture locks to one axis after its first 4 pt (sideways = pages, vertical = open/close/agenda), and momentum after a page swipe is swallowed. A page swipe can shrink the notch away from a resting pointer, and then no exit event comes: `watchForLeave()` waits for the next mouse move (mouse monitors only) and then closes like after any exit, unless the pointer is on the notch. Without a timebox there's only the overview. → (Move) offers "Later today" (next free gap ≥ 30 min from now, until 22:00) or "Tomorrow" (around the same time); `CalendarService.moveTimebox` + `freeSlot` (busy, timed events only, 5-minute steps). A running block ends now and only its remaining time moves. ✓ and → report the end themselves (`clearTimebox`; the reload after them finds no timebox and stays quiet): a move passes `postponed`, which stops the Pomodoro even if it was started by hand.
  - **Wings:** what runs shows in the closed notch (`NotchModel.activity`: `NotchActivity`, a timebox goes before a Pomodoro; followed via `withObservationTracking`, no polling). Pomodoro: a `wing` on each side, colour tile with the phase symbol left, progress ring + minutes right. Timebox (`ClosedTimebox`): wider wings (`timeboxWing`) as solid colour blocks, name left, time right ("Done?" once it's over), and a progress bar in a strip below the camera (`timeboxBar`). Without a camera housing (`hasCamera`) the name also gets the middle. For the last stretch (`AgendaItem.finalStretch`: 5 min, at most a quarter of the block) and once it's over everything turns `Theme.alert` (`TimeboxState.isDue`). The only motion: a peek at the start, one short swell when the last stretch begins (`nudge`, not with Reduce Motion) and a longer peek at the end; no pulsing. Redraws once a minute, counted from the block's end.
  - **Type scale:** `NotchType` – every tile's label is 13 pt medium, top left; big numbers 34 pt, (the Pomodoro's time); Today's count sits small beside its label. The Pomodoro tile has a solid round play/pause button (symbol in the tile's colour on `calendarText`), bounces it and squeezes the tile on a click (`keyframeAnimator`, haptic tap).
  - **Page switch:** the pages sit in a `ZStack` at their own fixed `bodySize` and cross-fade (out fast, in a beat later); the open content is clipped to the outline. In a plain `VStack` both pages were laid out one above the other mid-transition and reflowed to the new size, which made the switch jump.
  - **Shortcut:** `Settings.notchShortcut` (off by default) → `NotchController.toggle()`. Opened that way, a global mouse-down monitor closes it on the next click elsewhere (the pointer may never have been on it, so no exit would close it); the monitor goes away whenever the notch leaves `.open`.
  - **Tiles act:** Today → Reminders app (circle ticks a reminder off, the timer button on hover starts a timebox for it), agenda event → shown in Calendar (`ical://ekevent/…`), Now → Calendar, Pomodoro → the whole tile starts/pauses. Opening an app closes the notch. Notch tiles use `.hoverLift(subtle: true)`.
  - **Today pulled out:** › next to the label (on hover) or "+N more" sets `NotchModel.remindersExpanded`: the Today tile grows from `todayWidth` to `todayExpandedWidth` (its own place, the gap and the agenda's), shows two columns once one isn't enough and scrolls (no cap; the next row peeks in at the bottom). The agenda keeps its size, fades and leaves the view tree (no clicks or hover underneath); it returns once Today has shrunk. At once with Reduce Motion. Picking lists opens it just as wide. Rows are `Entry`s (heading or to-do, all 18 pt tall, so `PointerTracker` can work out the row): headings per `TodoItem.Group` only when pulled out and there's more than one group; folded, the header says "N overdue" and the titles get the width. The timer button overlays the row (the text fades out below it), so a hover never shifts a title. `transition` resets it on every fresh open.
  - **Which to-dos:** `Settings.todoScope` (today / next 7 days / all, overdue always in), `pickedReminderLists` (empty = all, new lists included; applies to the agenda's reminders too; ids of deleted lists are ignored) and `timedTodosInList` (default on: today's timed ones are in the agenda and, with their time, in the tile). The tile's header names range and lists and opens the choice inside the tile (`NotchModel.pickingLists`, `ReminderListPicker`, shared with the settings) – not a menu: the notch would close under it, and several lists can be picked in a row. EventKit is always asked for every open reminder and the filtering happens in `reload`, so the lists show "3 of 20" and the tile "+N later or undated" (`todosOutOfRange`).
  - **Row hover** goes through one `PointerTracker` for the whole list, never a `HoverTracker` per row: the tile lifts on hover, so each row's tracking area moved frame by frame and AppKit dropped enter events (some rows never reacted). It watches mouse moves (monitors, only while the list is in a window) and works out the row from the geometry at that moment, also while scrolling.
  - Sizes and springs: `NotchMetrics`.
- **Drop field:** appears under the cursor while a file is dragged with ⌃ or ⇧ held (`FieldKey`, default "either", stored under the old key `ringModifier`). ⌥ is out because Finder uses it for "copy". Layout (`FieldLayout`, shared by drawing and hit testing, flipped coordinates): a 2×2 grid (Shelf, AirDrop, Path, ZIP/Unzip) around a centre circle that cancels (the cursor starts there), plus a narrow › strip. Dragging near the strip widens the panel first, then the advanced tiles fly in (columns of three, one column block per group, in `Settings.toolOrder` – `ToolOrder`, stored as one list per group under `toolOrder`; the default is the catalogue order: Files, then the kind's own tools with Compress first, Convert last). Only tools that fit the dragged files show up (`DropTool.applies`), and each can be switched off (`Settings.disabledTools` stores the *off* ones, so new tools start on; an off tool keeps its place in the order). `AdvancedEditor` (Settings → Drop field → Advanced) draws each group's switched-on tools as the field does, with an "Off" shelf beside them: `.draggable`/`.dropDestination` with "tool.<raw>" or "group.<raw>" strings (prefixed, because Copy, Move and Terminal are also layout-editor slots); a tile dropped on another takes its place, a group dragged by its header swaps places. The glass is a plain blur clipped to its rounded rectangle with a faint rim (no Liquid Glass), over a soft shadow drawn only outside the outline (even-odd mask, like the notch); `margin` leaves room for it. The `NSHostingView` is pinned with constraints: with autoresizing it grows on the panel's first resize and shows only part of the content. Finder puts its files on the shared drag pasteboard, so the field knows them up front; the Dock's stacks drag on a private one (the shared `changeCount` never moves). For any drag without known files the field waits unseen under the cursor (`wait(at:)`, a 1 % fill so the window catches drags) and only shows once files enter it (`dragEntered`). Ordinary drags hold on to the mouse and never reach it; a ⇧-held text drag can't drop where the unseen field sits.
- **AirDrop:** `AirDropPresenter` gives the sharing service an invisible 1 pt anchor window mid-screen. Without a source window macOS shows the panel in a full-screen overlay and lets it glide across the screen.
- **Drop-field tools:** results are written next to the original as "name (suffix).ext" (`OutputPath`, Downloads if the folder is read-only); originals are never touched. Heavy work runs in `Task.detached` via `ToolRunner.background`, behind a "Working …" toast; the `Outcome` toast reveals the files in Finder on click. Clipboard results (OCR, QR) are written on the main thread by the toast. Annotate/Pages open in Preview, Trim in QuickTime Player. Compress for images opens `CompressSheet` (quality, Auto/JPG/HEIC/AVIF, longest side, strip metadata): it encodes the first image with `Processing.compressedImage` 180 ms after the last change (`.task(id:)`, off the main thread) and shows the real size and the result, fitted or 1:1 from the middle; the choice is remembered (`CompressOptions.last`, `compressOptions`). PDFs and videos still compress in one go. Crop offers Free, Original (the image's own ratio), 1:1, 4:3, 3:2, 16:9 plus Landscape/Portrait; rotating turns the crop with the image. WebP shows up only if ImageIO can write it (`OutputFormat.writableImageTypes`). Vision models load slowly the first time, so the first OCR/redact can take several seconds.
- **Clipboard on disk:** `ClipboardArchive` keeps history and shelf in `~/Library/Application Support/OpenSwissknife/Clipboard` (`history.json`, `shelf.json`, image originals in `images/<id>`; folders 0700, files 0600). Saves are debounced by a second (one `Task`, no timer) and run on one serial queue; `applicationWillTerminate` calls `flush()`, which writes a pending save and drains the queue. The history loads in the background at `start()` (images memory-mapped, thumbnails via ImageIO off the main thread), dropping entries older than 7 days and files that are gone; whatever was copied meanwhile stays on top. Texts over 1 M characters stay in memory only. `Settings.keepClipboardHistory` (default on): off erases the folder and stops saving; Settings → Clipboard also has "Clear history" (`ClipboardStore.clear()`).
- **Clipboard behaviour:** ⌘⇧Y (or the recorded shortcut) always opens on History; the shelf shortcut (Settings → Shortcuts, off by default) opens on Shelf. A click, Enter or ⌘1–9 copies and closes. The Shelf tab shows a count badge (files, not stacks). Files dropped together are one `ShelfStore.Item` (a stack, `ShelfEntry.stack` on disk): click copies all, "Unpack ›" or ↓/↑ turns it into single cards and back, searching shows matching files one by one. A stack is drawn as `StackFolder`: colour by its id (`Theme.folder`), the first five files fanned out (image preview, else Quick Look's first page, else the icon) and a frosted front, a blurred second copy of the fan (`cacheDisplay` leaves the blur out, `ImageRenderer` draws it). Cards with several files drag through `MultiFileDrag` (AppKit, one item per file), since `onDrag` hands over only one. Copied images and image files fill their card (`Thumbnails`, ImageIO off the main thread). In the cards' `LazyHStack` each card has exactly one identity (its id): an extra `.id(index)` made the lazy stack show stale cards (same text everywhere, missing ⌘ numbers).
- **Drop-field layout:** the big tiles are `Settings.fieldArrangement` (`FieldArrangement`): a top and a bottom row with 0–2 `FieldSlot`s each (Shelf, AirDrop, Path, ZIP, Copy, Move, Terminal – things that work for any file), never repeated, at least one overall. Two in a row split it, a lone one spans the whole row (`FieldLayout.mainTiles`, the centre circle cut from the middle of its inner edge, label nudged further by `contentOffset`), an empty row stays bare; hit testing goes by row, then by half. Stored as rows of raw values under `fieldRows`; the four `fieldSlots` of 1.1.0 migrate into two rows. A Files tool on a big tile isn't offered again behind the ›. `FieldLayoutEditor` (Settings → Drop field) draws the same rows with `MainTileShape`: `.draggable`/`.dropDestination` with the slot's raw value as a `String`. On a tile of a pair, a drop replaces or swaps; a lone tile has two half-width drop zones on top (also its drag source) and shows the split live while one is targeted; the list takes drops to remove, a click toggles, a hover × removes.
- **Settings controls:** use `PillPicker` (Components) for segmented choices. The system segmented `Picker` sized itself wrong under Liquid Glass and stuck out of its tile.
- **Shortcuts:** `Shortcut` = key code + Carbon modifiers, recorded in Settings with a local key monitor. While recording, `settings.recordingShortcut` unregisters the global hotkeys so an existing combo records instead of firing.
- **Hover lift** (`.hoverLift()`): clipboard cards and notch tiles. It uses its own tracking area (`HoverTracker`, `.activeAlways`), because SwiftUI's `onHover` stays silent in panels of an inactive app. The shadow is drawn only outside the tile (the tiles are translucent). The clipboard's scroll view has `scrollClipDisabled()` so lifted cards aren't cut off.
- **⌘ badges:** holding ⌘ alone while the clipboard is open shows "⌘1…⌘9" on the cards (a `flagsChanged` local monitor). Opened via ⌘⇧Y, ⇧ is still down, so they wait until only ⌘ is left.

### Swift 6 strict concurrency

The build must stay free of warnings.
- **AppKit callbacks** (monitors, Timer, NotificationCenter): use `MainActor.assumeIsolated { … }`.
- **NSEvent isn't Sendable:** read the plain values (`keyCode`, modifier flags, characters) *before* `assumeIsolated` and pass those in. See `ClipboardPanelController.installKeyMonitor`.
- **EventKit completion handlers** run on background queues. Map the data to `Sendable` snapshots right inside the handler (`ReminderSnapshot`), and mark every such closure **`@Sendable` explicitly**. Otherwise a closure written inside a `@MainActor` class inherits the main actor and Swift traps at runtime (`dispatch_assert_queue_fail`) – no compile error.

### Window chrome

`GlassWindow` (onboarding, settings) fills the whole window with glass, title bar included (`.ignoresSafeArea()`), and adds an empty unified toolbar. That makes the title bar 52 pt tall, so the window buttons sit inside the glass with an even inset. Content leaves `GlassWindow.chromeHeight` free at the top.

### Signing

- **Hardened runtime:** do **not** turn it on (`--options runtime`). It would require an extra entitlement for calendar access, and it's only needed for notarization, which this project doesn't use.
- **Identity:** a stable self-signed identity `OpenSwissknife Self-Signed`, kept in its own keychain `~/Library/Keychains/openswissknife-signing.keychain-db`. Its password and the p12 are in `~/Library/Application Support/OpenSwissknife/signing/`. macOS ties the TCC permissions to the certificate hash, so they survive updates.
- **Secrets:** never commit or print the p12, the passwords or any signing secrets.
- **Releases:** push a tag `vX.Y.Z` (or run the workflow by hand with an existing tag as input: it builds that tag with the current workflow) → `release.yml` picks the newest Xcode 26 on the runner (the code needs Swift 6.2 and the macOS 26 SDK; the image's default Xcode 16 fails), builds a universal app signed with the repo secrets `SIGNING_P12` / `SIGNING_P12_PASSWORD` (set by the owner) and publishes `OpenSwissknife.zip`, which `scripts/install.sh` fetches via `releases/latest`. Never mark a release as pre-release: `latest` skips those and the install command breaks. The README carries the early-development warning and the disclaimer; Settings → About has a short version of both.
- **Privacy promise:** onboarding and README promise that nothing leaves the Mac. No network code at all (no URLSession, no update check, no analytics, no crash reporting, no downloaded models); every tool runs on device. A feature that would need the network breaks that promise: ask the owner first and update the privacy page and README.

## Design language

Reduced Swiss style:
- **Tiles:** flat, rounded tiles (`.continuous` corners) with 6 pt gaps between them. No shadows, except the soft hover lift.
- **Glass:** `GlassBackground`. On macOS 26+ it's Liquid Glass (`NSGlassEffectView`, light tint for legibility); on 14/15 a behind-window blur + tint + faint rim. Both are rendered by the compositor, so a still surface costs nothing. Don't put SwiftUI masks on it; size it or give it a `cornerRadius` instead. Where a custom outline or a soft edge is needed (notch, drop field), use `VisualEffectView` + `Theme.glassTint`, which can be masked.
- **Dark mode selection:** a selected card/tab is `Theme.selection` (white 20 %), not an inverted white slab. Light mode stays inverted.

All values come from `Theme`; don't hard-code colours or radii in views.
- **Concentric corners:** outer radius = inner radius + the inset between them.
  - Panels: inset 10, tile 16 → outer 26 (`radiusOuter`). Notch: inset 12 → bottom radius 28.
  - The clipboard's search field and History/Shelf switch are capsules. The settings' tabs are one tile each, with the tool's switch in its corner.
  - Blocks (agenda, pills): 10, so tiles that hold blocks use 6 pt padding on the block side.
  - Tile padding 14.
- **Calendar colours** come live from `EKCalendar.cgColor`, so never hard-code them.
- **Timeboxes** are events in the calendar named "Timebox"; their colour is that calendar's colour. Started from the notch, an event links back to its reminder via `x-apple-reminderkit://REMCDReminder/<id>` in its URL, so ✓ ticks the reminder off too. `TimeboxState` is `.running` or `.ended` (offers ✓ · +15 for 15 min). A timebox starts the Pomodoro if `pomodoroFollowsTimebox` is on (default), and its end stops one it started.
- **Accent colour:** `Theme.accent` / `Theme.accentColor`, read from the observable `Accent.shared` (default #007CE2, Settings → Look). Use it for highlights, done states, selection and switches; windows get it via `.modifier(AccentTint())`, panels via `.tint(Theme.accentColor)` inside their body (so a change shows live). Don't hard-code a green or blue accent.

Fonts:
- The app uses the system font.
- The ABC Areal font from the Figma file is a trial licence and must not be bundled.
- In Figma, `use_figma` can't load ABC Areal. To get text in, create it in Inter and assign the text style last.

## Conventions

- Everything is English: UI strings, code, comments, README and commit messages.
- **Release notes:** every user-facing change gets a line in `RELEASE_NOTES.md` under "Unreleased", grouped by tool, in the same casual tone. When a version is tagged, that section becomes "X.Y.Z – date". (`../FEATURES.md` is the owner's spec and stays German.)
- **Tone of UI strings:** casual, upbeat, young. Talk to the user directly, keep it short and add a wink, e.g. "Nothing here yet. Go copy something!", "Bye! (Quit)", "Nailed it! 🎉". Don't be cringe, and use emoji sparingly. This applies to onboarding, the menu, the notch, the clipboard and the settings.
- **Shared UI building blocks** are in `Shared/Components.swift`: `Tile`, `SwitchRow` (switch flush right – always use it for toggles), `PillPicker` (segmented choice), `.pill` / `.pillProminent`, `DonePill`, `ToolIcon` / `ToolGlyph`, `.hoverLift()`, `PermissionRow`, `GlassWindow`. Use them instead of building new ones.
- Keep comments short and explain *why*.
- Keep the user's frontmost app and clipboard intact in tests. Back the clipboard up *before* (`LC_ALL=en_US.UTF-8 pbpaste > backup`) and restore it after with `pbcopy`. Drop-field tools like Copy, Path, Text (OCR) and Read QR write to it – and Vision can finish seconds later, so restore only once they're done.

## Debugging

```bash
/usr/bin/log stream --level debug --predicate 'subsystem == "app.openswissknife"'
```

Use the full path: in zsh, `log` is a builtin. Categories are `app` (hotkey, debug hooks), `clipboard`, `calendar`, `notch` and `field` (see `Shared/Log.swift`). Failed drop-field tools log at error level, which `log show` does find. Debug messages aren't stored, so `log show` won't find them: stream while you test. Clipboard contents are logged as `.private`.

To test the first launch again:

```bash
defaults delete app.openswissknife.OpenSwissknife onboardingDone && make install
```

`screencapture -x -R x,y,w,h file.png` works from the shell here (the main display is 1800 × 1169 pt, scaled). A timed series of captures is the way to check animations like the intro. To check window state, use `CGWindowListCopyWindowInfo` (layer, alpha, size). Computer-use tools can't target the app: it has no Dock icon.

**Debug hooks** (opt-in, off by default) let you drive the UI without a mouse:

```bash
defaults write app.openswissknife.OpenSwissknife DebugHooks -bool YES   # then restart the app
```

Then post the distributed notification `app.openswissknife.debug` with a command string as object (a 3-line Swift script with `DistributedNotificationCenter.default().postNotificationName(…, deliverImmediately: true)` does it). Commands: `notch-open`, `notch-close`, `notch-close-hover` (close plus a stray hover 120 ms later, the swipe-up case), `notch-scroll|<dx>|<dy>|<count>` (synthetic trackpad scrolls through `NotchPanel.sendEvent`, pixels per event; logs state/page), `timebox|running` / `timebox|long` (title) / `timebox|soon` / `timebox|ended` / `timebox|off` (pretend timebox, nothing is written to the calendar), `timebox|play` (a pretend one through its real wake-ups: last stretch after 20 s, over after 80 s; Move does nothing on pretend ones), `todos|<n>` (pretend reminders, until the next reload), `reminders|expanded` / `reminders|collapsed` / `reminders|lists` (the Today tile), `todos-report` (logs how many open reminders each list has and what the filters leave, numbers only), `clipboard`, `clipboard-cmd` (⌘ badges), `shelf`, `shelf-stack` (fan the first stack out or back), `app|<notch, clipboard or field>|<on or off>`, `settings` (or `settings|<tab>`: `general`, `notch`, `clipboard`, `field` – opens a fresh window on that tab), `onboarding|<page>` (opens the tour on a page, e.g. `onboarding|privacy`; `hide` closes it without the hello peek), `toast`, `field|collapsed-or-expanded|<tile id or cancel or ->|<path>|…`, `run|<tile id>|<path>|…` (runs a tool, e.g. `run|convert.png|/tmp/a.jpg`), `snap|<folder>` (PNG of every visible window via `cacheDisplay`, incl. full scroll content – works while the screen is locked), `render-clipboard|<file>` (cards via `ImageRenderer`), `render-advanced|<file>` (Settings' Advanced editor, too far down for `snap`; drag-and-drop views come out as placeholders) and `hide` (also closes the settings). Tile ids: `main.shelf`, `tool.resize`, `convert.heic` … `cacheDisplay` doesn't render the blur or blurred masks and can repeat lazy cards; `ImageRenderer` shows AppKit views as yellow placeholders. Turn the hooks off again with `defaults delete app.openswissknife.OpenSwissknife DebugHooks`.

To check TCC decisions:

```bash
/usr/bin/log show --last 5m --predicate 'process == "tccd"' | grep -i openswissknife
```
