# x-shot

Minimal macOS screenshot tool: select, annotate, done.
A small menu-bar app in Swift/AppKit. It has no dependencies, needs no account, and nothing leaves your Mac.

## Features

- **Region, window or whole screen**: drag for a region, press Space and click for a single window, click for the
  whole screen.
- **Clipboard first**: the capture is on the clipboard the moment you let go, before the editor opens.
- **Short videos**: press V in the capture overlay to record a region, window or screen as a silent MP4 instead.
  Clicks are shown on macOS 15+. Trim it afterwards; the file lands on the clipboard, ready to paste into a chat.
- **Steps**: press S in the capture overlay, then work as usual. Every click inside the frame saves a picture of the
  area as it looked just before the click, with a dashed ring where you clicked and the step number. The pictures go
  into one folder, ready to drag into a ticket, a wiki or a chat.
- **Annotate**: arrow (straight or curved), rectangle, oval, pen, text, highlighter, pixelate, numbered markers,
  undo/redo. Your last colour and stroke width are remembered.
- **Clean window shots**: a window is captured on its own, without anything overlapping it and with transparent
  rounded corners. If you like, it sits on a gradient background with margin and shadow, ready for sharing. The
  *Background* checkbox in the editor remembers your choice.
- **Meaningful file names**: built from app, window title, browser domain and on-screen text, for example
  `2026-12-09_14-32-05_Chrome_github.com_fix-login-redirect.png`. On macOS 26 Apple Intelligence adds a short topic.
- **Searchable**: URL, window title and recognized text go into the file's Spotlight metadata.
- **Optional watermark**, bottom right.
- **English or German** UI, following the system language.
- **Universal** (Apple silicon + Intel), macOS 14 Sonoma or newer.

What changed in each version: [CHANGELOG](CHANGELOG.md).

## Privacy: nothing leaves your Mac

- **No network connections.** x-shot contains no networking code: no uploads, no update checks, no cloud services.
  *Check for updates…* in the menu only opens the latest release in your browser.
  You can verify this yourself with a firewall such as Little Snitch, with `nettop`, or by searching the source.
- **No telemetry, no analytics, no crash reporting, no account.**
- **Recognition runs on the Mac.** Text recognition uses Apple's Vision framework. AI naming uses Apple's on-device
  model through the Foundation Models framework; Private Cloud Compute is not used.
- **What x-shot stores, and where:**
  - Screenshots, videos and folders of steps go to `~/Pictures/x-shot/`, or the folder you choose. With saving
    turned off, videos and steps go to a temporary folder, because the clipboard holds the files.
  - Screenshots are saved as PNG, or as HEIC if you turn that on in Settings (about 4× smaller; some websites such
    as GitHub don't accept HEIC). The clipboard always gets PNG.
  - Settings are kept in `~/Library/Preferences/dev.xshot.app.plist`.
  - macOS keeps compiled on-device recognition models in `~/Library/Caches/dev.xshot.app`.
  - Nothing else is written.
- **Good to know:** URL, window title and recognized text are stored as Spotlight metadata on the saved file. They stay on
  your Mac, but they go along when you copy the *file* with Finder or AirDrop. What goes to the clipboard is only the
  image. You can turn context detection off in Settings → File name.

### Permissions

x-shot asks for two permissions. macOS lets only you grant them, and you can revoke them at any time in
System Settings → Privacy & Security:

- **Screen & System Audio Recording** is required. macOS asks on the first capture. Videos are silent:
  x-shot records no microphone and no system audio.
  Steps also notice where you click. macOS allows that without any further permission (Accessibility or Input
  Monitoring are not needed); x-shot doesn't see what you type.
- **Automation → your browser** is optional. macOS asks once, when x-shot first reads the active tab's address for the
  file name. To turn it off, use Settings → File name.

x-shot is signed with the hardened runtime. Its only entitlement is `com.apple.security.automation.apple-events`, which
it uses for the browser address. Every release is signed with the same certificate, so permissions stay granted across
updates.

x-shot does not use the App Sandbox yet. Sandboxing looks feasible and is planned
([#1](https://github.com/WalBeh/x-shot/issues/1)). The browser address needs a temporary-exception entitlement, because
Safari and Chrome don't expose the tab address to sandboxed apps otherwise. A save folder of your choice needs a
security-scoped bookmark. Both are small changes. What still needs testing is pasting a video from the temporary
folder into other apps. The benefit: macOS itself would block network access and keep x-shot out of your other
files. Screen Recording still lets it see what is on the screen.

## Install

Download `x-shot-…-macos-universal.zip` from [Releases](https://github.com/WalBeh/x-shot/releases), unzip it and move
`x-shot.app` to `/Applications`.

To update, choose **Check for updates…** in the menu (it shows your version). It opens the latest release in your
browser; if it is newer, quit x-shot and replace the app the same way. Permissions stay granted.

The app is not notarized. On first launch, right-click it and choose **Open**, or use System Settings → Privacy &
Security → *Open Anyway*. You can also remove the quarantine flag:

```bash
xattr -dr com.apple.quarantine /Applications/x-shot.app
```

## Use

| Key | Action |
|---|---|
| ⌃6 | Capture, then the editor opens (the raw shot is already on the clipboard and saved) |
| ⌃⇧6 | Capture to the clipboard and file only |

After ⌃6 or ⌃⇧6:

| Do this | To capture |
|---|---|
| Drag | A region |
| Click | The whole screen |
| Space, then click a window | That window on its own (press Space again to go back to region mode) |
| V, then any of the above | A video instead of a screenshot (press V again to switch back). A window video records the window's area of the screen, so menus and popovers are in it |
| S, then any of the above | Steps: a picture per click instead of a screenshot (press S again to switch back) |
| Esc or right-click | Nothing (cancels) |

While recording, a red frame marks the area, with a small red badge showing the running time. Stop with ⌃6
(or ⌃⇧6), or click the badge. Neither is in the video. After ⌃6, a preview opens with a trim bar: **Trim** cuts the start and end, **Cancel**
keeps the whole recording. After ⌃⇧6 there is no preview. The video is silent (no microphone, no system audio), H.264,
30 fps, at screen-point resolution, encoded for screens (constant quality, rare keyframes): a minute of
full-screen work is typically 1–3 MB, well under GitHub's 10 MB limit for videos. It is saved next to the screenshots and its file is put on the clipboard, so you
can paste it straight into Slack or WhatsApp.

Steps work the same way, with the number of steps in the badge. Each click inside the red frame saves the area as it
was just before the click (so a menu the click opens is not yet in it): a thin dashed ring in your last colour marks the
click, a black disc beside it the step number.
Clicks outside the frame and the second click of a double-click don't count. Text you type shows up in the picture of
the next click. When you stop, one last picture without a marker shows how it ended, including what you typed after
the last click. The folder gets its name (`01.png`, `02.png`, … inside), the pictures are on the clipboard as files,
and after ⌃6 Finder shows them. Delete a wrong step there, or annotate one with *Annotate image…* in the menu.

Editor keys:
- **Tools:** `V` select/move, `A` arrow, `R` rectangle, `O` oval, `P` pen, `T` text, `H` highlight, `B` pixelate,
  `N` number.
- **Colours and shapes:** `1`–`6` pick a colour. Shift makes a square, a circle or a 45° arrow.
- **Finish:** ⏎ copies, saves and closes. ⌘C copies only. Esc discards.
- **Editing:** ⌘Z / ⇧⌘Z undo and redo. ⌫ deletes the selection. Double-click text to edit it.
- **Arrows:** drag the round handle in the middle to bend an arrow, and the end handles to move its start and tip.

## File names

All detection runs locally and starts after the clipboard is already filled:

1. The window under the selection gives the app and the window title, e.g. the browser tab.
2. The active browser tab gives the domain. This works with Chrome, Safari, Arc, Edge and Brave.
3. On-device text recognition is used when the window title says nothing.
4. Apple's on-device model adds a 2–5 word topic.

Step 4 needs no setup. It is used when all of these are true:
- The Mac runs macOS 26 or newer and supports Apple Intelligence.
- Apple Intelligence is turned on in System Settings → Apple Intelligence & Siri.
- The option is on in x-shot Settings → File name. It is on by default.

The x-shot menu shows the current state, either *AI naming: on* or the reason it is unavailable.

## Build from source

Each step is a separate command and only touches what it says:

```bash
./build.sh            # build build/x-shot.app for this Mac – nothing else is touched
./build.sh run        # try it straight from build/
./build.sh install    # copy it to /Applications (asks first; -y skips the question)
./build.sh dist       # universal build -> build/x-shot.zip
```

The build needs only the Xcode Command Line Tools; it uses plain `swiftc`. When the SDK has FoundationModels (the
macOS 26 SDK), AI naming is compiled in. The framework is weak-linked, so the app still runs on macOS 14 and 15.

**Signing:** `build.sh` signs with the identity in `SIGN_ID`. Without it, it uses a local identity named
`x-shot Local Signing` if there is one, and signs ad-hoc otherwise. macOS ties the screen-recording permission to the
signature. With ad-hoc signing every rebuild counts as a new app, so a stable identity, even a self-signed one, saves
granting the permission again.

**Releases** are built locally. `./build.sh release v0.2.0` makes the universal zip, tags the commit and publishes a
GitHub release with the zip attached. It needs `gh` and a clean working tree, and it asks before tagging and pushing.

**Dev checks:**
- `x-shot --render-test out.png` renders all annotation types.
- `x-shot --name-test a.png …` runs text recognition and naming.
- `open -n -W x-shot.app --args --window-test out.png` captures the frontmost window.
- `open -n -W x-shot.app --args --record-test out.mp4` records a 640 × 400 area of the main display for 3 seconds.
- `tools/make-icon.sh` renders the icon from `tools/make-icon.swift` to `Resources/AppIcon.icns`.

## License

MIT, see [LICENSE](LICENSE).
