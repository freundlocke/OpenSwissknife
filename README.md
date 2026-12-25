# OpenSwissknife

**Three little helpers for your Mac in one menu bar app: a drop field for files, a clipboard history and your day in the notch.** Free, open source, and all your data stays on your Mac.

> [!WARNING]
> **Early development.** OpenSwissknife is a young project and still changing a lot. Expect bugs, rough edges and features that move around between versions. Please keep backups of important files and [report what breaks](https://github.com/freundlocke/OpenSwissknife/issues). Use it at your own risk, see [Disclaimer](#disclaimer).

## What it does

- **Drop field**: drag a file and hold ⌃ or ⇧. A field of tiles opens under your cursor: Shelf, AirDrop, copy path, ZIP. Drag towards the › on the right for more, inspired by [OpenShelf](https://github.com/Manan-Santoki/OpenShelf): convert (images, PDF, video, audio, documents), resize, compress, crop and edit, remove or add a background, redact faces and numbers, metadata, read QR codes, copy text (OCR), split or combine PDFs, mute, rotate, speed up or merge videos and more. Everything runs on your Mac, results land next to the original with a new name. Arrange them by drag and drop, or switch them off, in Settings → Drop field → Advanced.
- **Clipboard history**: ⌘⇧Y opens it (change it in Settings → Shortcuts, and add one for the Shelf). Typing searches right away. Click a card, press ↩ or ⌘1–9 (hold ⌘ to see the numbers) and it's on your clipboard, ready for ⌘V. ← → selects, ⌘← → switches between History and Shelf. Copied images show a preview. Files dropped on the shelf together stay together in a little folder.
- **Notch**: hover over the notch and click (or swipe down with two fingers) to see today's agenda from Calendar and Reminders, in your calendar colors, plus a Pomodoro timer. Tick reminders off, click an event to open it in Calendar. Click the label above the to-dos to pick lists and how far to look ahead.
- **Timeboxes**: hover a reminder in the notch and hit the timer, or plan blocks in your “Timebox” calendar. While one runs, the closed notch shows its name, the minutes left and a progress bar in colour (red for the last stretch), and opened it shows a big countdown with Done, +15 min and Move, to move the block to a free slot later today or tomorrow (swipe sideways for everything else). The Pomodoro runs along.
- **Only what you need**: switch each of the three off in the tabs at the top of the settings.
- **Your color**: pick an accent color in Settings → Look.

Requires macOS 14 or later. Made for Macs with a notch; on other Macs the notch view sits at the top middle of the menu bar.

## Installation

```bash
curl -fsSL https://raw.githubusercontent.com/freundlocke/OpenSwissknife/main/scripts/install.sh | bash
```

The script downloads the latest release, moves it to `/Applications` and starts it. Run the same command again to update.

The app is signed with a self-signed certificate and isn't notarized by Apple (there's no paid developer account behind it). Files downloaded with `curl` aren't quarantined, so macOS opens it without a warning. If you download the zip in a browser instead, open it via right-click → Open the first time.

On first launch macOS asks for access to Calendar and Reminders. Everything else works without any special permission. You don't need to grant Accessibility, Input Monitoring or Screen Recording.

## Privacy

All your data stays on your Mac. The app never goes online: no account, no analytics, no crash reports, no servers. Every tool runs locally with Apple's frameworks. Your clipboard history (7 days) and shelf (24 hours) are saved on your Mac, readable only by your user account, so they survive a restart. Turn that off or clear everything in Settings → Clipboard. Timeboxes are ordinary events in your own calendar, so they sync wherever your calendars already do. AirDrop sends only what you drop on it.

## Make it yours

The code is built to be remixed with AI, even if you've never written Swift. Copy the prompt from the onboarding or Settings → Make it yours, paste it into Claude Code (or any AI coding tool) and it sets the project up, then asks you what to change as multiple choice.

## Build it yourself

You only need the Command Line Tools (`xcode-select --install`), not Xcode.

```bash
make cert      # once: self-signed identity, so permissions survive updates
make install   # build, sign and install to /Applications
make run       # debug build with output in the terminal
```

## Energy use

The app idles without timers that tick. Calendar and reminders reload only when EventKit reports a change (or you open the notch); a timebox wakes the app at its start, for its last minutes and at its end. The Pomodoro timer wakes only at the end of a phase. The clipboard is checked every 0.5 s with a tolerance, so macOS can bundle these wakeups. That check is a single integer comparison. The drop field checks modifier keys only while a file is being dragged.

## What's new

Every version's changes are in [RELEASE_NOTES.md](RELEASE_NOTES.md).

## Bugs and ideas

Found a bug or have an idea? [Open an issue](https://github.com/freundlocke/OpenSwissknife/issues). Built something cool? Pull requests are welcome.

## Disclaimer

OpenSwissknife is a free hobby project, provided **“as is”, without warranty of any kind**, express or implied, including fitness for a particular purpose. You use it at your own risk. To the extent permitted by applicable law, the authors are not liable for any damage or loss arising from its use, including lost or damaged files, calendar entries or reminders. The legally binding terms are sections 15 (Disclaimer of Warranty) and 16 (Limitation of Liability) of the [GPL-3.0](LICENSE). Nothing here limits liability where the law doesn't allow it to be limited, for example for intent or gross negligence.

What the app changes, so you know:

- **Files**: tools write their results as new files next to the original and never overwrite it. Only “Move” moves files, and only to a folder you pick.
- **Calendar and Reminders**: timeboxes create, extend, shorten and move events in your calendars; ticking a to-do in the notch marks the reminder as completed.
- **Clipboard**: picking an item from the history replaces what's currently on your clipboard.

OpenSwissknife is an independent project and isn't affiliated with or endorsed by Apple Inc. Apple, Mac, macOS, AirDrop and other Apple product names are trademarks of Apple Inc. The drop field is inspired by [OpenShelf](https://github.com/Manan-Santoki/OpenShelf), the notch by boring.notch and the clipboard by Clipbara. Thanks to their authors; they aren't involved in this project.

## License

GPL-3.0, see [LICENSE](LICENSE).
