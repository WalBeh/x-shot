# Changelog

All notable changes to x-shot. Versions follow [semantic versioning](https://semver.org).

## [0.5.0] - 2026-12-24

### Added
- Select an annotation with `V` to see its style in the toolbar. Hover over a colour to preview it.
- XS (1.5 pt) and dashed lines for arrows, rectangles, ovals and pen strokes.
- Regular, Bold and Mono for new and existing text.
- Drag a corner to resize a rectangle or oval. Hold Shift to keep both sides equal.
- Option-drag to duplicate, including automatic numbering. Arrow keys move a selection by one point
  or ten with Shift.

## [0.4.0] - 2026-12-12

### Added
- **Format for chat** (⌃7) prepares selected text for Slack and WhatsApp. Copy with ⌘C, press ⌃7, then
  paste with ⌘V. Headings, lists, emphasis, links and code carry over. Simple tables use aligned text.
- Conversion runs locally on demand. A shutter sound confirms success. Plain text, images and files
  stay untouched.

## [0.3.5] - 2026-12-11

### Added
- **The menu-bar icon can be hidden**: ⌘-drag it out of the menu bar; macOS remembers that. The shortcuts keep
  working. Opening x-shot again (Spotlight, Finder) brings the icon back and opens Settings.

## [0.3.4] - 2026-12-10

### Added
- **Check for updates…** in the menu shows the installed version and opens the latest release in the browser.
  x-shot itself still makes no network connections.

## [0.3.3] - 2026-12-10

### Fixed
- The trim bar now reliably appears after a ⌃6 recording. x-shot asked the player once, right away, before it
  was ready, and then showed a plain player instead.

## [0.3.2] - 2026-12-10

### Changed
- **Videos are about 4–9× smaller** at the same sharpness: Apple's encoder now runs at constant quality with a
  keyframe every 30 s instead of a fixed bitrate with one every 2 s. Screens mostly stand still, so full frames
  were most of the file. A 64 s recording went from 10 MB to 2 MB, on par with ffmpeg's x264 at CRF 28.
  Macs whose encoder has no quality mode keep the bitrate.
- Trimming re-encodes with the same settings instead of Apple's "highest quality" preset, so a trimmed video
  no longer grows.

## [0.3.1] - 2026-12-10

### Added
- **Save as HEIC** (Settings, off by default): saved screenshots are about 4–5× smaller, with crisp text, Retina
  resolution and transparency kept. The clipboard always gets PNG, and an existing file keeps its format.

## [0.3.0] - 2026-12-10

### Added
- **Short videos:** press V in the capture overlay, then drag, click or press Space + click as usual, to record a
  silent MP4 of a region, the screen or a single window. A red frame with a small badge marks the area and shows
  the running time. Stop with ⌃6 or a click on the badge. Clicks are shown in the video on macOS 15+.
  A window video records the window's area of the screen, so menus, popovers and tooltips are in it.
- **Trim after recording** (⌃6): a preview with Apple's trim bar cuts start and end. ⌃⇧6 skips the preview.
- The video file goes to the clipboard, ready to paste into chats, and is named from its context like screenshots.

### Changed
- The capture overlay now returns only the selection; turning it into a still or a recording happens afterwards.
- New dev check `--record-test out.mp4`.

## [0.2.2] - 2026-12-10

### Fixed
- Crash when a text annotation was emptied and the colour or size was changed afterwards.
- Window captures with background had a wrong DPI, so they looked too small and slightly distorted in Preview, Mail
  or Pages.
- The file is now saved right after the capture, as documented. Before, it was saved only after context detection,
  so it could contain half-finished annotations, or be missing if x-shot was quit right away.
- ⌘C in the editor copies only; it no longer saves the file as well.
- Save errors (e.g. an unavailable save folder) now beep and explain once, instead of failing silently.
- Changing the stroke width while typing text now applies to that text.

### Privacy
- Once something is pixelated, recognized text is no longer written to the file's Spotlight metadata and no longer
  used for the file name, so a redacted secret can't survive there.
- With "Detect context" off, no metadata at all is written to the file (the window title used to be).

### Build
- `release` refuses to sign ad-hoc (that would reset every user's screen-recording permission) and checks that
  the commit is on `origin/main`.

## [0.2.1] - 2026-12-10

### Added
- **Background for window captures:** the window sits on a gradient with margin and shadow, ready for sharing.
  Switch it with the *Background* checkbox in the editor; the editor remembers your choice. The watermark goes on the
  background.

## [0.2.0] - 2026-12-10

### Added
- **Window capture:** after ⌃6, press Space and click a window. The window is captured on its own, without anything
  that overlaps it and with transparent rounded corners, ready for sharing.
- **Curved arrows:** drag the round handle in the middle of an arrow to bend it, e.g. from one bar of a chart over to
  the next one. The end handles move the start and the tip.
- A hint line in the capture overlay says what dragging, clicking and Space do.
- The menu shows whether AI naming is active, or why it isn't.
- English UI. The app follows the system language (English or German).
- App icon.

### Changed
- The last colour and stroke width (S/M/L) are remembered across captures and launches.
- `build.sh` runs one step at a time: `./build.sh` only builds into `build/`, `run` starts that build, and `install`
  copies it to /Applications. `install` and `release` ask before they change anything outside `build/`.
- The app is signed with the hardened runtime. Its only entitlement is sending Apple Events, used to read the browser
  tab's address.

## [0.1.0] - 2026-12-09

First release.

- ⌃6 selects a region, puts it on the clipboard right away and opens the editor; ⌃⇧6 copies to the clipboard only.
- Annotations: arrow, rectangle, oval, pen, text, highlighter, pixelate, numbered markers, undo/redo.
- Optional watermark.
- File names from context: app, window title, browser domain, on-device text recognition, and Apple Intelligence on
  macOS 26.
- Universal build (Apple silicon + Intel), macOS 14 or newer.

[0.5.0]: https://github.com/WalBeh/x-shot/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/WalBeh/x-shot/compare/v0.3.5...v0.4.0
[0.3.5]: https://github.com/WalBeh/x-shot/compare/v0.3.4...v0.3.5
[0.3.4]: https://github.com/WalBeh/x-shot/compare/v0.3.3...v0.3.4
[0.3.3]: https://github.com/WalBeh/x-shot/compare/v0.3.2...v0.3.3
[0.3.2]: https://github.com/WalBeh/x-shot/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/WalBeh/x-shot/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/WalBeh/x-shot/compare/v0.2.2...v0.3.0
[0.2.2]: https://github.com/WalBeh/x-shot/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/WalBeh/x-shot/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/WalBeh/x-shot/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/WalBeh/x-shot/releases/tag/v0.1.0
