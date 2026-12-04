# OpenSwissknife

A small menu bar app for macOS 14+ that combines:

- **Drop field**: drag a file and hold ⌃ or ⇧. A field of tiles opens under your cursor: Shelf, AirDrop, copy path, ZIP. Drag towards the › on the right for more, inspired by [OpenShelf](https://github.com/Manan-Santoki/OpenShelf): convert (images, PDF, video, audio, documents), resize, compress, crop and edit, remove or add a background, redact faces and numbers, metadata, read QR codes, copy text (OCR), split or combine PDFs, mute, rotate, speed up or merge videos and more. Everything runs on your Mac, results land next to the original. Switch tools on and off in Settings → Advanced.
- **Clipboard history**: ⌘⇧Y opens it (change it in Settings → Shortcuts, and add one for the Shelf). Typing searches right away. Click a card, press ↩ or ⌘1–9 (hold ⌘ to see the numbers) and it's on your clipboard, ready for ⌘V. ← → selects, ⌘← → switches between History and Shelf. Copied images show a preview.
- **Notch**: hover over the notch and click (or swipe down with two fingers) to see today's agenda from Calendar and Reminders, in your calendar colors, plus a Pomodoro timer. Tick reminders off, click an event to open it in Calendar.
- **Timeboxes**: hover a reminder in the notch and hit the timer, or plan blocks in your “Timebox” calendar. While one runs, the closed notch shows the minutes left, and opened it shows a focus view with ✓, +15 and → to move the block to a free slot later today or tomorrow (swipe sideways for everything else). The Pomodoro runs along.
- **Your color**: pick an accent color in Settings → Look.

Free under GPL-3.0.

## Privacy

All your data stays on your Mac. The app never goes online: no account, no analytics, no crash reports, no servers. Every tool runs locally with Apple's frameworks. Clipboard history is kept in memory only and is gone when you quit. Timeboxes are ordinary events in your own calendar, so they sync wherever your calendars already do. AirDrop sends only what you drop on it.

## Installation

```bash
curl -fsSL https://raw.githubusercontent.com/freundlocke/OpenSwissknife/main/scripts/install.sh | bash
```

The script downloads the latest release, moves it to `/Applications` and starts it. Run the same command again to update.

On first launch macOS asks for access to Calendar and Reminders. Everything else works without any special permission. You don't need to grant Accessibility or Input Monitoring.

## Build it yourself

You only need the Command Line Tools (`xcode-select --install`), not Xcode.

```bash
make cert      # once: self-signed identity, so permissions survive updates
make install   # build, sign and install to /Applications
make run       # debug build with output in the terminal
```

## Energy use

The app idles without timers that tick. Calendar and reminders reload only when EventKit reports a change (or you open the notch); a timebox wakes the app once at its start and once at its end. The Pomodoro timer wakes only at the end of a phase. The clipboard is checked every 0.5 s with a tolerance, so macOS can bundle these wakeups. That check is a single integer comparison. The drop field checks modifier keys only while a file is being dragged.

## License

GPL-3.0, see [LICENSE](LICENSE).
