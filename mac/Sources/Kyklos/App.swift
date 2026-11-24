import AppKit
import ServiceManagement

enum Version { static let string = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev" }

/// Hält Konfiguration, Rad, Menüleisten-Symbol und Einrichtung zusammen.
@MainActor
final class AppHost: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var config = Config()
    private var overlay: Overlay!
    private var status: NSStatusItem!
    private var pauseItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var setup: SetupWindow?
    private var settings: SettingsWindow?
    private var saveTimer: Timer?
    private var dirty = false
    private var watch: Timer?
    private var fileStamp: Date?
    private var waitingForPermission: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        // Läuft schon eine Kyklos-Instanz, nur diese nach vorn holen.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != NSRunningApplication.current }) {
            NSApp.terminate(nil)
            return
        }
        Icons.load()
        KeyMap.refreshLayout()
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"),
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                KeyMap.refreshLayout()
                self?.applyBindings()
            }
        }

        let (cfg, created, problem) = ConfigStore.load()
        config = cfg
        overlay = Overlay(host: self)
        let hook = InputHook.shared
        hook.onTriggerDown = { [weak self] b in self?.triggerDown(b) }
        hook.onTriggerUp = { [weak self] in self?.overlay.onTriggerUp() }
        hook.onRepress = { [weak self] in self?.overlay.onRepress() }
        hook.onClick = { [weak self] in self?.overlay.onClick() }
        hook.onCancel = { [weak self] in self?.overlay.cancel() }
        applyBindings()
        buildStatusItem()
        buildMainMenu()

        if created { save() }
        // Beim ersten Start aus dem Programme-Ordner: Kyklos soll die ganze Zeit laufen – also bei der Anmeldung
        // starten. Nur einmal, damit ein bewusstes Abschalten im Menü gilt.
        let d = UserDefaults.standard
        if !d.bool(forKey: "autostartEingerichtet") && Bundle.main.bundlePath.hasPrefix("/Applications/") {
            setLoginItem(true)
            d.set(true, forKey: "autostartEingerichtet")
        }
        fileStamp = modified()
        watch = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadIfChanged() }
        }
        if let p = problem { Alerts.warn("Kyklos", p) }

        // Beim Start mit --bildschirm-freigabe: gleich unter „Aufnahme von Bildschirm & Systemaudio“ eintragen.
        if CommandLine.arguments.contains("--bildschirm-freigabe") { ScreenShot.requestAccess() }
        if hook.start() {
            if created { showSettings() }
        } else {
            showSetup()
            waitForPermission()
        }
    }

    // ---------------------------------------------------------------- Auslöser

    private func triggerDown(_ b: InputHook.Binding) {
        guard let w = config.wheels.first(where: { $0.id == b.wheelId }) else { InputHook.shared.endSession(); return }
        overlay.open(w)
    }

    func run(_ a: ActionDef, origin: Slot?) {
        ActionRunner.enqueue(a, config.settings, origin: origin)
    }

    func applyBindings() {
        var list: [InputHook.Binding] = []
        for w in config.wheels {
            let apps = w.apps.filter { !$0.isEmpty }
            for t in w.triggers {
                if t.mouse { list.append(.init(trigger: t, macCode: t.code, wheelId: w.id, apps: apps)) }
                else if let code = KeyMap.macCode(t.code) { list.append(.init(trigger: t, macCode: code, wheelId: w.id, apps: apps)) }
            }
        }
        InputHook.shared.setBindings(list)
    }

    /// Wartet, bis die Berechtigung erteilt ist, und richtet dann den Auslöser ein – ohne Neustart.
    private func waitForPermission() {
        waitingForPermission?.invalidate()
        waitingForPermission = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard Accessibility.trusted, InputHook.shared.start() else { return }
                t.invalidate()
                self?.waitingForPermission = nil
                self?.setup?.update()
            }
        }
    }

    // ---------------------------------------------------------------- Konfiguration

    private func modified() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: ConfigStore.path.path))?[.modificationDate] as? Date
    }

    func save() {
        saveTimer?.invalidate()
        saveTimer = nil
        do {
            try ConfigStore.save(config)
            fileStamp = modified()
            dirty = false
            settings?.saved()
        } catch {
            Alerts.warn("Die Konfiguration lässt sich nicht speichern", error.localizedDescription + "\n\nDatei: " + ConfigStore.path.path)
        }
    }

    /// Nach jeder Änderung in den Einstellungen: Auslöser sofort übernehmen, Datei kurz darauf schreiben.
    func configChanged() {
        applyBindings()
        dirty = true
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    func saveNow() { if dirty { save() } }

    /// Ersetzt die ganze Konfiguration (Import); die bisherige wird auf Wunsch daneben gesichert.
    func replaceConfig(_ c: Config, backup: Bool) {
        if backup {
            let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
            try? FileManager.default.copyItem(at: ConfigStore.path, to: ConfigStore.dir.appendingPathComponent("Kyklos.json.vorher-" + f.string(from: Date())))
        }
        config = c
        applyBindings()
        save()
        settings?.reload()
    }

    /// Wird die Datei von außen geändert (Texteditor, Kopie vom Windows-PC), gilt sie sofort.
    private func reloadIfChanged() {
        let m = modified()
        guard m != fileStamp else { return }
        fileStamp = m
        guard m != nil else { return }
        do {
            let c = try ConfigStore.read(ConfigStore.path)
            if c.wheels.isEmpty { return }
            config = c
            applyBindings()
            settings?.reload()
        } catch {
            NSLog("Kyklos: Konfiguration nicht lesbar: \(error)")
        }
    }

    // ---------------------------------------------------------------- Menüleiste

    private func buildStatusItem() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = Logo.menuBarImage()
        status.button?.toolTip = "Kyklos"
        let m = NSMenu()
        m.delegate = self
        m.addItem(withTitle: "Kyklos \(Version.string)", action: nil, keyEquivalent: "").isEnabled = false
        m.addItem(.separator())
        m.addItem(withTitle: "Einstellungen …", action: #selector(showSettingsAction), keyEquivalent: ",").target = self
        m.addItem(withTitle: "Einrichtung und Hilfe …", action: #selector(showSetupAction), keyEquivalent: "").target = self
        m.addItem(.separator())
        pauseItem = m.addItem(withTitle: "Pausieren", action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        loginItem = m.addItem(withTitle: "Beim Anmelden starten", action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Kyklos beenden", action: #selector(quitAction), keyEquivalent: "q").target = self
        status.menu = m
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        pauseItem.state = InputHook.shared.paused ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func togglePause() {
        let p = !InputHook.shared.paused
        InputHook.shared.paused = p
        status.button?.appearsDisabled = p
        status.button?.toolTip = p ? "Kyklos (pausiert)" : "Kyklos"
    }

    @objc private func toggleLogin() { setLoginItem(SMAppService.mainApp.status != .enabled) }

    func setLoginItem(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Kyklos: Anmeldeobjekt: \(error)")
        }
    }

    @objc private func showSetupAction() { showSetup() }
    @objc private func showSettingsAction() { showSettings() }
    @objc private func quitAction() { quit() }

    func showSettings() {
        setup?.closeIfReady()
        if settings == nil { settings = SettingsWindow(host: self) }
        settings?.show()
    }

    /// Das Programm-Menü, solange die Einstellungen offen sind – vor allem „Bearbeiten“, sonst gingen ⌘C, ⌘V und ⌘Z in
    /// den Textfeldern nicht.
    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let app = NSMenu(title: "Kyklos")
        app.addItem(withTitle: "Über Kyklos", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Einstellungen …", action: #selector(showSettingsAction), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Fenster schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Kyklos beenden", action: #selector(quitAction), keyEquivalent: "q").target = self
        appItem.submenu = app
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Bearbeiten")
        edit.addItem(withTitle: "Widerrufen", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Wiederholen", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Ausschneiden", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Einsetzen", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Alles auswählen", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func showSetup() {
        if setup == nil { setup = SetupWindow(host: self) }
        setup?.show()
        if !InputHook.shared.installed { waitForPermission() }
    }

    func triggerHint() -> String {
        let t = config.wheels.compactMap { $0.triggers.first?.display() }
        return t.first ?? "Taste ^"
    }

    func quit() {
        saveNow()
        NSApp.terminate(nil)
    }
}

/// Erklärt die einmalige Freigabe und zeigt, ob alles bereit ist.
@MainActor
final class SetupWindow: NSObject, NSWindowDelegate {
    private let win: NSWindow
    private let statusIcon = NSImageView()
    private let statusText = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "Systemeinstellungen öffnen", target: nil, action: nil)
    private weak var host: AppHost?
    private var poll: Timer?

    init(host: AppHost) {
        self.host = host
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420), styleMask: [.titled, .closable],
                       backing: .buffered, defer: false)
        super.init()
        win.title = "Kyklos einrichten"
        win.isReleasedWhenClosed = false
        win.delegate = self

        let logo = NSImageView(image: Logo.image(size: 96))
        let title = NSTextField(labelWithString: "Kyklos")
        title.font = .systemFont(ofSize: 26, weight: .semibold)
        let sub = NSTextField(wrappingLabelWithString: "Taste halten, Maus in eine Richtung bewegen, loslassen – und der Text steht im Feld, in dem der Cursor war.")
        sub.textColor = .secondaryLabelColor
        sub.preferredMaxLayoutWidth = 360

        statusText.font = .systemFont(ofSize: 14, weight: .semibold)
        statusText.preferredMaxLayoutWidth = 440
        detail.preferredMaxLayoutWidth = 440
        detail.font = .systemFont(ofSize: 13)
        button.bezelStyle = .rounded
        button.keyEquivalent = "\r"
        button.target = self
        button.action = #selector(grant)

        let head = NSStackView(views: [logo, NSStackView(views: [title, sub])])
        (head.views[1] as! NSStackView).orientation = .vertical
        (head.views[1] as! NSStackView).alignment = .leading
        head.spacing = 16
        head.alignment = .centerY
        let row = NSStackView(views: [statusIcon, statusText])
        row.spacing = 8
        let stack = NSStackView(views: [head, row, detail, button])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 28, bottom: 24, right: 28)
        stack.setCustomSpacing(24, after: head)
        win.contentView = stack
        update()
    }

    func show() {
        update()
        NSApp.activate(ignoringOtherApps: true)
        win.center()
        win.makeKeyAndOrderFront(nil)
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
    }

    func windowWillClose(_ n: Notification) { poll?.invalidate(); poll = nil }

    func update() {
        let ready = InputHook.shared.installed
        let hint = host?.triggerHint() ?? "Taste ^"
        statusIcon.image = NSImage(systemSymbolName: ready ? "checkmark.circle.fill" : "exclamationmark.circle.fill", accessibilityDescription: nil)
        statusIcon.contentTintColor = ready ? .systemGreen : .systemOrange
        if ready {
            statusText.stringValue = "Kyklos ist bereit."
            detail.stringValue = "In ein Textfeld klicken, \(hint) halten – das Rad erscheint am Mauszeiger. Maus in Richtung eines Segments bewegen und loslassen. In der Mitte loslassen, Esc oder Rechtsklick bricht ab.\n\n" +
                "Kyklos sitzt oben rechts in der Menüleiste (das kleine Rad-Symbol) und startet bei der Anmeldung automatisch. Dort öffnest du auch die Einstellungen (⌘,)."
            button.title = "Einstellungen öffnen"
            button.action = #selector(openSettings)
        } else {
            statusText.stringValue = "Noch eine Freigabe nötig: Bedienungshilfen"
            detail.stringValue = "Damit Kyklos merkt, dass du \(hint) hältst, und den Text einfügen darf, muss macOS das einmal erlauben.\n\n" +
                "1. Auf „Systemeinstellungen öffnen“ klicken.\n" +
                "2. Unter „Datenschutz & Sicherheit › Bedienungshilfen“ den Schalter neben „Kyklos“ einschalten (eventuell mit deinem Mac-Passwort bestätigen).\n" +
                "3. Fertig – dieses Fenster merkt es von selbst.\n\n" +
                "Kyklos liest nur mit, ob der Auslöser gedrückt ist, und speichert oder versendet nichts."
            button.title = "Systemeinstellungen öffnen"
            button.action = #selector(grant)
        }
    }

    @objc private func grant() {
        Accessibility.prompt()
        Accessibility.openSettings()
    }

    @objc private func openSettings() {
        win.close()
        host?.showSettings()
    }

    /// Ist alles bereit, braucht es das Einrichtungsfenster neben den Einstellungen nicht mehr.
    func closeIfReady() { if InputHook.shared.installed { win.close() } }
}

/// Das Rad in klein: Graphit-Scheibe, vier Tasten, die obere leuchtet orange – wie das Windows-Symbol.
enum Logo {
    static func draw(_ ctx: CGContext, size: CGFloat, inset: CGFloat = 0, template: Bool = false) {
        let tiny = size <= 24
        let outer: CGFloat = 124, rim: CGFloat = tiny ? 12 : 9, inner: CGFloat = tiny ? 44 : 50, gap: CGFloat = tiny ? 22 : 13, corner: CGFloat = tiny ? 6 : 11
        ctx.saveGState()
        let s = (size - 2 * inset) / 256
        ctx.translateBy(x: size / 2, y: size / 2)
        ctx.scaleBy(x: s, y: -s)
        if !template {
            ctx.setFillColor(hexColor("#15161A")!.cgColor)
            ctx.fillEllipse(in: CGRect(x: -outer, y: -outer, width: 2 * outer, height: 2 * outer))
        }
        for i in 0..<4 {
            let mid = -CGFloat.pi / 2 + CGFloat(i) * .pi / 2
            let g = WheelView.buildKey(rIn: inner, rOut: outer - rim, a0: mid - .pi / 4, a1: mid + .pi / 4, gap: gap, corner: corner)
            let c: NSColor = template ? NSColor(white: 0, alpha: i == 0 ? 1 : 0.5) : (i == 0 ? hexColor("#FF8A3D")! : hexColor("#3A3D45")!)
            ctx.addPath(g)
            ctx.setFillColor(c.cgColor)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    static func image(size: CGFloat, inset: CGFloat = 0) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            if let ctx = NSGraphicsContext.current?.cgContext { draw(ctx, size: size, inset: inset) }
            return true
        }
    }

    /// Schwarz-weiß, passt sich hellem und dunklem Menübalken an.
    static func menuBarImage() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            if let ctx = NSGraphicsContext.current?.cgContext { draw(ctx, size: 18, inset: 0.5, template: true) }
            return true
        }
        img.isTemplate = true
        return img
    }
}
