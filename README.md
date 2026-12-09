# x-shot

Minimal macOS screenshot tool: select a region, annotate, done.
A small menu-bar app in Swift/AppKit — no dependencies, no account, nothing leaves your Mac.

- **⌃6** select a region → it is on the clipboard immediately → annotate → **⏎**
- Arrow, rectangle, oval, pen, text, highlighter, pixelate, numbered markers, undo
- Files named from context: `2026-12-09_14-32-05_Chrome_github.com_fix-login-redirect.png`
- Optional watermark
- Universal (Apple silicon + Intel), macOS 14 Sonoma or newer

## Install

Download `x-shot-…-macos-universal.zip` from [Releases](https://github.com/WalBeh/x-shot/releases), unzip and move
`x-shot.app` to `/Applications`.

The app is not notarized. On first launch use **right-click → Open** (or System Settings → Privacy & Security →
*Open Anyway*), or remove the quarantine flag:

```bash
xattr -dr com.apple.quarantine /Applications/x-shot.app
```

On the first capture macOS asks for **Screen & System Audio Recording** permission. Enable x-shot, then restart it.

## Use

| Key | Action |
|---|---|
| ⌃6 | Select region → editor (the raw shot is already on the clipboard and saved) |
| ⌃⇧6 | Select region → clipboard + file only |
| Click without dragging | Whole screen · Esc / right-click cancels |

Editor: `V` select/move · `A` arrow · `R` rectangle · `O` oval · `P` pen · `T` text · `H` highlight · `B` pixelate ·
`N` number · `1–6` colours · Shift = square/circle/45° · ⏎ copy + save + close · ⌘C copy · Esc discard ·
⌘Z / ⇧⌘Z · ⌫ delete selection · double-click text to edit.

Screenshots are saved to `~/Pictures/x-shot/` (folder, watermark and naming in Settings).

## File names

Detected locally, after the clipboard is already filled:

1. the window under the selection (app + window title, e.g. the browser tab),
2. the active browser tab's domain (Chrome, Safari, Arc, Edge, Brave — asks once for Automation permission),
3. on-device text recognition (Vision) when the title says nothing,
4. a 2–5 word summary from Apple's on-device model (macOS 26+ with Apple Intelligence; skipped elsewhere).

URL, window title and recognized text are also stored as Spotlight metadata, so screenshots are searchable by content.

## Build from source

```bash
./build.sh            # -> build/x-shot.app (this Mac's architecture)
./build.sh install    # copy to /Applications and start
./build.sh dist       # universal build -> build/x-shot.zip
```

Needs only the Xcode Command Line Tools (plain `swiftc`). AI naming is compiled in when the SDK has
FoundationModels (macOS 26 SDK); the framework is weak-linked, so the app still runs on macOS 14/15.

Signing: `build.sh` uses `SIGN_ID`, else a local identity named `x-shot Local Signing` if present, else ad-hoc.
macOS ties the screen-recording permission to the signature — with ad-hoc signing every rebuild counts as a new app,
so a stable (even self-signed) identity saves re-granting it.

Releases are built locally: `./build.sh release v0.2.0` makes the universal zip, tags the commit and publishes a
GitHub release with the zip attached (needs `gh` and a clean working tree).

Dev checks: `x-shot --render-test out.png` renders all annotation types; `x-shot --name-test a.png …` runs OCR + naming.

## License

MIT — see [LICENSE](LICENSE).
