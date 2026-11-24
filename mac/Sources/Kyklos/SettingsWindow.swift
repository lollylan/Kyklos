import AppKit

/// Das Rad als anklickbare Vorschau: Segment wählen, doppelklicken (Unterrad öffnen), ziehen (zwei Segmente tauschen),
/// ⌘C / ⌘V kopieren und setzen Segmente ein.
final class EditWheelView: WheelView {
    var onSelect: ((Int) -> Void)?
    var onEnter: ((Int) -> Void)?
    var onSwap: ((Int, Int) -> Void)?
    var onCopy: (() -> Void)?
    var onPaste: (() -> Void)?
    private var dragFrom = -1

    static let previewPad: CGFloat = 46

    override var acceptsFirstResponder: Bool { true }

    func fit() {
        let need = 2 * (outer + EditWheelView.previewPad)
        scale = max(0.4, min(1, min(bounds.width, bounds.height) / need))
        refresh()
    }

    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        fit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    private func index(_ e: NSEvent) -> Int { hitTest(at: convert(e.locationInWindow, from: nil)) }

    override func mouseMoved(with e: NSEvent) {
        let i = max(-1, index(e))
        if i != hover { hover = i; refresh() }
    }

    override func mouseExited(with e: NSEvent) { hover = -1; refresh() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseDown(with e: NSEvent) {
        let i = index(e)
        guard i >= 0 else { return }
        window?.makeFirstResponder(self)
        onSelect?(i)
        if e.clickCount == 2 { onEnter?(i); dragFrom = -1 } else { dragFrom = i }
    }

    override func mouseUp(with e: NSEvent) {
        let from = dragFrom, to = index(e)
        dragFrom = -1
        if from >= 0 && to >= 0 && to != from { onSwap?(from, to) }
    }

    @objc func copy(_ sender: Any?) { onCopy?() }
    @objc func paste(_ sender: Any?) { onPaste?() }
}

/// Eine Zeile der Radliste in der Seitenleiste.
final class WheelRow: NSView {
    var onClick: (() -> Void)?
    var selected = false { didSet { needsDisplay = true } }

    init(name: String, detail: String) {
        super.init(frame: .zero)
        let n = UI.label(name.trimmingCharacters(in: .whitespaces).isEmpty ? "Ohne Namen" : name, weight: .semibold)
        let d = UI.label(detail, size: 11.5, color: .secondaryLabelColor)
        pin(UI.vstack([n, d], spacing: 2), NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ r: NSRect) {
        guard selected else { return }
        NSColor.controlBackgroundColor.setFill()
        let p = NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7)
        p.fill()
        NSColor.separatorColor.setStroke()
        p.lineWidth = 0.5
        p.stroke()
    }

    override func mouseDown(with e: NSEvent) { onClick?() }
}

/// Die Einstellungen – derselbe Aufbau wie unter Windows (src/SettingsWindow.cs): links die Räder, in der Mitte das
/// Rad zum Anklicken, rechts das gewählte Segment. Alles wird sofort gespeichert und gilt sofort.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    let host: AppHost
    let win: NSWindow
    var cfg: Config { host.config }

    var wheel: Wheel!
    var trail: [Slot] = []      // geöffnete Unterräder, das innerste zuletzt
    var sel = 0
    var recBtn: NSButton?
    var recOld = ""
    var recBar: RecordBar?
    private var ticker: Timer?
    private var lastTick = Date()

    var slots: [Slot] {
        get { trail.last?.action.slots ?? wheel.slots }
        set { if let f = trail.last { f.action.slots = newValue } else { wheel.slots = newValue } }
    }
    var cur: Slot { slots[min(sel, slots.count - 1)] }

    // Seitenleiste
    let wheelList = UI.vstack([], spacing: 2)
    let status = UI.help("Änderungen werden sofort gespeichert.")
    var generalBtn: CButton!

    // Mitte
    let right = NSView()
    let editor = NSView()
    var generalView: NSView?
    let nameField = CField("", placeholder: "Name des Rads")
    var deleteBtn: CButton!
    var triggerBtn: CButton!
    var addTrigger2: CButton!
    var trigger2Btn: CButton!
    var trigger2Group: NSStackView!
    let countLabel = UI.label("", color: .secondaryLabelColor)
    var addSlotBtn: CButton!
    let scopeHost = UI.vstack([], spacing: 6, fill: false)
    let triggerNote = UI.help("")
    let scopeNote = UI.help("")
    let crumbs = UI.hstack([], spacing: 2)
    let preview = EditWheelView(frame: .zero)
    let usageHint = UI.wrap("", size: 13)

    // Inspektor
    let inspector = UI.vstack([], spacing: 8)
    var inspectorScroll: NSScrollView!
    var testBtn: CButton!
    var removeBtn: CButton!
    var slotTitle: NSTextField?
    var iconButton: NSButton?

    init(host: AppHost) {
        self.host = host
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1220, height: 800),
                       styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        win.title = "Kyklos"
        win.minSize = NSSize(width: 1080, height: 660)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.setFrameAutosaveName("KyklosEinstellungen")
        build()
        selectWheel(cfg.wheels[0])
        win.initialFirstResponder = preview
    }

    func show() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if !win.isVisible && !win.setFrameUsingName("KyklosEinstellungen") { win.center() }
        win.makeKeyAndOrderFront(nil)
        updateTicker()
    }

    /// Aussehen mit Bewegung (Auge, Lichter, Schnee) brauchen auch in der Vorschau laufende Bilder – nur solange das
    /// Fenster offen ist. Das Auge folgt dem Zeiger überall im Fenster.
    func updateTicker() {
        let want = preview.skin.animated && win.isVisible
        if want == (ticker != nil) { return }
        ticker?.invalidate()
        ticker = nil
        guard want else { return }
        lastTick = Date()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self, !self.win.isMiniaturized, !self.editor.isHidden else { return }
                let now = Date(), dt = min(0.05, now.timeIntervalSince(self.lastTick))
                self.lastTick = now
                let m = self.preview.convert(self.win.mouseLocationOutsideOfEventStream, from: nil)
                self.preview.gazeTarget = CGPoint(x: (m.x - self.preview.bounds.midX) / self.preview.scale, y: (m.y - self.preview.bounds.midY) / self.preview.scale)
                if self.preview.tick(dt) { self.preview.needsDisplay = true }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    func windowWillClose(_ n: Notification) {
        ticker?.invalidate()
        ticker = nil
        cancelRecord()
        host.saveNow()
        // Ohne offenes Fenster gehört Kyklos nur in die Menüleiste, nicht ins Dock.
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }

    func touch() { host.configChanged() }

    func saved() {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        status.stringValue = "Gespeichert um \(f.string(from: Date())) Uhr."
    }

    /// Die Konfiguration wurde von außen ersetzt (Import, Datei geändert).
    func reload() {
        cancelRecord()
        rebuildWheelList()
        if generalView != nil { loadGeneral() }
        selectWheel(cfg.wheels.first(where: { $0.id == wheel?.id }) ?? cfg.wheels[0])
    }

    // ---------------------------------------------------------------- Aufbau

    private func build() {
        let root = NSView()
        win.contentView = root

        let side = NSVisualEffectView()
        side.material = .sidebar
        side.blendingMode = .behindWindow
        side.translatesAutoresizingMaskIntoConstraints = false
        right.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(side)
        root.addSubview(right)
        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            side.topAnchor.constraint(equalTo: root.topAnchor),
            side.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            side.widthAnchor.constraint(equalToConstant: 236),
            right.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            right.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            right.topAnchor.constraint(equalTo: root.topAnchor),
            right.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        buildSidebar(side)
        buildEditor()
        right.pin(editor)
    }

    private func buildSidebar(_ side: NSView) {
        let title = UI.group("RÄDER")
        let add = CButton.ghost("Rad hinzufügen", symbol: "plus") { [weak self] in self?.addWheel() }
        let imp = CButton.ghost("Rad importieren …", symbol: "square.and.arrow.down") { [weak self] in self?.importAdd() }
        imp.toolTip = "Fügt die Räder aus einer Kyklos-Datei hinzu. Die vorhandenen Räder bleiben erhalten."
        let web = CButton.ghost("Räder aus dem Internet …", symbol: "globe") { [weak self] in
            guard let self = self else { return }
            self.cancelRecord()
            Gallery.show(skin: Skin.get(self.cfg.settings.skin)) { [weak self] wheels in self?.addWheels(wheels) ?? 0 }
        }
        web.toolTip = "Zeigt Räder anderer Anwender aus dem Internet, die sich mit einem Klick hinzufügen lassen."
        let list = UI.vstack([wheelList, UI.vstack([add, imp, web], spacing: 2, fill: false)], spacing: 6)
        let scroll = scrolling(list, insets: NSEdgeInsets(top: 0, left: 0, bottom: 8, right: 0))
        generalBtn = CButton.ghost("Allgemein", symbol: "gearshape") { [weak self] in self?.showGeneral() }
        let bottom = UI.vstack([generalBtn, status], spacing: 8, fill: false)
        status.preferredMaxLayoutWidth = 200
        for v in [title, scroll, bottom] { v.translatesAutoresizingMaskIntoConstraints = false; side.addSubview(v) }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: side.topAnchor, constant: 40),
            title.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 22),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -12),
            bottom.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 16),
            bottom.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -16),
            bottom.bottomAnchor.constraint(equalTo: side.bottomAnchor, constant: -16)
        ])
    }

    private func buildEditor() {
        // Kopf: Name, Knöpfe, Auslöser, Segmente, Programme.
        nameField.font = .systemFont(ofSize: 22, weight: .semibold)
        nameField.isBordered = false
        nameField.drawsBackground = false
        nameField.focusRingType = .none
        nameField.onChange = { [weak self] s in
            guard let self = self else { return }
            self.wheel.name = String(s.prefix(40))
            self.rebuildWheelList()
            if self.trail.isEmpty { self.loadPreview() }
            self.buildCrumbs()
            self.touch()
        }
        let export = CButton.ghost("Exportieren …") { [weak self] in self?.exportOne() }
        export.toolTip = "Speichert nur dieses Rad als Datei – zum Weitergeben oder Sichern."
        let clone = CButton.ghost("Rad duplizieren") { [weak self] in self?.cloneWheel() }
        clone.toolTip = "Legt eine Kopie mit allen Segmenten an – ohne Auslöser, damit sie eine eigene Taste bekommt."
        deleteBtn = CButton.ghost("Rad löschen") { [weak self] in
            guard let self = self else { return }
            self.confirm(self.deleteBtn, "Wirklich löschen?") { self.deleteWheel() }
        }
        let head = UI.hstack([nameField, UI.spacer(), export, clone, deleteBtn], spacing: 6)

        triggerBtn = CButton("") { [weak self] in
            guard let self = self else { return }
            self.record(self.triggerBtn, allowMouse: true) { self.setTrigger($0, second: false) }
        }
        triggerBtn.toolTip = "Anklicken, dann die Taste, Tastenkombination oder Maus-Seitentaste drücken, die das Rad öffnen soll"
        triggerBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        addTrigger2 = CButton.ghost("Zweiter Auslöser", symbol: "plus") { [weak self] in
            guard let self = self else { return }
            self.record(self.addTrigger2, allowMouse: true) { self.setTrigger($0, second: true) }
        }
        addTrigger2.toolTip = "Eine weitere Taste oder Kombination festlegen, die dasselbe Rad öffnet"
        trigger2Btn = CButton("") { [weak self] in
            guard let self = self else { return }
            self.record(self.trigger2Btn, allowMouse: true) { self.setTrigger($0, second: true) }
        }
        trigger2Btn.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        let clear2 = CButton.icon("xmark", tip: "Zweiten Auslöser entfernen") { [weak self] in
            self?.cancelRecord()
            self?.setTrigger(Chord(), second: true)
        }
        trigger2Group = UI.hstack([UI.label("oder", color: .secondaryLabelColor), trigger2Btn, clear2], spacing: 8)
        addSlotBtn = CButton("Segment", symbol: "plus") { [weak self] in self?.addSlot() }
        let triggers = UI.hstack([UI.label("Auslöser", color: .secondaryLabelColor), triggerBtn, addTrigger2, trigger2Group,
                                  NSView(), countLabel, addSlotBtn], spacing: 8)
        triggers.setCustomSpacing(28, after: trigger2Group)
        triggers.setCustomSpacing(28, after: addTrigger2)

        let scopeLabel = UI.label("Gilt in", color: .secondaryLabelColor)
        let scopeRow = NSStackView(views: [scopeLabel, scopeHost])
        scopeRow.orientation = .horizontal
        scopeRow.alignment = .firstBaseline
        scopeRow.spacing = 12
        triggerNote.textColor = .systemRed

        let top = UI.vstack([head, triggers, scopeRow, triggerNote, scopeNote], spacing: 12)
        top.setCustomSpacing(4, after: scopeRow)

        // Vorschau mit Brotkrumen für Unterräder.
        preview.editMode = true
        preview.onSelect = { [weak self] i in self?.selectSlot(i) }
        preview.onEnter = { [weak self] i in
            guard let self = self, self.slots[i].action.type == .folder else { return }
            self.enterFolder(self.slots[i])
        }
        preview.onSwap = { [weak self] a, b in
            guard let self = self else { return }
            var s = self.slots
            s.swapAt(a, b)
            self.slots = s
            self.sel = b
            self.loadStage(); self.loadInspector(); self.touch()
        }
        preview.onCopy = { [weak self] in self?.copySlot() }
        preview.onPaste = { [weak self] in self?.pasteSlot() }
        preview.skin = Skin.get(cfg.settings.skin)

        usageHint.alignment = .center
        let help = UI.help("Segment anklicken, um es zu bearbeiten. Ziehen vertauscht zwei Segmente, ⌘C und ⌘V kopieren eins.")
        help.alignment = .center
        let foot = UI.vstack([usageHint, help], spacing: 4)

        let center = BackgroundView()
        for v in [top, preview, crumbs, foot] { v.translatesAutoresizingMaskIntoConstraints = false; center.addSubview(v) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: center.topAnchor, constant: 22),
            top.leadingAnchor.constraint(equalTo: center.leadingAnchor, constant: 30),
            top.trailingAnchor.constraint(equalTo: center.trailingAnchor, constant: -26),
            preview.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 6),
            preview.leadingAnchor.constraint(equalTo: center.leadingAnchor, constant: 12),
            preview.trailingAnchor.constraint(equalTo: center.trailingAnchor, constant: -12),
            preview.bottomAnchor.constraint(equalTo: foot.topAnchor, constant: -6),
            crumbs.topAnchor.constraint(equalTo: preview.topAnchor, constant: 8),
            crumbs.leadingAnchor.constraint(equalTo: center.leadingAnchor, constant: 26),
            foot.leadingAnchor.constraint(equalTo: center.leadingAnchor, constant: 30),
            foot.trailingAnchor.constraint(equalTo: center.trailingAnchor, constant: -30),
            foot.bottomAnchor.constraint(equalTo: center.bottomAnchor, constant: -18)
        ])

        // Inspektor rechts.
        let panel = BackgroundView()
        panel.color = .controlBackgroundColor
        inspectorScroll = scrolling(inspector, insets: NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24))
        testBtn = CButton("Aktion testen") { [weak self] in self?.testAction() }
        testBtn.keyEquivalent = ""
        testBtn.bezelColor = .controlAccentColor
        testBtn.toolTip = "Startet nach 3 Sekunden – klicke in dieser Zeit in das Zielfeld"
        removeBtn = CButton.ghost("Segment entfernen") { [weak self] in self?.removeSlot() }
        let bar = UI.hstack([testBtn, UI.spacer(), removeBtn])
        let line = UI.separator()
        let vline = UI.separator()
        for v in [inspectorScroll!, line, bar, vline] { v.translatesAutoresizingMaskIntoConstraints = false; panel.addSubview(v) }
        NSLayoutConstraint.activate([
            vline.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            vline.topAnchor.constraint(equalTo: panel.topAnchor),
            vline.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            vline.widthAnchor.constraint(equalToConstant: 1),
            inspectorScroll.topAnchor.constraint(equalTo: panel.topAnchor),
            inspectorScroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 1),
            inspectorScroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            inspectorScroll.bottomAnchor.constraint(equalTo: line.topAnchor),
            line.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            bar.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 12),
            bar.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 24),
            bar.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -24),
            bar.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -14)
        ])

        for v in [center, panel] { v.translatesAutoresizingMaskIntoConstraints = false; editor.addSubview(v) }
        NSLayoutConstraint.activate([
            center.leadingAnchor.constraint(equalTo: editor.leadingAnchor),
            center.topAnchor.constraint(equalTo: editor.topAnchor),
            center.bottomAnchor.constraint(equalTo: editor.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: center.trailingAnchor),
            panel.trailingAnchor.constraint(equalTo: editor.trailingAnchor),
            panel.topAnchor.constraint(equalTo: editor.topAnchor),
            panel.bottomAnchor.constraint(equalTo: editor.bottomAnchor),
            panel.widthAnchor.constraint(equalToConstant: 396)
        ])
    }

    // ---------------------------------------------------------------- Räder

    func rebuildWheelList() {
        wheelList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for w in cfg.wheels {
            let detail = (w.hasTrigger ? w.triggerDisplay() + " halten" : "Kein Auslöser") + (w.everywhere ? "" : " · nur in " + w.appsDisplay())
            let row = WheelRow(name: w.name, detail: detail)
            row.selected = generalView == nil && w === wheel
            row.onClick = { [weak self] in
                self?.showEditor()
                self?.selectWheel(w)
            }
            wheelList.addArrangedSubview(row)
        }
    }

    func selectWheel(_ w: Wheel) {
        cancelRecord()
        wheel = w
        trail = []
        sel = 0
        rebuildWheelList()
        buildScope()
        loadStage()
        loadInspector()
    }

    private func addWheel() {
        let w = Wheel()
        w.name = "Neues Rad"
        w.slots = (0..<6).map { _ in Slot() }
        cfg.wheels.append(w)
        showEditor()
        selectWheel(w)
        touch()
        win.makeFirstResponder(nameField)
        nameField.currentEditor()?.selectAll(nil)
    }

    private func cloneWheel() {
        cancelRecord()
        let copy = wheel.copy()
        copy.id = Wheel().id
        let name = wheel.name.trimmingCharacters(in: .whitespaces)
        copy.name = String(name.prefix(32)).trimmingCharacters(in: .whitespaces) + " (Kopie)"
        // Dieselbe Taste würde zwei Räder öffnen wollen – die Kopie bekommt ihre eigene.
        copy.trigger = Chord()
        copy.trigger2 = Chord()
        let i = cfg.wheels.firstIndex { $0 === wheel } ?? cfg.wheels.count - 1
        cfg.wheels.insert(copy, at: i + 1)
        selectWheel(copy)
        touch()
        win.makeFirstResponder(nameField)
        nameField.currentEditor()?.selectAll(nil)
    }

    private func deleteWheel() {
        guard cfg.wheels.count > 1, let i = cfg.wheels.firstIndex(where: { $0 === wheel }) else { return }
        cfg.wheels.remove(at: i)
        selectWheel(cfg.wheels[max(0, min(i, cfg.wheels.count - 1))])
        touch()
    }

    func showEditor() {
        guard let g = generalView else { return }
        g.removeFromSuperview()
        generalView = nil
        editor.isHidden = false
        generalBtn.state = .off
        rebuildWheelList()
    }

    func showGeneral() {
        cancelRecord()
        if generalView == nil {
            let g = buildGeneral()
            right.pin(g)
            generalView = g
        }
        editor.isHidden = true
        rebuildWheelList()
    }

    func loadPreview() {
        preview.selected = sel
        let title = trail.last?.displayLabel ?? wheel.name
        preview.setContent(slots, title: title, hint: "Segment anklicken")
        preview.fit()
    }

    func loadStage() {
        if nameField.stringValue != wheel.name { nameField.stringValue = wheel.name }
        triggerBtn.title = wheel.trigger.isEmpty ? "Taste festlegen" : wheel.trigger.display()
        let second = !wheel.trigger2.isEmpty
        trigger2Btn.title = wheel.trigger2.display()
        trigger2Group.isHidden = !second
        // Erst wenn der erste Auslöser steht, gibt es einen zweiten.
        addTrigger2.isHidden = second || wheel.trigger.isEmpty
        let n = slots.count
        countLabel.stringValue = "\(n) Segmente"
        addSlotBtn.isEnabled = n < Wheel.maxSlots
        deleteBtn.isEnabled = cfg.wheels.count > 1
        deleteBtn.title = "Rad löschen"
        updateNotes()
        loadPreview()
        buildCrumbs()
    }

    /// Hinweise unter dem Kopf: Probleme mit dem Auslöser, welches Rad wo aufgeht, wie man es öffnet.
    func updateNotes() {
        triggerNote.stringValue = triggerProblem()
        triggerNote.isHidden = triggerNote.stringValue.isEmpty
        scopeNote.stringValue = triggerNote.isHidden ? scopeInfo() : ""
        scopeNote.isHidden = scopeNote.stringValue.isEmpty
        usageHint.stringValue = !wheel.hasTrigger
            ? "Lege oben einen Auslöser fest, um dieses Rad zu öffnen."
            : "So öffnest du das Rad: " + (wheel.everywhere ? "" : "in " + wheel.appsDisplay() + " ") +
              wheel.triggerDisplay() + " halten, Maus in eine Richtung bewegen, loslassen."
    }

    func setTrigger(_ c: Chord, second: Bool) {
        if second { wheel.trigger2 = c } else { wheel.trigger = c }
        rebuildWheelList()
        loadStage()
        touch()
    }

    private func triggerProblem() -> String {
        if wheel.trigger.isEmpty { return "Ohne Auslöser lässt sich dieses Rad nicht öffnen." }
        if wheel.trigger2 == wheel.trigger { return "Beide Auslöser sind gleich. Lege als zweiten eine andere Taste fest." }
        let two = !wheel.trigger2.isEmpty
        for t in wheel.triggers {
            guard let clash = cfg.wheels.first(where: { $0 !== wheel && $0.sameScope(wheel) && $0.triggers.contains(t) }) else { continue }
            return (two ? t.display() + " nutzt" : "Diesen Auslöser nutzt") + " auch das Rad „\(clash.name)“. Es öffnet sich das Rad, das in der Liste weiter oben steht."
        }
        if let t = wheel.triggers.first(where: { !$0.mouse && KeyMap.macCode($0.code) == nil }) {
            return "\(t.display()) gibt es auf dieser Mac-Tastatur nicht. Lege eine andere Taste fest."
        }
        return ""
    }

    private func scopeInfo() -> String {
        guard wheel.hasTrigger else { return "" }
        for t in wheel.triggers {
            let others = cfg.wheels.filter { $0 !== wheel && !$0.sameScope(wheel) && $0.triggers.contains(t) }
            if !wheel.everywhere {
                if let fb = others.first(where: { $0.everywhere }) {
                    return "In \(wheel.appsDisplay()) öffnet \(t.display()) dieses Rad, sonst das Rad „\(fb.name)“."
                }
            } else {
                let special = others.filter { !$0.everywhere }
                if special.count == 1 { return "In \(special[0].appsDisplay()) öffnet \(t.display()) stattdessen das Rad „\(special[0].name)“." }
                if special.count > 1 {
                    return t.display() + " öffnet in manchen Programmen ein eigenes Rad: " +
                        special.map { "„\($0.name)“ in \($0.appsDisplay())" }.joined(separator: ", ") + "."
                }
            }
        }
        if !wheel.everywhere { return "In anderen Programmen bleibt \(wheel.trigger.display()) eine ganz normale Taste." }
        return ""
    }

    // ---------------------------------------------------------------- Programme, in denen das Rad gilt

    /// Programme, die viel Verschiedenes zeigen (Browser, Fernzugriff) – bei ihnen hilft meist erst der Titel.
    static let hosts: Set<String> = ["safari", "google chrome", "firefox", "microsoft edge", "brave browser", "arc", "opera",
                                     "vivaldi", "microsoft remote desktop", "windows app", "citrix workspace", "java"]

    func buildScope() {
        scopeHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        wheel.apps.removeAll { $0.isEmpty }
        if wheel.apps.isEmpty {
            scopeHost.addArrangedSubview(UI.hstack([UI.label("Allen Programmen"), appPicker("Auf ein Programm beschränken …")], spacing: 14))
            return
        }
        for a in wheel.apps { scopeHost.addArrangedSubview(appRow(a)) }
        scopeHost.addArrangedSubview(appPicker("Weiteres Programm …"))
    }

    private func scopeChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.buildScope()
            self?.rebuildWheelList()
            self?.loadStage()
        }
        touch()
    }

    private func appRow(_ a: AppScope) -> NSView {
        let icon = NSImageView()
        if !a.path.isEmpty, FileManager.default.fileExists(atPath: a.path) {
            icon.image = NSWorkspace.shared.icon(forFile: a.path)
        } else {
            icon.image = UI.symbol("app.dashed")
        }
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 18).isActive = true
        let name = UI.label(a.displayName, weight: .semibold)
        name.toolTip = a.displayName + (a.exe.isEmpty ? " – erkannt am Fenstertitel" : " (\(a.exe))")
        name.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true
        let hint = UI.help("")
        hint.widthAnchor.constraint(lessThanOrEqualToConstant: 460).isActive = true
        let showHint = {
            let host = SettingsWindow.hosts.contains(a.key.lowercased()) && a.titleKey.isEmpty
            hint.stringValue = host ? "Gilt in jedem Fenster von \(a.displayName). Für eine bestimmte Website oder ein bestimmtes Programm darin einen Teil des Fenstertitels eintragen, der immer dasteht – etwa „Gmail“." : ""
            hint.isHidden = !host
        }
        let title = CField(a.title, placeholder: "Titel enthält … (optional)") { [weak self] s in
            a.title = s
            showHint()
            self?.updateNotes()
            self?.touch()
        }
        title.toolTip = "Nur Fenster, deren Titel diesen Text enthält – etwa „Gmail“ im Browser. Leer: alle Fenster des Programms."
        title.widthAnchor.constraint(equalToConstant: 220).isActive = true
        let remove = CButton.icon("xmark", tip: "Programm entfernen") { [weak self] in
            self?.wheel.apps.removeAll { $0 === a }
            self?.scopeChanged()
        }
        showHint()
        return UI.vstack([UI.hstack([icon, name, title, remove], spacing: 8), hint], spacing: 4, fill: false)
    }

    /// Liste der gerade laufenden Programme – entsteht beim Anklicken, damit sie aktuell ist.
    private func appPicker(_ title: String) -> NSView {
        MenuButton(title) { [weak self] in
            guard let self = self else { return [] }
            let me = ProcessInfo.processInfo.processIdentifier
            let apps = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.processIdentifier != me }
                .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
            var out: [(String, NSImage?, () -> Void)] = []
            for app in apps {
                let c = AppScope()
                c.exe = app.bundleURL?.deletingPathExtension().lastPathComponent ?? app.localizedName ?? ""
                c.name = app.localizedName ?? c.exe
                c.path = app.bundleURL?.path ?? ""
                if c.isEmpty || self.wheel.apps.contains(where: { $0.sameAs(c) }) { continue }
                let img = app.icon.map { i -> NSImage in let x = i.copy() as! NSImage; x.size = NSSize(width: 16, height: 16); return x }
                out.append((c.name, img, { [weak self] in
                    self?.wheel.apps.append(c)
                    self?.scopeChanged()
                }))
            }
            return out
        }
    }

    // ---------------------------------------------------------------- Unterräder

    func buildCrumbs() {
        crumbs.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !trail.isEmpty else { return }
        for level in 0...trail.count {
            let name = level == 0 ? wheel.name : trail[level - 1].displayLabel
            if level > 0, let img = UI.symbol("chevron.right", size: 10) {
                let iv = NSImageView(image: img)
                iv.contentTintColor = .secondaryLabelColor
                crumbs.addArrangedSubview(iv)
            }
            if level == trail.count {
                crumbs.addArrangedSubview(UI.label(name, weight: .semibold))
            } else {
                crumbs.addArrangedSubview(CButton.ghost(name) { [weak self] in self?.leaveTo(level) })
            }
        }
    }

    func enterFolder(_ folder: Slot) {
        guard folder.action.type == .folder else { return }
        cancelRecord()
        Wheel.normalize(&folder.action.slots)
        trail.append(folder)
        sel = 0
        loadStage()
        loadInspector()
    }

    private func leaveTo(_ level: Int) {
        let cameFrom = trail[level]
        trail.removeSubrange(level...)
        sel = max(0, slots.firstIndex { $0 === cameFrom } ?? 0)
        loadStage()
        loadInspector()
    }

    // ---------------------------------------------------------------- Segmente

    func selectSlot(_ i: Int) {
        guard i != sel else { return }
        cancelRecord()
        sel = i
        preview.selected = i
        preview.refresh()
        loadInspector()
    }

    private func addSlot() {
        guard slots.count < Wheel.maxSlots else { return }
        slots.append(Slot())
        sel = slots.count - 1
        loadStage(); loadInspector(); touch()
    }

    func moveSlot(_ dir: Int) {
        var s = slots
        let to = ((sel + dir) % s.count + s.count) % s.count
        s.swapAt(sel, to)
        slots = s
        sel = to
        loadStage(); loadInspector(); touch()
    }

    private func removeSlot() {
        guard slots.count > Wheel.minSlots else { return }
        let remove = { [weak self] in
            guard let self = self else { return }
            var s = self.slots
            s.remove(at: self.sel)
            self.slots = s
            self.sel = min(self.sel, s.count - 1)
            self.loadStage(); self.loadInspector(); self.touch()
        }
        if cur.isEmpty { remove() } else { confirm(removeBtn, "Wirklich entfernen?", remove) }
    }

    /// Nach einer Änderung am gewählten Segment. full = auch den Inspektor neu aufbauen.
    func slotChanged(_ full: Bool = true) {
        slotTitle?.stringValue = cur.isEmpty ? "Freies Segment" : cur.displayLabel
        preview.refresh()
        if full { loadInspector() } else { testBtn.isEnabled = cur.action.type != .none && cur.action.type != .folder }
        touch()
    }

    // Ein kopiertes Segment liegt als JSON-Text in der Zwischenablage – dasselbe Format wie unter Windows.
    static let clipKind = "kyklos-segment"

    func copySlot() {
        guard !cur.isEmpty, let data = try? J.write(["kind": SettingsWindow.clipKind, "version": 1, "slot": cur.toJson()] as JDict),
              let s = String(data: data, encoding: .utf8) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        status.stringValue = "„\(cur.displayLabel)“ kopiert – mit ⌘V auf einem anderen Segment einfügen."
        loadInspector()
    }

    static func clipSlot() -> Slot? {
        let t = Clipboard.get().trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("{"), t.contains(clipKind), let data = t.data(using: .utf8),
              let d = (try? J.parse(data)) as? JDict, J.s(d, "kind") == clipKind, let sd = J.o(d, "slot") else { return nil }
        return Slot.fromJson(sd)
    }

    func pasteSlot() {
        guard let slot = SettingsWindow.clipSlot() else { return }
        cancelRecord()
        if !cur.isEmpty && !ask("„\(cur.displayLabel)“ durch das kopierte Segment „\(slot.displayLabel)“ ersetzen?", ok: "Ersetzen") { return }
        if slot.action.type == .folder { Wheel.normalize(&slot.action.slots) }
        var s = slots
        s[sel] = slot
        slots = s
        loadStage(); loadInspector(); touch()
    }

    private func testAction() {
        let slot = cur, action = slot.action
        testBtn.isEnabled = false
        var n = 3
        testBtn.title = "Startet in \(n) …"
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self = self else { t.invalidate(); return }
                n -= 1
                if n > 0 { self.testBtn.title = "Startet in \(n) …"; return }
                t.invalidate()
                self.testBtn.title = "Aktion testen"
                self.testBtn.isEnabled = true
                self.host.run(action, origin: slot)
            }
        }
    }

    // ---------------------------------------------------------------- Tasten aufnehmen, Rückfragen

    func record(_ b: NSButton, allowMouse: Bool, _ done: @escaping (Chord) -> Void) {
        let same = recBtn === b
        cancelRecord()
        if same { return }      // zweiter Klick bricht ab
        guard InputHook.shared.installed else {
            Alerts.warn("Kyklos braucht noch die Freigabe „Bedienungshilfen“", "Ohne sie kann Kyklos keine Tasten aufnehmen. Im Menüleisten-Symbol unter „Einrichtung und Hilfe …“ geht es weiter.")
            return
        }
        recBtn = b
        recOld = b.title
        // Ein Auslöser bricht mit Esc ab. Eine zu sendende Kombination darf Esc sein, dort bricht ein zweiter Klick ab.
        b.title = allowMouse ? "Taste oder Maus-Seitentaste drücken …" : "Kombination drücken … (Klick bricht ab)"
        InputHook.shared.startRecording(allowMouse: allowMouse, allowEscape: !allowMouse) { [weak self] mouse, code, flags in
            guard let self = self, self.recBtn === b else { return }
            self.recBtn = nil
            b.title = self.recOld
            InputHook.shared.stopRecording()
            if code < 0 { return }
            var c = Chord()
            c.mouse = mouse
            c.code = mouse ? code : KeyMap.vk(ofMac: code)
            c.ctrl = flags.contains(.maskCommand)
            c.win = flags.contains(.maskControl)
            c.alt = flags.contains(.maskAlternate)
            c.shift = flags.contains(.maskShift)
            done(c)
        }
    }

    func cancelRecord() {
        guard let b = recBtn else { return }
        InputHook.shared.stopRecording()
        b.title = recOld
        recBtn = nil
    }

    /// Zweistufige Rückfrage direkt auf dem Knopf statt eines Dialogs.
    func confirm(_ b: NSButton, _ question: String, _ act: @escaping () -> Void) {
        if b.identifier?.rawValue == "armed" {
            b.identifier = nil
            act()
            return
        }
        let old = b.title
        b.title = question
        b.contentTintColor = .systemRed
        b.identifier = NSUserInterfaceItemIdentifier("armed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard b.identifier?.rawValue == "armed" else { return }
            b.identifier = nil
            b.title = old
            b.contentTintColor = .labelColor
        }
    }

    func ask(_ question: String, ok: String, info: String = "") -> Bool {
        let a = NSAlert()
        a.messageText = question
        a.informativeText = info
        a.addButton(withTitle: ok)
        a.addButton(withTitle: "Abbrechen")
        return a.runModal() == .alertFirstButtonReturn
    }

    func inform(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // ---------------------------------------------------------------- Dateien

    static func readWheels(_ url: URL) throws -> (Config, JDict) {
        let data = try Data(contentsOf: url)
        guard let d = try J.parse(data) as? JDict else {
            throw NSError(domain: "Kyklos", code: 1, userInfo: [NSLocalizedDescriptionKey: "Die Datei enthält keine Kyklos-Konfiguration."])
        }
        let c = Config.fromJson(d)
        if c.wheels.isEmpty { throw NSError(domain: "Kyklos", code: 2, userInfo: [NSLocalizedDescriptionKey: "Die Datei enthält keine Räder."]) }
        return (c, d)
    }

    func openJson(_ title: String) -> URL? {
        let p = NSOpenPanel()
        p.title = title
        p.allowedContentTypes = [.json]
        p.allowsMultipleSelection = false
        return p.runModal() == .OK ? p.url : nil
    }

    private func exportOne() {
        cancelRecord()
        var name = wheel.name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        if name.isEmpty { name = "Rad" }
        let p = NSSavePanel()
        p.title = "Rad exportieren"
        p.nameFieldStringValue = name + ".kyklos.json"
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try J.write(["version": 1, "wheels": [wheel.toJson()]] as JDict).write(to: url, options: .atomic) }
        catch { Alerts.warn("Der Export ist fehlgeschlagen", error.localizedDescription) }
    }

    /// Hängt die Räder aus einer Datei an. Ein Auslöser, den im selben Programm schon ein anderes Rad nutzt, wird
    /// geleert, damit nicht zwei Räder um dieselbe Taste konkurrieren.
    private func importAdd() {
        cancelRecord()
        guard let url = openJson("Rad importieren") else { return }
        do { addWheels(try SettingsWindow.readWheels(url).0.wheels) }
        catch { Alerts.warn("Die Datei ist keine gültige Kyklos-Datei", error.localizedDescription) }
    }

    @discardableResult
    func addWheels(_ wheels: [Wheel]) -> Int {
        var cleared: [String] = []
        for w in wheels {
            w.id = Wheel().id
            var lost = false
            if clashes(w, w.trigger) { w.trigger = Chord(); lost = true }
            if clashes(w, w.trigger2) { w.trigger2 = Chord(); lost = true }
            if w.trigger.isEmpty && !w.trigger2.isEmpty { w.trigger = w.trigger2; w.trigger2 = Chord() }
            if lost { cleared.append("„\(w.name)“") }
            cfg.wheels.append(w)
        }
        showEditor()
        selectWheel(wheels[0])
        touch()
        if !cleared.isEmpty {
            inform("Auslöser entfernt", (cleared.count == 1 ? "Beim Rad \(cleared[0]) wurde" : "Bei den Rädern \(cleared.joined(separator: ", ")) wurde") +
                   " der Auslöser entfernt, weil ein vorhandenes Rad dieselbe Taste nutzt.\n\nLege dafür eine eigene Taste fest.")
        }
        return wheels.count
    }

    private func clashes(_ w: Wheel, _ t: Chord) -> Bool {
        !t.isEmpty && cfg.wheels.contains { $0 !== w && $0.sameScope(w) && $0.triggers.contains(t) }
    }
}
