# Changelog

All notable changes to x-shot. Versions follow [semantic versioning](https://semver.org).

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

[0.2.1]: https://github.com/WalBeh/x-shot/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/WalBeh/x-shot/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/WalBeh/x-shot/releases/tag/v0.1.0
