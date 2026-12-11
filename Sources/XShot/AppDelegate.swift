import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let aiStatusItem = NSMenuItem(title: "", action: #selector(openSettings), keyEquivalent: "")
    private var hotKeys: [HotKey] = []
    private let capture = CaptureController()
    private var editors: [EditorWindowController] = []
    private var trimmers: [VideoTrimController] = []
    private var settingsWindow: NSWindow?
    private var menu: NSMenu!
    private var recording: Recording?
    /// Between choosing the area and the first frame: ⌃6 must neither start a second capture nor stop yet.
    private var startingRecording = false
    private var recordingTimer: Timer?

    /// A running video (⌃6, V, select) or steps run (⌃6, S, select). Stopped by ⌃6 / ⌃⇧6, a click on the badge
    /// or on the menu-bar icon.
    private struct Recording {
        enum Kind {
            case video(ScreenRecorder)
            case steps(StepRecorder, StepsSession)
        }
        let kind: Kind
        let frame: RecordingFrame
        let edit: Bool
        let date: Date
        let started = Date()
        let naming: Task<ShotContext, Never>
    }

    /// Logout or shutdown during a recording: an unfinished MP4 can't be played, so don't leave it behind.
    func applicationWillTerminate(_ notification: Notification) {
        if case let .video(recorder) = recording?.kind { try? FileManager.default.removeItem(at: recorder.url) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install()
        setupStatusItem()
        registerHotKeys()

        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--open"), i + 1 < args.count {
            openEditor(file: URL(fileURLWithPath: args[i + 1]))
        }
    }

    // MARK: Setup

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "x-shot")

        menu = NSMenu()
        let edit = NSMenuItem(title: L("Capture area + annotate", "Bereich aufnehmen + annotieren"), action: #selector(captureAndEdit), keyEquivalent: "6")
        edit.keyEquivalentModifierMask = [.control]
        let quick = NSMenuItem(title: L("Capture area to clipboard only", "Bereich nur in die Zwischenablage"), action: #selector(captureQuick), keyEquivalent: "6")
        quick.keyEquivalentModifierMask = [.control, .shift]
        menu.addItem(edit)
        menu.addItem(quick)
        menu.addItem(NSMenuItem(title: L("Annotate image…", "Bild annotieren…"), action: #selector(openImage), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(aiStatusItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("Open folder", "Ordner öffnen"), action: #selector(openFolder), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: L("Settings…", "Einstellungen…"), action: #selector(openSettings), keyEquivalent: ","))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        menu.addItem(NSMenuItem(title: L("Check for updates… (\(version))", "Nach Updates suchen… (\(version))"),
                                action: #selector(checkForUpdates), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("Quit x-shot", "x-shot beenden"), action: #selector(quit), keyEquivalent: "q"))
        for item in menu.items { item.target = self }
        menu.delegate = self
        statusItem.menu = menu
        updateAIStatus()
    }

    func menuWillOpen(_ menu: NSMenu) { updateAIStatus() }

    /// One line that says whether stage 4 (Apple Intelligence naming) is actually in use, and why not.
    private func updateAIStatus() {
        let title: String
        switch AINaming.status {
        case .available where Settings.aiNaming && Settings.detectContext:
            title = L("AI naming: on (Apple Intelligence)", "KI-Benennung: an (Apple Intelligence)")
        case .available:
            title = L("AI naming: off (see Settings)", "KI-Benennung: aus (siehe Einstellungen)")
        case .unavailable(let reason):
            title = L("AI naming: unavailable – ", "KI-Benennung: nicht verfügbar – ") + reason
        }
        aiStatusItem.title = title
        aiStatusItem.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        aiStatusItem.toolTip = L("Click to open Settings", "Klicken öffnet die Einstellungen")
    }

    private func registerHotKeys() {
        let edit = HotKey(keyCode: kVK_ANSI_6, modifiers: controlKey) { [weak self] in
            MainActor.assumeIsolated { self?.captureAndEdit() }
        }
        let quick = HotKey(keyCode: kVK_ANSI_6, modifiers: controlKey | shiftKey) { [weak self] in
            MainActor.assumeIsolated { self?.captureQuick() }
        }
        hotKeys = [edit, quick].compactMap { $0 }
        if hotKeys.count < 2 { NSLog("x-shot: could not register all hotkeys") }
    }

    // MARK: Capture

    @objc func captureAndEdit() { startCapture(edit: true) }
    @objc func captureQuick() { startCapture(edit: false) }

    private func startCapture(edit: Bool) {
        if recording != nil { stopRecording(); return } // the same hotkey stops a recording
        guard !capture.isActive, !startingRecording else { return }
        let front = NSWorkspace.shared.frontmostApplication

        capture.start { [weak self] result in
            guard let self else { return }
            let shot: CapturedShot
            switch result {
            case nil:
                self.restoreFocusIfIdle()
                return
            case let .video(displayID, area, first):
                self.startRecording(display: displayID, area: area, first: first, front: front, edit: edit)
                return
            case let .steps(displayID, area, first):
                self.startSteps(display: displayID, area: area, first: first, front: front, edit: edit)
                return
            case let .still(still):
                shot = still
            }
            let context = ContextDetector.initial(window: shot.window, frontApp: front)
            let doc = ShotDocument(image: shot.image, scale: shot.scale, baseName: "", isWindow: shot.isWindow)
            doc.context = context
            doc.refreshName()
            // Clipboard and file first, instantly: the capture is never lost, even if the editor is dismissed.
            Output.deliver(doc)
            if edit {
                self.openEditor(doc)
            } else {
                Feedback.shutter()
                self.restoreFocusIfIdle()
            }
            // Then name it from its context (browser URL, recognized text).
            Task {
                doc.context = await ContextDetector.enrich(context, image: shot.image)
                doc.refreshName()
                Output.rename(doc)
                self.editors.first { $0.doc === doc }?.window?.title = doc.baseName
            }
        }
    }

    // MARK: Video

    private func startRecording(display: CGDirectDisplayID, area: CGRect, first: CapturedShot,
                                front: NSRunningApplication?, edit: Bool) {
        startingRecording = true
        let date = Date()
        let context = ContextDetector.initial(window: first.window, frontApp: front)
        // Name it from the first frame while recording.
        let naming = Task { await ContextDetector.enrich(context, image: first.image) }
        // The frame is up before the stream starts: x-shot then owns an on-screen window, which is what lets
        // ScreenCaptureKit list (and exclude) it.
        let frame = RecordingFrame(globalRect: first.globalRect) { [weak self] in self?.stopRecording() }
        restoreFocusIfIdle() // hand the screen back to the app being recorded
        Task {
            defer { startingRecording = false }
            try? await Task.sleep(for: .milliseconds(50)) // let the frame reach the window server first
            do {
                let url = try Output.uniqueURL(for: Naming.baseName(date: date, context: context), ext: "mp4", in: Output.videoFolder)
                let recorder = try await ScreenRecorder.start(display: display, area: area, to: url) {
                    DispatchQueue.main.async { MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.stopRecording() } }
                }
                recording = Recording(kind: .video(recorder), frame: frame, edit: edit, date: date, naming: naming)
                showRecordingState(true)
            } catch {
                frame.orderOut(nil)
                naming.cancel()
                Alerts.show(L("Recording failed", "Aufnahme fehlgeschlagen"), error.localizedDescription)
            }
        }
    }

    // MARK: Steps

    /// Like a video, but every click in the area saves a picture into one folder (see StepRecorder).
    private func startSteps(display: CGDirectDisplayID, area: CGRect, first: CapturedShot,
                            front: NSRunningApplication?, edit: Bool) {
        startingRecording = true
        let date = Date()
        let context = ContextDetector.initial(window: first.window, frontApp: front)
        let naming = Task { await ContextDetector.enrich(context, image: first.image) }
        let frame = RecordingFrame(globalRect: first.globalRect) { [weak self] in self?.stopRecording() }
        frame.update(steps: 0)
        restoreFocusIfIdle()
        Task {
            defer { startingRecording = false }
            try? await Task.sleep(for: .milliseconds(50)) // let the frame reach the window server first
            var created: URL?
            do {
                let folder = try Output.uniqueURL(for: Naming.baseName(date: date, context: context), ext: "",
                                                  in: Output.videoFolder)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                created = folder
                let session = StepsSession(folder: folder)
                let button = statusItem.button
                session.onCount = { n in
                    frame.update(steps: n)
                    button?.title = " \(n)"
                }
                let recorder = try await StepRecorder.start(
                    display: display, area: area, globalRect: first.globalRect, scale: first.scale,
                    onStep: { step in MainActor.assumeIsolated { session.add(step) } },
                    onInterrupted: {
                        DispatchQueue.main.async { MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.stopRecording() } }
                    })
                recording = Recording(kind: .steps(recorder, session), frame: frame, edit: edit, date: date, naming: naming)
                showRecordingState(true)
            } catch {
                frame.orderOut(nil)
                naming.cancel()
                if let created { try? FileManager.default.removeItem(at: created) }
                Alerts.show(L("Recording failed", "Aufnahme fehlgeschlagen"), error.localizedDescription)
            }
        }
    }

    /// Steps done: name the folder, put the pictures on the clipboard (as files) and, with ⌃6, show them in Finder.
    private func finishSteps(_ rec: Recording, _ recorder: StepRecorder, _ session: StepsSession) async {
        let end = await recorder.stop()
        if let end, !session.isEmpty { session.add(end) } // how it ended, without a marker
        let texts = await session.finish()
        guard !session.files.isEmpty else {
            rec.naming.cancel()
            try? FileManager.default.removeItem(at: session.folder)
            Alerts.show(L("No steps", "Keine Schritte"),
                        L("Steps are recorded by clicking inside the red frame.",
                          "Schritte entstehen durch Klicks im roten Rahmen."))
            return
        }
        let context = await rec.naming.value
        session.moveFolder(to: Naming.baseName(date: rec.date, context: context))
        for (url, lines) in zip(session.files, texts) {
            var c = context
            c.ocrLines = lines
            FileMetadata.apply(c, to: url)
        }
        Output.copyFiles(session.files)
        Feedback.shutter()
        if rec.edit { NSWorkspace.shared.activateFileViewerSelecting(session.files) }
    }

    // MARK: Stop

    @objc private func stopRecordingAction() { stopRecording() }

    private func stopRecording() {
        guard let rec = recording else { return }
        recording = nil
        showRecordingState(false)
        rec.frame.orderOut(nil)
        let recorder: ScreenRecorder
        switch rec.kind {
        case let .video(video):
            recorder = video
        case let .steps(steps, session):
            Task { await finishSteps(rec, steps, session) }
            return
        }
        Task {
            guard await recorder.stop() else {
                Alerts.show(L("Recording failed", "Aufnahme fehlgeschlagen"),
                            L("Nothing was recorded.", "Es wurde nichts aufgenommen."))
                return
            }
            let context = await rec.naming.value
            let url = Output.move(recorder.url, to: Naming.baseName(date: rec.date, context: context))
            FileMetadata.apply(context, to: url)
            Output.copyFile(url)
            if rec.edit {
                openTrimmer(url, context: context)
            } else {
                Feedback.shutter()
            }
        }
    }

    /// Recording: red dot and running time in the menu bar; a click stops. Otherwise the normal menu.
    private func showRecordingState(_ on: Bool) {
        guard let button = statusItem.button else { return }
        recordingTimer?.invalidate()
        recordingTimer = nil
        if on {
            statusItem.menu = nil
            statusItem.length = NSStatusItem.variableLength
            button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: L("Stop recording", "Aufnahme stoppen"))
            button.contentTintColor = .systemRed
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(stopRecordingAction)
            button.toolTip = L("Stop recording (⌃6)", "Aufnahme stoppen (⌃6)")
            guard case .video = recording?.kind else {
                button.title = " 0" // steps: the count, updated per step
                return
            }
            button.title = " 0:00"
            recordingTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let rec = self.recording else { return }
                    let s = Int(Date().timeIntervalSince(rec.started))
                    self.statusItem.button?.title = String(format: " %d:%02d", s / 60, s % 60)
                    rec.frame.update(seconds: s)
                }
            }
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
            button.toolTip = nil
            button.action = nil
            button.contentTintColor = nil
            button.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "x-shot")
            statusItem.length = NSStatusItem.squareLength
            statusItem.menu = menu
        }
    }

    private func openTrimmer(_ url: URL, context: ShotContext) {
        let trimmer = VideoTrimController(url: url)
        trimmer.onTrimmed = { url in
            FileMetadata.apply(context, to: url) // replacing the file dropped its metadata
            Output.copyFile(url)
        }
        trimmer.onClose = { [weak self] t in
            guard let self else { return }
            self.trimmers.removeAll { $0 === t }
            self.restoreFocusIfIdle()
        }
        trimmers.append(trimmer)
        // x-shot hid itself while recording, to hand the focus back: a hidden app shows no windows.
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        trimmer.show()
    }

    // MARK: Editor

    private func openEditor(_ doc: ShotDocument) {
        let editor = EditorWindowController(doc: doc)
        editor.onClose = { [weak self] e in
            guard let self else { return }
            self.editors.removeAll { $0 === e }
            self.restoreFocusIfIdle()
        }
        editors.append(editor)
        NSApp.activate(ignoringOtherApps: true)
        editor.showWindow(nil)
        editor.window?.makeKeyAndOrderFront(nil)
        editor.window?.makeFirstResponder(editor.canvas)
    }

    private func openEditor(file url: URL) {
        guard let doc = ShotDocument.load(url: url) else {
            Alerts.show(L("Could not open image", "Bild konnte nicht geöffnet werden"), url.path)
            return
        }
        openEditor(doc)
    }

    /// Hand focus back to the previous app so ⌘V works right away.
    private func restoreFocusIfIdle() {
        let busy = !editors.isEmpty || !trimmers.isEmpty || (settingsWindow?.isVisible ?? false)
        if !busy { NSApp.hide(nil) }
    }

    // MARK: Menu actions

    @objc private func openImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openEditor(file: url)
    }

    @objc private func openFolder() {
        let url = Settings.saveFolder
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            window.title = L("x-shot Settings", "x-shot Einstellungen")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// No update check in the app (it has no network code): the browser shows the latest release instead.
    @objc private func checkForUpdates() {
        NSWorkspace.shared.open(URL(string: "https://github.com/WalBeh/x-shot/releases/latest")!)
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

// MARK: - Small helpers

@MainActor
enum MainMenu {
    /// Invisible for a menu-bar app, but it routes ⌘Z/⌘C/⌘V/⌘W while a window is active.
    static func install() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        appItem.submenu = NSMenu(title: "x-shot")
        main.addItem(appItem)

        let edit = NSMenu(title: L("Edit", "Bearbeiten"))
        edit.addItem(withTitle: L("Undo", "Widerrufen"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: L("Redo", "Wiederholen"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Cut", "Ausschneiden"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Copy", "Kopieren"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Paste", "Einsetzen"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Select All", "Alles auswählen"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(editItem)

        let window = NSMenu(title: L("Window", "Fenster"))
        window.addItem(withTitle: L("Close", "Schließen"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let windowItem = NSMenuItem()
        windowItem.submenu = window
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }
}

@MainActor
enum Alerts {
    static func show(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

enum Feedback {
    private static let shutterPath = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"

    static func shutter() {
        if FileManager.default.fileExists(atPath: shutterPath) {
            NSSound(contentsOfFile: shutterPath, byReference: true)?.play()
        }
    }
}
