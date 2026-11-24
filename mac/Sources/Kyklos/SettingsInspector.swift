import AppKit
import UniformTypeIdentifiers

/// Die acht Tastenfarben als runde Knöpfe.
final class SwatchRow: NSView {
    var selected = ""
    var onPick: ((String) -> Void)?
    private let d: CGFloat = 22, gap: CGFloat = 14

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(Palette.colors.count) * (d + gap), height: d + 8)
    }

    override var isFlipped: Bool { true }

    override func draw(_ r: NSRect) {
        for (i, c) in Palette.colors.enumerated() {
            let rect = NSRect(x: 4 + CGFloat(i) * (d + gap), y: 4, width: d, height: d)
            Palette.parse(c.0).setFill()
            NSBezierPath(ovalIn: rect).fill()
            NSColor.black.withAlphaComponent(0.15).setStroke()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
            if c.0.caseInsensitiveCompare(selected) == .orderedSame {
                NSColor.labelColor.setStroke()
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: -3.5, dy: -3.5))
                ring.lineWidth = 2
                ring.stroke()
            }
        }
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let i = Int((p.x - 4 + gap / 2) / (d + gap))
        guard i >= 0 && i < Palette.colors.count else { return }
        selected = Palette.colors[i].0
        needsDisplay = true
        onPick?(selected)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// Hinweiskasten mit getönter Fläche (Beispieltext, KI).
final class NoteBox: NSView {
    init(_ views: [NSView], color: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = color.cgColor
        pin(UI.vstack(views, spacing: 10, fill: false), NSEdgeInsets(top: 10, left: 12, bottom: 12, right: 12))
    }
    required init?(coder: NSCoder) { fatalError() }
}

extension SettingsWindow {
    static let segmentTypes: [ActionType] = [.none, .text, .ai, .keys, .open, .url, .media, .macro, .folder]
    static let stepTypes: [ActionType] = [.text, .keys, .open, .url, .media, .delay, .click, .focus, .loop]

    static func posName(_ i: Int, _ n: Int) -> String {
        let names = ["Oben", "Oben rechts", "Rechts", "Unten rechts", "Unten", "Unten links", "Links", "Oben links"]
        let k = Double(i) * 8 / Double(n)
        return abs(k - k.rounded()) < 0.01 ? names[Int(k.rounded()) % 8] : "Bei \(Int((Double(i) * 360 / Double(n)).rounded()))°"
    }

    /// Baut den Inspektor für das gewählte Segment neu auf; die Rollposition bleibt.
    func loadInspector() {
        let keep = inspectorScroll.contentView.bounds.origin
        inspector.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let slot = cur, a = slot.action, n = slots.count

        // Kopf: Name, Lage, Kopieren/Einfügen, Verschieben.
        let title = UI.label(slot.isEmpty ? "Freies Segment" : slot.displayLabel, size: 17, weight: .semibold)
        slotTitle = title
        let pos = UI.label(SettingsWindow.posName(sel, n) + " · Segment \(sel + 1) von \(n)", size: 12, color: .secondaryLabelColor)
        let copy = CButton.icon("doc.on.doc", tip: "Segment kopieren (⌘C)") { [weak self] in self?.copySlot() }
        copy.isEnabled = !slot.isEmpty
        let paste = CButton.icon("doc.on.clipboard", tip: "Kopiertes Segment hier einfügen (⌘V) – ersetzt dieses Segment") { [weak self] in self?.pasteSlot() }
        paste.isEnabled = SettingsWindow.clipSlot() != nil
        let ccw = CButton.icon("chevron.left", tip: "Gegen den Uhrzeigersinn verschieben") { [weak self] in self?.moveSlot(-1) }
        let cw = CButton.icon("chevron.right", tip: "Im Uhrzeigersinn verschieben") { [weak self] in self?.moveSlot(1) }
        let names = UI.vstack([title, pos], spacing: 3)
        names.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        pos.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let head = UI.hstack([names, UI.spacer(), copy, paste, ccw, cw], spacing: 2)
        head.setCustomSpacing(10, after: paste)
        add(head)

        add(UI.field("Beschriftung"), top: 14)
        add(CField(slot.label, placeholder: "z. B. Lunge") { [weak self] s in
            slot.label = String(s.prefix(40))
            self?.slotChanged(false)
        })

        add(UI.field("Symbol und Farbe"), top: 14)
        let iconBtn = CButton("") { [weak self] in self?.pickIcon() }
        iconBtn.image = UI.iconImage(slot.icon, image: slot.bitmap, size: 24)
        iconBtn.imagePosition = .imageOnly
        iconBtn.bezelStyle = .regularSquare
        iconBtn.widthAnchor.constraint(equalToConstant: 44).isActive = true
        iconBtn.heightAnchor.constraint(equalToConstant: 44).isActive = true
        iconBtn.toolTip = "Symbol wählen"
        iconButton = iconBtn
        let image = CButton("Eigenes Bild …") { [weak self] in self?.pickImage() }
        let clear = CButton.ghost("Ohne Symbol") { [weak self] in slot.icon = ""; slot.image = ""; self?.slotChanged() }
        clear.isEnabled = slot.hasIcon
        add(UI.hstack([iconBtn, image, clear], spacing: 8), fill: false)
        let sw = SwatchRow()
        sw.selected = slot.color
        sw.onPick = { [weak self] c in slot.color = c; self?.preview.refresh(); self?.touch() }
        add(sw, top: 12, fill: false)

        add(UI.field("Aktion"), top: 16)
        let types = SettingsWindow.segmentTypes.map { (ActionDef.typeName($0), AnyHashable($0.rawValue)) }
        add(CPopup(types, selected: a.type.rawValue) { [weak self] v in
            guard let t = ActionType(rawValue: v as! String) else { return }
            a.type = t
            if t == .folder && a.slots.count < Wheel.minSlots { while a.slots.count < 6 { a.slots.append(Slot()) } }
            if t == .ai && !slot.hasIcon { slot.icon = "v:ki" }
            self?.slotChanged()
        })

        switch a.type {
        case .text: textPanel(slot)
        case .keys:
            let b = CButton(a.keys.isEmpty ? "Kombination festlegen" : a.keys.display())
            b.onClick = { [weak self, weak b] in
                guard let self = self, let b = b else { return }
                self.record(b, allowMouse: false) { c in a.keys = c; self.slotChanged() }
            }
            add(b, top: 10)
            add(UI.help("Anklicken und die Kombination drücken, die gesendet werden soll – auch Esc. Ein zweiter Klick bricht ab. ⌘ steht dabei für Strg unter Windows."))
        case .open:
            let path = CField(a.path, placeholder: "Programm, Datei oder Ordner") { [weak self] s in a.path = s; self?.slotChanged(false) }
            add(UI.hstack([path, CButton("Durchsuchen …") { [weak self] in self?.pickTarget() }]), top: 10)
            add(UI.field("Parameter (optional)"), top: 12)
            add(CField(a.args) { [weak self] s in a.args = s; self?.touch() })
        case .url:
            add(CField(a.url, placeholder: "https://…") { [weak self] s in a.url = s; self?.slotChanged(false) }, top: 10)
        case .media:
            add(CPopup(ActionDef.mediaNames.map { ($0.1, AnyHashable($0.0)) }, selected: a.media) { [weak self] v in
                a.media = v as! String
                self?.slotChanged(false)
            }, top: 10)
            if a.media == "ocr" { add(UI.help("Text erkennen funktioniert auf dem Mac noch nicht – kommt mit einer der nächsten Versionen.")) }
        case .macro: macroPanel(a)
        case .folder:
            add(CButton("Unterrad bearbeiten") { [weak self] in self?.enterFolder(slot) }, top: 10, fill: false)
            add(UI.help("Das Unterrad öffnet sich, wenn du über den Außenrand dieser Taste hinausfährst oder kurz auf ihr verweilst. In der Vorschau öffnet ein Doppelklick es zum Bearbeiten."))
            add(UI.group("FERTIGES RAD EINSETZEN"), top: 16)
            add(UI.hstack([
                CButton("Aus Datei …") { [weak self] in self?.fillFolderFromFile(slot) },
                CButton("Aus dem Internet …") { [weak self] in
                    guard let self = self else { return }
                    Gallery.show(skin: Skin.get(self.cfg.settings.skin), addText: "Einsetzen", doneText: "Eingesetzt", closeAfter: true) { [weak self] w in
                        self?.fillFolder(slot, w) ?? 0
                    }
                }
            ]), fill: false)
            add(UI.help("Das Unterrad enthält danach eine Kopie. Auslöser und Programmzuordnung des Rads entfallen."))
        case .ai:
            add(NoteBox([UI.wrap("KI-Anweisungen funktionieren auf dem Mac noch nicht – sie kommen mit einer der nächsten Versionen. Die Anweisung bleibt gespeichert und gilt weiter unter Windows.")],
                        color: NSColor.systemOrange.withAlphaComponent(0.15)), top: 10)
            add(CTextArea(a.text, height: 168) { [weak self] s in a.text = s; self?.slotChanged(false) }, top: 8)
        case .none, .delay, .click, .focus, .loop:
            break
        }

        testBtn.isEnabled = a.type != .none && a.type != .folder
        removeBtn.isEnabled = n > Wheel.minSlots
        removeBtn.title = "Segment entfernen"
        removeBtn.contentTintColor = .labelColor
        removeBtn.identifier = nil

        inspector.layoutSubtreeIfNeeded()
        inspectorScroll.contentView.scroll(to: keep)
        inspectorScroll.reflectScrolledClipView(inspectorScroll.contentView)
    }

    func add(_ v: NSView, top: CGFloat? = nil, fill: Bool = true) {
        if let t = top, let last = inspector.arrangedSubviews.last { inspector.setCustomSpacing(t, after: last) }
        if fill {
            inspector.addArrangedSubview(v)
        } else {
            // Nicht auf volle Breite ziehen: in eine Zeile mit Abstandhalter packen.
            inspector.addArrangedSubview(UI.hstack([v, UI.spacer()], spacing: 0))
        }
    }

    // ---------------------------------------------------------------- Text

    private func textPanel(_ slot: Slot) {
        let a = slot.action
        var note: NSView?
        let body = CTextArea(a.text, placeholder: "Text, der ins aktive Feld eingefügt wird", height: a.sample ? 124 : 196)
        body.onChange = { [weak self] s in
            a.text = s
            if a.sample {
                a.sample = false        // geändert heißt: jetzt ist es dein Text
                note?.isHidden = true
            }
            self?.slotChanged(false)
        }
        add(body, top: 10)
        if a.sample {
            let keep = CButton("Unverändert als meinen Text übernehmen") { [weak self] in a.sample = false; self?.slotChanged() }
            let box = NoteBox([UI.wrap("Das ist ein Beispieltext von Kyklos, kein geprüfter Befund. Solange du ihn nicht änderst, wird er mit dem Vermerk „[Beispieltext]“ eingefügt."), keep],
                              color: NSColor.systemOrange.withAlphaComponent(0.15))
            note = box
            add(box)
        }
        add(UI.help("Platzhalter: {datum}, {uhrzeit}, {wochentag}, {zwischenablage} und {cursor} für die Stelle, an der die Schreibmarke danach steht."))

        add(UI.field("Lücken zum Ausfüllen"), top: 14)
        add(UI.hstack([
            CButton("Eingabefeld") { self.insertGap(body, "{?", "}", "Bezeichnung") },
            CButton("Mehrfachauswahl") { self.insertGap(body, "{?", ": Option 1 | Option 2 | Option 3}", "Bezeichnung") },
            CButton("Entweder-oder") { self.insertGap(body, "{?", ": ja / nein / unbekannt}", "Bezeichnung") }
        ]), fill: false)
        add(UI.help("{?Tage} fragt beim Auslösen einen Wert ab, {?Symptome: Husten | Schnupfen | Fieber} lässt ankreuzen – eingefügt als „Husten und Fieber“, {?FSME-Impfung: ja / nein / unbekannt} lässt genau eine Option wählen. Erst wenn alles ausgefüllt ist, kommt der Text ins Feld."))

        add(UI.field("Abwechslung"), top: 14)
        add(UI.hstack([
            CButton("Weitere Variante") { self.addVariant(body) },
            CButton("Wechselnde Formulierung") { self.insertAlternation(body) }
        ]), fill: false)
        add(UI.help("{oder} auf eigener Zeile trennt ganze Fassungen eines Befunds – eingefügt wird eine davon, nie zweimal hintereinander dieselbe. {~stabil | unverändert} wechselt einzelne Wörter mitten im Satz. So steht nicht in jeder Karteikarte derselbe Wortlaut."))

        add(UI.field("Einfügen per"), top: 14)
        add(CPopup([("Zwischenablage – schnell, auch für lange Texte", AnyHashable("paste")), ("Tippen – Zeichen für Zeichen", AnyHashable("type"))],
                   selected: a.mode == .type ? "type" : "paste") { [weak self] v in
            a.mode = (v as! String) == "type" ? .type : .paste
            self?.touch()
        })
    }

    /// Setzt eine Lücke an die Schreibmarke. Markierter Text wird zum Namen der Lücke.
    private func insertGap(_ body: CTextArea, _ open: String, _ close: String, _ name: String) {
        var name = name
        let picked = body.selectedText.trimmingCharacters(in: .whitespaces)
        if !picked.isEmpty && picked.rangeOfCharacter(from: CharacterSet(charactersIn: "{}:|\n")) == nil { name = picked }
        let at = body.text.selectedRange().location
        body.replaceSelection(open + name + close, select: NSRange(location: at + (open as NSString).length, length: (name as NSString).length))
    }

    /// Hängt eine weitere ganze Fassung an; die Schreibmarke steht danach in der neuen Zeile.
    private func addVariant(_ body: CTextArea) {
        let t = body.string.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        body.text.setSelectedRange(NSRange(location: 0, length: (body.string as NSString).length))
        body.replaceSelection((t.isEmpty ? "" : t + "\n") + "{oder}\n")
        let end = (body.string as NSString).length
        body.text.setSelectedRange(NSRange(location: end, length: 0))
        body.text.scrollRangeToVisible(NSRange(location: end, length: 0))
    }

    private func insertAlternation(_ body: CTextArea) {
        let picked = body.selectedText.trimmingCharacters(in: .whitespaces)
        let at = body.text.selectedRange().location
        if !picked.isEmpty && picked.rangeOfCharacter(from: CharacterSet(charactersIn: "{}|\n")) == nil {
            body.replaceSelection("{~" + picked + " | }", select: NSRange(location: at + (picked as NSString).length + 5, length: 0))
            return
        }
        body.replaceSelection("{~Formulierung 1 | Formulierung 2}", select: NSRange(location: at + 2, length: 14))
    }

    // ---------------------------------------------------------------- Makro

    private func macroPanel(_ a: ActionDef) {
        add(stepList(a, prefix: ""), top: 6)
        let addBox = CPopup(SettingsWindow.stepTypes.map { (ActionDef.typeName($0), AnyHashable($0.rawValue)) }, selected: nil,
                            placeholder: "Schritt hinzufügen …") { [weak self] v in
            a.steps.append(ActionDef(ActionType(rawValue: v as! String)!))
            self?.structureChanged()
        }
        let rec = CButton("Aufnehmen") { [weak self] in self?.recordMacro(a) }
        rec.toolTip = "Nimmt die Tasten auf, die du in einem anderen Programm drückst, und hängt sie als Schritte an."
        add(UI.hstack([addBox, rec]), top: 12)
        add(UI.help("Bei der Aufnahme tritt Kyklos zur Seite. Jede Taste wird ein Tasten-Schritt, längeres Warten eine Pause. Mit „Buchstaben als Text“ in der Leiste wird Getipptes ein Text-Schritt. Mausklicks werden nicht aufgenommen."))
        let delay = CField.number(a.stepDelayMs) { [weak self] v in a.stepDelayMs = max(0, min(5000, v)); self?.touch() }
        add(UI.hstack([UI.label("Pause zwischen den Schritten"), UI.spacer(), delay, UI.label("ms", color: .secondaryLabelColor)]), top: 16)
    }

    /// Nach Hinzufügen, Verschieben oder Entfernen von Schritten.
    func structureChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.loadInspector()
            self?.slotChanged(false)
        }
    }

    /// Die Schritte eines Makros oder einer Schleife; prefix „3.“ nummeriert die Schritte darin als 3.1, 3.2 …
    private func stepList(_ owner: ActionDef, prefix: String) -> NSView {
        let inLoop = owner.type == .loop
        if owner.steps.isEmpty {
            return UI.help(inLoop
                ? "Noch keine Schritte in der Schleife. Füge unten welche hinzu oder schiebe vorhandene Schritte mit den Pfeilen herein."
                : "Noch keine Schritte. Ein Makro führt mehrere Aktionen nacheinander aus – zum Beispiel einen Text einfügen und danach Tab drücken.")
        }
        var rows: [NSView] = []
        for (i, step) in owner.steps.enumerated() {
            let number = prefix + "\(i + 1)"
            let up = CButton.icon("arrow.up", tip: moveTip(owner, i, -1)) { [weak self] in self?.moveStep(owner, i, -1) }
            up.isEnabled = inLoop || i > 0
            let down = CButton.icon("arrow.down", tip: moveTip(owner, i, 1)) { [weak self] in self?.moveStep(owner, i, 1) }
            down.isEnabled = inLoop || i < owner.steps.count - 1
            let rm = CButton.icon("xmark", tip: step.type == .loop ? "Schleife entfernen" : "Schritt entfernen") { [weak self] in self?.removeStep(owner, i) }
            var tools: [NSView] = []
            if step.type == .text {
                let split = CButton.icon("scissors", tip: "In Einzeltasten aufteilen – für Programme, die Buchstaben als Kürzel nutzen") { [weak self] in
                    let parts = MacroRecorder.splitText(step.text)
                    owner.steps.remove(at: i)
                    owner.steps.insert(contentsOf: parts, at: i)
                    self?.structureChanged()
                }
                split.isEnabled = !step.text.isEmpty
                tools.append(split)
            }
            let head = UI.hstack([UI.label(number + ". " + ActionDef.typeName(step.type), weight: .semibold), UI.spacer()] + tools + [up, down, rm], spacing: 2)
            var parts: [NSView] = [head, stepEditor(step, number)]
            if i < owner.steps.count - 1 || !inLoop { parts.append(UI.separator()) }
            rows.append(UI.vstack(parts, spacing: 8))
        }
        return UI.vstack(rows, spacing: 10)
    }

    private func moveTip(_ owner: ActionDef, _ index: Int, _ dir: Int) -> String {
        let to = index + dir
        if to < 0 || to >= owner.steps.count {
            if owner.type == .loop { return dir < 0 ? "Vor die Schleife" : "Hinter die Schleife" }
        } else if owner.steps[index].type != .loop && owner.steps[to].type == .loop { return "In die Schleife" }
        return dir < 0 ? "Nach oben" : "Nach unten"
    }

    /// Anfang und Ende einer Schleife sind wie Klammern: Ein Schritt, der auf eine Klammer trifft, wandert hinein oder
    /// heraus. Eine Schleife selbst bewegt sich als Ganzes.
    private func moveStep(_ owner: ActionDef, _ index: Int, _ dir: Int) {
        let step = owner.steps[index]
        let to = index + dir
        if to < 0 || to >= owner.steps.count {
            guard owner.type == .loop, let outer = parent(of: owner, in: cur.action) else { return }
            let at = outer.steps.firstIndex { $0 === owner }!
            owner.steps.remove(at: index)
            outer.steps.insert(step, at: dir < 0 ? at : at + 1)
        } else if step.type != .loop && owner.steps[to].type == .loop {
            let loop = owner.steps[to]
            owner.steps.remove(at: index)
            loop.steps.insert(step, at: dir < 0 ? loop.steps.count : 0)
        } else {
            owner.steps.swapAt(index, to)
        }
        structureChanged()
    }

    private func parent(of child: ActionDef, in root: ActionDef) -> ActionDef? {
        for s in root.steps {
            if s === child { return root }
            if let p = parent(of: child, in: s) { return p }
        }
        return nil
    }

    private func removeStep(_ owner: ActionDef, _ index: Int) {
        let step = owner.steps[index]
        if step.type == .loop && !step.steps.isEmpty &&
            !ask("Schleife mit \(ActionDef.stepCount(step.steps.count, dative: true)) entfernen?", ok: "Entfernen") { return }
        owner.steps.remove(at: index)
        structureChanged()
    }

    private func stepEditor(_ step: ActionDef, _ number: String) -> NSView {
        switch step.type {
        case .loop: return loopEditor(step, number)
        case .keys:
            let b = CButton(step.keys.isEmpty ? "Kombination festlegen" : step.keys.display())
            b.onClick = { [weak self, weak b] in
                guard let self = self, let b = b else { return }
                self.record(b, allowMouse: false) { c in step.keys = c; b.title = c.display(); self.touch() }
            }
            return b
        case .media:
            return CPopup(ActionDef.mediaNames.map { ($0.1, AnyHashable($0.0)) }, selected: step.media) { [weak self] v in
                step.media = v as! String; self?.touch()
            }
        case .delay:
            let f = CField.number(step.delayMs) { [weak self] v in step.delayMs = max(0, min(60000, v)); self?.touch() }
            return UI.hstack([f, UI.label("ms warten", color: .secondaryLabelColor), UI.spacer()])
        case .click: return clickEditor(step)
        case .focus: return focusEditor(step)
        case .open:
            return CField(step.path, placeholder: "Programm, Datei oder Ordner") { [weak self] s in step.path = s; self?.touch() }
        case .url:
            return CField(step.url, placeholder: "https://…") { [weak self] s in step.url = s; self?.touch() }
        case .ai:
            return UI.vstack([UI.help("KI-Anweisungen funktionieren auf dem Mac noch nicht."),
                              CTextArea(step.text, height: 80) { [weak self] s in step.text = s; self?.touch() }], spacing: 6)
        default:
            return CTextArea(step.text, placeholder: "Text, der eingefügt wird", height: 60) { [weak self] s in step.text = s; self?.touch() }
        }
    }

    private func loopEditor(_ loop: ActionDef, _ number: String) -> NSView {
        let label = UI.label(loop.askRepeat ? "Vorschlag" : "Wiederholen")
        let box = CField.number(loop.repeatCount, width: 64) { [weak self] v in loop.repeatCount = ActionDef.clampRepeat(v); self?.touch() }
        let help = UI.help("")
        let show = {
            label.stringValue = loop.askRepeat ? "Vorschlag" : "Wiederholen"
            help.stringValue = (loop.askRepeat
                ? "Kyklos fragt die Anzahl ab, bevor der erste Schritt des Makros läuft. Abbrechen startet das Makro gar nicht."
                : "Die Schritte laufen so oft direkt hintereinander, danach geht das Makro weiter.") +
                " Esc bricht eine laufende Schleife samt dem restlichen Makro ab."
        }
        show()
        let ask = CSwitch("Beim Auslösen fragen, wie oft", on: loop.askRepeat) { [weak self] on in loop.askRepeat = on; show(); self?.touch() }
        let addBox = CPopup(SettingsWindow.stepTypes.filter { $0 != .loop }.map { (ActionDef.typeName($0), AnyHashable($0.rawValue)) },
                            selected: nil, placeholder: "Schritt in die Schleife …") { [weak self] v in
            loop.steps.append(ActionDef(ActionType(rawValue: v as! String)!))
            self?.structureChanged()
        }
        // Die feine Linie links klammert die Schritte, die wiederholt werden.
        let rec = CButton("Aufnehmen") { [weak self] in self?.recordMacro(loop) }
        rec.toolTip = "Nimmt die Tasten auf, die du in einem anderen Programm drückst, und hängt sie an diese Schleife an."
        let inner = UI.vstack([stepList(loop, prefix: number + "."), UI.hstack([addBox, rec])], spacing: 10)
        let bracket = NSView()
        bracket.wantsLayer = true
        bracket.layer?.backgroundColor = NSColor.tertiaryLabelColor.cgColor
        bracket.widthAnchor.constraint(equalToConstant: 1).isActive = true
        let body = NSStackView(views: [bracket, inner])
        body.orientation = .horizontal
        body.alignment = .height
        body.spacing = 14
        body.distribution = .fill
        inner.setContentHuggingPriority(.init(1), for: .horizontal)
        return UI.vstack([UI.hstack([label, box, UI.label("mal", color: .secondaryLabelColor), UI.spacer()]), ask, help, body], spacing: 8)
    }

    private func clickEditor(_ step: ActionDef) -> NSView {
        let kind = CPopup(ActionDef.buttonNames.map { ($0.1, AnyHashable($0.0)) }, selected: step.button) { [weak self] v in
            step.button = v as! String; self?.touch()
        }
        let xb = CField.number(step.x, width: 64) { [weak self] v in step.x = v; self?.touch() }
        let yb = CField.number(step.y, width: 64) { [weak self] v in step.y = v; self?.touch() }
        let pick = CButton("Position aufnehmen")
        pick.onClick = { [weak pick] in
            guard let pick = pick else { return }
            pick.isEnabled = false
            var ticks = 30
            Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { t in
                MainActor.assumeIsolated {
                    let p = KeySender.mouseLocation
                    ticks -= 1
                    if ticks > 0 { pick.title = "\((ticks + 9) / 10) s · \(Int(p.x)), \(Int(p.y))"; return }
                    t.invalidate()
                    xb.stringValue = "\(Int(p.x))"; yb.stringValue = "\(Int(p.y))"
                    step.x = Int(p.x); step.y = Int(p.y)
                    pick.title = "Position aufnehmen"
                    pick.isEnabled = true
                    self.touch()
                }
            }
        }
        return UI.vstack([kind,
                          UI.hstack([UI.label("X", color: .secondaryLabelColor), xb, UI.label("Y", color: .secondaryLabelColor), yb, UI.spacer(), pick]),
                          UI.help("Nach „Position aufnehmen“ hast du 3 Sekunden, den Zeiger auf die Stelle zu bewegen. Der Klick trifft immer denselben Bildschirmpunkt – verschiebt sich das Fenster, geht er daneben. Danach steht der Zeiger wieder, wo er war.")],
                         spacing: 8)
    }

    private func focusEditor(_ step: ActionDef) -> NSView {
        let prog = CField(step.path, placeholder: "Programm, z. B. tomedo") { [weak self] s in step.path = s; self?.touch() }
        let title = CField(step.title, placeholder: "Teil des Fenstertitels") { [weak self] s in step.title = s; self?.touch() }
        let pick = MenuButton("Aus offenen Fenstern übernehmen …") { [weak self] in
            var out: [(String, NSImage?, () -> Void)] = []
            let me = ProcessInfo.processInfo.processIdentifier
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != me {
                let name = app.localizedName ?? ""
                let key = AppScope.programKey(app.bundleURL?.path ?? name)
                let img = app.icon.map { i -> NSImage in let x = i.copy() as! NSImage; x.size = NSSize(width: 16, height: 16); return x }
                let titles = Accessibility.windows(pid: app.processIdentifier).compactMap { Accessibility.attr($0, kAXTitleAttribute) as? String }
                for t in titles.isEmpty ? [""] : titles {
                    let shown = t.count > 60 ? String(t.prefix(58)) + " …" : t
                    out.append((shown.isEmpty ? name : shown + "  ·  " + name, img, {
                        prog.stringValue = key
                        step.path = key
                        title.stringValue = ""
                        step.title = ""
                        self?.touch()
                    }))
                }
            }
            return out
        }
        let launch = CSwitch("Starten, wenn kein Fenster offen ist", on: step.launch) { [weak self] on in step.launch = on; self?.touch() }
        return UI.vstack([pick, UI.field("Programm"), prog, UI.field("Fenstertitel enthält (optional)"), title, launch,
                          UI.help("Holt das zuletzt benutzte Fenster des Programms nach vorn – auch wenn es verdeckt oder minimiert ist. Findet sich keins, bricht das Makro ab, damit die folgenden Tasten nicht im falschen Programm landen.")],
                         spacing: 8)
    }

    /// Nimmt Tasten in anderen Programmen auf und hängt sie als Schritte an. Die Einstellungen treten dafür zur Seite,
    /// damit das Programm dahinter vorn steht; Stopp holt sie zurück.
    func recordMacro(_ target: ActionDef) {
        guard recBar == nil else { return }
        cancelRecord()
        guard InputHook.shared.installed else {
            Alerts.warn("Kyklos braucht noch die Freigabe „Bedienungshilfen“", "Ohne sie kann Kyklos keine Tasten aufnehmen.")
            return
        }
        let slot = cur
        let rec = MacroRecorder()
        let bar = RecordBar()
        recBar = bar
        bar.onLettersAsText = { rec.lettersAsText = $0 }
        bar.onDone = { [weak self] keep in
            InputHook.shared.stopMacro()
            guard let self = self else { return }
            self.recBar = nil
            NSApp.activate(ignoringOtherApps: true)
            self.win.makeKeyAndOrderFront(nil)
            let steps = rec.finish()
            guard keep, !steps.isEmpty else { return }
            target.steps.append(contentsOf: steps)
            if self.cur === slot { self.loadInspector() }
            self.slotChanged(false)
        }
        InputHook.shared.startMacro { [weak self] k in
            guard self?.recBar === bar else { return }
            rec.add(k)
            bar.setCount(rec.steps.count)
        }
        bar.show()
        win.orderOut(nil)
        NSApp.deactivate()
    }

    // ---------------------------------------------------------------- Symbole, Bilder, Ziele

    private func pickIcon() {
        guard let anchor = iconButton else { return }
        let slot = cur
        let pop = NSPopover()
        pop.behavior = .transient
        var sections: [NSView] = []
        for s in Icons.sections {
            var rows: [NSView] = []
            var row: [NSView] = []
            for (id, name) in s.icons {
                let b = CButton("") { [weak self, weak pop] in
                    slot.icon = id
                    slot.image = ""
                    pop?.close()
                    self?.slotChanged()
                }
                b.image = UI.iconImage(id, image: nil, size: 22)
                b.imagePosition = .imageOnly
                b.isBordered = false
                b.toolTip = name
                b.widthAnchor.constraint(equalToConstant: 36).isActive = true
                b.heightAnchor.constraint(equalToConstant: 36).isActive = true
                row.append(b)
                if row.count == 9 { rows.append(UI.hstack(row, spacing: 2)); row = [] }
            }
            if !row.isEmpty { rows.append(UI.hstack(row, spacing: 2)) }
            sections.append(UI.vstack([UI.group(s.title.uppercased())] + rows, spacing: 2, fill: false))
        }
        let stack = UI.vstack(sections, spacing: 14, fill: false)
        let sv = scrolling(stack, insets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))
        let vc = NSViewController()
        vc.view = sv
        vc.preferredContentSize = NSSize(width: 372, height: 440)
        pop.contentViewController = vc
        pop.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }

    /// Liest ein Bild (oder das Symbol eines Programms), verkleinert es auf höchstens 96 px und liefert Base64-PNG.
    static func encodeImage(_ url: URL) -> String? {
        var img: NSImage?
        if ["png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "heic", "icns", "ico"].contains(url.pathExtension.lowercased()) {
            img = NSImage(contentsOf: url)
        }
        if img == nil { img = NSWorkspace.shared.icon(forFile: url.path) }
        guard let src = img, src.size.width > 0 else { return nil }
        let k = min(1, 96 / max(src.size.width, src.size.height))
        let w = max(1, Int((src.size.width * k).rounded())), h = max(1, Int((src.size.height * k).rounded()))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        src.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])?.base64EncodedString()
    }

    private func pickImage() {
        let p = NSOpenPanel()
        p.title = "Bild für das Segment wählen"
        p.allowedContentTypes = [.image, .application]
        guard p.runModal() == .OK, let url = p.url else { return }
        guard let b64 = SettingsWindow.encodeImage(url) else {
            Alerts.warn("Das Bild konnte nicht gelesen werden", url.lastPathComponent)
            return
        }
        cur.image = b64
        cur.icon = ""
        slotChanged()
    }

    private func pickTarget() {
        let p = NSOpenPanel()
        p.title = "Programm, Datei oder Ordner wählen"
        p.canChooseDirectories = true
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        guard p.runModal() == .OK, let url = p.url else { return }
        let slot = cur
        slot.action.path = url.path
        if slot.label.trimmingCharacters(in: .whitespaces).isEmpty {
            slot.label = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        if !slot.hasIcon, let b64 = SettingsWindow.encodeImage(url) { slot.image = b64 }
        slotChanged()
    }

    private func fillFolderFromFile(_ folder: Slot) {
        guard let url = openJson("Rad in Unterrad einsetzen") else { return }
        do { fillFolder(folder, try SettingsWindow.readWheels(url).0.wheels) }
        catch { Alerts.warn("Die Datei ist keine gültige Kyklos-Datei", error.localizedDescription) }
    }

    /// Setzt die Segmente des ersten Rads als Inhalt des Unterrads ein (Kopie). Liefert die Zahl der Segmente, 0 bei Abbruch.
    @discardableResult
    func fillFolder(_ folder: Slot, _ wheels: [Wheel]) -> Int {
        guard folder.action.type == .folder, slots.contains(where: { $0 === folder }) else {
            inform("Unterrad nicht mehr gewählt", "Das Unterrad-Segment ist nicht mehr gewählt. Wähle es aus und versuche es noch einmal.")
            return 0
        }
        let src = wheels[0]
        let filled = src.slots.filter { !$0.isEmpty }
        if filled.count > Wheel.maxSlots {
            inform("Zu viele Segmente", "Das Rad „\(src.name)“ hat \(filled.count) Segmente, ein Unterrad fasst höchstens \(Wheel.maxSlots).")
            return 0
        }
        if folder.action.slots.contains(where: { !$0.isEmpty }) &&
            !ask("Der bisherige Inhalt dieses Unterrads wird durch die Segmente von „\(src.name)“ ersetzt.", ok: "Ersetzen") { return 0 }
        folder.action.slots = filled
        Wheel.normalize(&folder.action.slots)
        if folder.label.trimmingCharacters(in: .whitespaces).isEmpty { folder.label = src.name }
        loadStage(); loadInspector(); touch()
        if wheels.count > 1 { inform("Rad einsetzen", "Die Datei enthält \(wheels.count) Räder. Eingesetzt wurde das erste: „\(src.name)“.") }
        return filled.count
    }
}
