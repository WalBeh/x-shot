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
    private var settingsWindow: NSWindow?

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

        let menu = NSMenu()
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
        guard !capture.isActive else { return }
        let front = NSWorkspace.shared.frontmostApplication

        capture.start { [weak self] shot in
            guard let self else { return }
            guard let shot else { self.restoreFocusIfIdle(); return }
            let date = Date()
            let context = ContextDetector.initial(window: shot.window, frontApp: front)
            let doc = ShotDocument(image: shot.image, scale: shot.scale,
                                   baseName: Naming.baseName(date: date, context: context), isWindow: shot.isWindow)
            doc.context = context
            // Clipboard first, instantly: the capture is never lost, even if the editor is dismissed.
            Output.copy(doc)
            if edit {
                self.openEditor(doc)
            } else {
                Feedback.shutter()
                self.restoreFocusIfIdle()
            }
            // Then name it from its context (browser URL, recognized text) and save.
            Task {
                let enriched = await ContextDetector.enrich(context, image: shot.image)
                doc.context = enriched
                doc.baseName = Naming.baseName(date: date, context: enriched)
                if doc.fileURL != nil { Output.rename(doc) } else { Output.save(doc) }
                self.editors.first { $0.doc === doc }?.window?.title = doc.baseName
            }
        }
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
        let busy = !editors.isEmpty || (settingsWindow?.isVisible ?? false)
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
