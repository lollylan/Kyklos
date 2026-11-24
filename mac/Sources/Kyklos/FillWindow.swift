import AppKit
import Carbon.HIToolbox

/// Fenster für die Lücken eines Textes – wie unter Windows (src/FillIn.cs): am Mauszeiger, in den Farben des Rads,
/// oben der Text, wie er gleich eingefügt wird (die Lücke, an der du gerade bist, leuchtet in der Segmentfarbe),
/// darunter die Felder. Tab / ⇧Tab, Leertaste, Pfeile, Enter (nächste Lücke, in der letzten: einfügen),
/// ⌘Enter (sofort einfügen), Esc (abbrechen).
///
/// Dasselbe Fenster fragt beim Auslösen eines Makros ab, wie oft seine Schleifen laufen sollen.
@MainActor
final class FillWindow: NSObject {
    // ---------------------------------------------------------------- Bausteine

    /// Ein Fenster ohne Titelleiste, das trotzdem Tastatureingaben bekommt. Esc und Enter landen hier, bevor ein Feld sie
    /// verbraucht.
    final class Panel: NSPanel {
        var onKey: ((NSEvent) -> Bool)?
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
        override func sendEvent(_ e: NSEvent) {
            if e.type == .keyDown, let f = onKey, f(e) { return }
            super.sendEvent(e)
        }
    }

    /// Eine Option zum Ankreuzen (Mehrfachauswahl) oder Wählen (Entweder-oder).
    final class OptionRow: NSView {
        let title: String
        let single: Bool
        var checked = false { didSet { needsDisplay = true } }
        var colors: Colors
        var onToggle: ((OptionRow) -> Void)?
        var onFocus: (() -> Void)?
        var onArrow: ((OptionRow, Int) -> Void)?
        weak var group: NSView?
        private var hovering = false

        init(_ title: String, single: Bool, colors: Colors) {
            self.title = title
            self.single = single
            self.colors = colors
            super.init(frame: .zero)
            heightAnchor.constraint(equalToConstant: 32).isActive = true
        }
        required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        /// Entweder-oder: Tab springt einmal in die Gruppe – auf die gewählte Option, sonst die erste.
        override var canBecomeKeyView: Bool {
            guard single, let g = group else { return true }
            let rows = g.subviews.compactMap { $0 as? OptionRow }
            if let on = rows.first(where: { $0.checked }) { return on === self }
            return rows.first === self
        }
        override func becomeFirstResponder() -> Bool { needsDisplay = true; onFocus?(); return true }
        override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
        override var focusRingType: NSFocusRingType { get { .none } set {} }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with e: NSEvent) { hovering = true; needsDisplay = true }
        override func mouseExited(with e: NSEvent) { hovering = false; needsDisplay = true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

        override func mouseDown(with e: NSEvent) {
            window?.makeFirstResponder(self)
            onToggle?(self)
        }

        override func keyDown(with e: NSEvent) {
            switch Int(e.keyCode) {
            case kVK_Space: onToggle?(self)
            case kVK_DownArrow, kVK_RightArrow: onArrow?(self, 1)
            case kVK_UpArrow, kVK_LeftArrow: onArrow?(self, -1)
            default: super.keyDown(with: e)
            }
        }

        override func draw(_ r: NSRect) {
            let focused = window?.firstResponder === self
            let row = bounds.insetBy(dx: 0.5, dy: 0.5)
            if focused {
                colors.key.setFill()
                let p = NSBezierPath(roundedRect: row, xRadius: 6, yRadius: 6)
                p.fill()
                colors.hot.setStroke()
                p.lineWidth = 1
                p.stroke()
            } else if hovering {
                // Das Fenster öffnet am Zeiger – Überfahren bleibt deshalb ein Hauch, nur der Tastaturfokus tritt hervor.
                NSColor(white: 1, alpha: 0.05).setFill()
                NSBezierPath(roundedRect: row, xRadius: 6, yRadius: 6).fill()
            }
            let box = NSRect(x: 9, y: (bounds.height - 18) / 2, width: 18, height: 18)
            if single {
                let ring = NSBezierPath(ovalIn: box.insetBy(dx: 0.75, dy: 0.75))
                ring.lineWidth = 1.5
                if checked { colors.hot.setFill(); ring.fill(); colors.hot.setStroke() } else { colors.text2.setStroke() }
                ring.stroke()
                if checked {
                    colors.ink.setFill()
                    NSBezierPath(ovalIn: NSRect(x: box.midX - 3.5, y: box.midY - 3.5, width: 7, height: 7)).fill()
                }
            } else {
                let sq = NSBezierPath(roundedRect: box.insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
                sq.lineWidth = 1.5
                if checked { colors.hot.setFill(); sq.fill(); colors.hot.setStroke() } else { colors.text2.setStroke() }
                sq.stroke()
                if checked {
                    let t = NSBezierPath()
                    t.move(to: NSPoint(x: box.minX + 3.5, y: box.minY + 10.2))
                    t.line(to: NSPoint(x: box.minX + 6.4, y: box.minY + 13))
                    t.line(to: NSPoint(x: box.minX + 11.6, y: box.minY + 5.5))
                    t.lineWidth = 2
                    t.lineCapStyle = .round
                    t.lineJoinStyle = .round
                    colors.ink.setStroke()
                    t.stroke()
                }
            }
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: colors.text1]
            let s = NSAttributedString(string: title, attributes: a)
            s.draw(at: NSPoint(x: box.maxX + 10, y: (bounds.height - s.size().height) / 2))
        }
    }

    struct Colors {
        var chassis, rim, hub, hubRim, key, keyHot, text1, text2, text3, ink, hot, hotText: NSColor

        init(skin: Skin?, hot: NSColor) {
            // Milchglas wird hier deckend hell: Hinter einem Fenster, in das getippt wird, soll nichts durchscheinen.
            let sk = skin == nil ? Skin.graphit : skin!.decor == .frost ? Skin.hell : skin!
            chassis = sk.chassis; rim = sk.rim; hub = sk.hub; hubRim = sk.hubRim; key = sk.key; keyHot = sk.keyHot
            text1 = sk.text; text2 = sk.text2; text3 = sk.text3; ink = sk.ink
            self.hot = hot
            hotText = sk.tint(hot)
        }
    }

    /// Fläche mit runden Ecken, Rand und Schatten – das „Gerät“, in dem die Abfrage liegt.
    final class Chassis: NSView {
        let fill: NSColor, edge: NSColor, radius: CGFloat
        init(fill: NSColor, edge: NSColor, radius: CGFloat) {
            self.fill = fill; self.edge = edge; self.radius = radius
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ r: NSRect) {
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            fill.setFill(); p.fill()
            edge.setStroke(); p.lineWidth = 1; p.stroke()
        }
    }

    // ---------------------------------------------------------------- Ablauf

    private let text: String?
    private let gaps: [Gaps.Gap]
    private let countMax: Int
    private let c: Colors
    private let win: Panel
    private let preview = NSTextView()
    private var previewScroll: NSScrollView!
    private var firsts: [NSView] = []       // erstes Bedienelement je Lücke
    private var countError: NSTextField?
    private var active: Gaps.Gap?
    private var cont: CheckedContinuation<Bool, Never>?

    /// Zeigt das Fenster am Zeiger und wartet. Ergebnis ist der Text mit gefüllten Lücken, nil bei Abbruch.
    static func ask(_ text: String, title: String, hot: NSColor, skin: Skin) async -> String? {
        let prev = NSWorkspace.shared.frontmostApplication
        let f = FillWindow(text: text, gaps: Gaps.parse(text), title: title, hot: hot, skin: skin, countMax: 0)
        let ok = await f.run()
        let result = ok ? Gaps.fill(text, f.gaps) : nil
        await giveBack(prev)
        return result
    }

    /// Fragt ab, wie oft die Schleifen eines Makros laufen sollen. nil bei Abbruch.
    static func askCounts(_ names: [String], _ suggested: [Int], max: Int, title: String, hot: NSColor, skin: Skin) async -> [Int]? {
        let prev = NSWorkspace.shared.frontmostApplication
        let gaps = names.enumerated().map { (i, n) -> Gaps.Gap in
            let g = Gaps.Gap(); g.key = "\(i)"; g.name = n; g.value = "\(suggested[i])"; return g
        }
        let f = FillWindow(text: nil, gaps: gaps, title: title, hot: hot, skin: skin, countMax: max)
        let ok = await f.run()
        await giveBack(prev)
        return ok ? f.gaps.map { Int($0.value.trimmingCharacters(in: .whitespaces)) ?? 1 } : nil
    }

    /// Erst weitermachen, wenn das Zielprogramm wirklich wieder vorn ist und seinen Fokus zurückhat.
    static func giveBack(_ app: NSRunningApplication?) async {
        guard let a = app, a.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        WindowFocus.activate(a)
        for _ in 0..<30 where NSWorkspace.shared.frontmostApplication != a {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        try? await Task.sleep(nanoseconds: 80_000_000)
    }

    private init(text: String?, gaps: [Gaps.Gap], title: String, hot: NSColor, skin: Skin, countMax: Int) {
        self.text = text
        self.gaps = gaps
        self.countMax = countMax
        c = Colors(skin: skin, hot: hot)
        win = Panel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        build(title: title)
        render()
    }

    private func label(_ s: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor) -> NSTextField {
        let l = UI.wrap(s, size: size, weight: weight, color: color)
        return l
    }

    private func keyHint(_ key: String, _ what: String) -> NSView {
        let cap = Chassis(fill: c.key, edge: c.rim, radius: 4)
        let k = UI.label(key, size: 11, weight: .semibold, color: c.text1)
        k.setContentCompressionResistancePriority(.required, for: .horizontal)
        cap.pin(k, NSEdgeInsets(top: 1, left: 6, bottom: 2, right: 6))
        let w = UI.label(what, size: 12, color: c.text2)
        w.setContentCompressionResistancePriority(.required, for: .horizontal)
        return UI.hstack([cap, w], spacing: 6)
    }

    private func build(title: String) {
        let root = UI.vstack([], spacing: 0)
        let head = UI.label(title.trimmingCharacters(in: .whitespaces).isEmpty ? "Lücken ausfüllen" : title.trimmingCharacters(in: .whitespaces),
                            size: 15, weight: .semibold, color: c.text1)
        root.addArrangedSubview(head)

        // Das Display: zeigt den Text, wie er gleich im Feld steht.
        if countMax == 0 {
            preview.isEditable = false
            preview.isSelectable = false
            preview.drawsBackground = false
            preview.textContainerInset = .zero
            preview.textContainer?.lineFragmentPadding = 0
            preview.textContainer?.widthTracksTextView = true
            preview.isVerticallyResizable = true
            preview.autoresizingMask = [.width]
            previewScroll = NSScrollView()
            previewScroll.documentView = preview
            previewScroll.drawsBackground = false
            previewScroll.hasVerticalScroller = true
            previewScroll.autohidesScrollers = true
            let display = Chassis(fill: c.hub, edge: c.hubRim, radius: 8)
            display.pin(previewScroll, NSEdgeInsets(top: 11, left: 14, bottom: 12, right: 10))
            root.setCustomSpacing(12, after: head)
            root.addArrangedSubview(display)
        }

        // Die Lücken
        let fields = UI.vstack([], spacing: 0)
        root.setCustomSpacing(18, after: root.arrangedSubviews.last!)
        for g in gaps {
            let name = UI.label(g.name, size: 12, weight: .semibold, color: c.text2)
            if let last = fields.arrangedSubviews.last { fields.setCustomSpacing(18, after: last) }
            fields.addArrangedSubview(name)
            fields.setCustomSpacing(6, after: name)
            if let opts = g.options {
                let list = NSView()
                var rows: [OptionRow] = []
                for (i, o) in opts.enumerated() {
                    let r = OptionRow(o, single: g.single, colors: c)
                    r.group = list
                    r.onFocus = { [weak self] in self?.activate(g) }
                    r.onToggle = { [weak self] row in
                        if g.single {
                            for (k, x) in rows.enumerated() { x.checked = k == i; g.picked[k] = k == i }
                        } else {
                            row.checked.toggle()
                            g.picked[i] = row.checked
                        }
                        self?.render()
                    }
                    r.onArrow = { [weak self] row, dir in
                        let to = max(0, min(rows.count - 1, i + dir))
                        self?.win.makeFirstResponder(rows[to])
                        // Entweder-oder: Die Pfeile wählen zugleich.
                        if g.single { rows[to].onToggle?(rows[to]) }
                    }
                    rows.append(r)
                }
                let col = UI.vstack(rows, spacing: 0)
                list.pin(col, NSEdgeInsets(top: 0, left: -8, bottom: 0, right: 0))
                fields.addArrangedSubview(list)
                firsts.append(rows[0])
            } else {
                let f = CField(g.value) { [weak self] s in g.value = s; self?.render() }
                f.font = .systemFont(ofSize: 13)
                f.textColor = c.text1
                f.backgroundColor = c.key
                f.drawsBackground = true
                f.isBezeled = false
                f.isBordered = false
                f.focusRingType = .none
                let frame = Chassis(fill: c.key, edge: c.rim, radius: 6)
                frame.pin(f, NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
                frame.heightAnchor.constraint(equalToConstant: 34).isActive = true
                let focusWatch = FocusField.watch(f) { [weak self] in self?.activate(g) }
                objc_setAssociatedObject(f, &FocusField.key, focusWatch, .OBJC_ASSOCIATION_RETAIN)
                if countMax > 0 {
                    frame.widthAnchor.constraint(equalToConstant: 88).isActive = true
                    fields.addArrangedSubview(UI.hstack([frame, UI.label("mal", color: c.text2), UI.spacer()]))
                } else {
                    fields.addArrangedSubview(frame)
                }
                firsts.append(f)
            }
        }
        if countMax > 0 {
            let e = UI.label("Bitte eine Zahl von 1 bis \(countMax) eingeben.", size: 12, color: c.hotText)
            e.isHidden = true
            fields.setCustomSpacing(10, after: fields.arrangedSubviews.last!)
            fields.addArrangedSubview(e)
            countError = e
        }
        root.addArrangedSubview(fields)

        // Fußleiste: Tastenhinweise links, Schaltflächen rechts.
        var hints: [NSView] = []
        if countMax == 0 || gaps.count > 1 { hints.append(keyHint("Tab", "weiter")) }
        if gaps.contains(where: { $0.isChoice && !$0.single }) { hints.append(keyHint("Leertaste", "an / aus")) }
        if gaps.contains(where: { $0.single }) { hints.append(keyHint("Pfeile", "wählen")) }
        hints.append(keyHint("↩", gaps.count > 1 ? (countMax > 0 ? "nächste" : "nächste Lücke") : countMax > 0 ? "starten" : "einfügen"))
        let cancel = flatButton("Abbrechen", primary: false) { [weak self] in self?.finish(false) }
        cancel.toolTip = "Esc"
        let ok = flatButton(countMax > 0 ? "Starten" : "Einfügen", primary: true) { [weak self] in self?.finish(true) }
        ok.toolTip = "⌘↩"
        for h in hints { h.setContentCompressionResistancePriority(.required, for: .horizontal) }
        let hintRow = UI.hstack(hints + [UI.spacer()], spacing: 14)
        let buttons = UI.hstack([UI.spacer(), cancel, ok], spacing: 8)
        root.setCustomSpacing(20, after: fields)
        root.addArrangedSubview(hintRow)
        root.setCustomSpacing(14, after: hintRow)
        root.addArrangedSubview(buttons)

        let chassis = Chassis(fill: c.chassis, edge: c.rim, radius: 10)
        chassis.pin(root, NSEdgeInsets(top: 18, left: 20, bottom: 20, right: 20))
        chassis.translatesAutoresizingMaskIntoConstraints = false
        chassis.widthAnchor.constraint(equalToConstant: countMax > 0 ? 360 : 480).isActive = true

        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.level = .floating
        win.isMovableByWindowBackground = true
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.contentView = chassis
        win.autorecalculatesKeyViewLoop = true
        win.onKey = { [weak self] e in self?.key(e) ?? false }
        if countMax == 0 {
            previewScroll.heightAnchor.constraint(equalToConstant: 20).isActive = true
        }
    }

    private func flatButton(_ title: String, primary: Bool, _ action: @escaping () -> Void) -> NSView {
        let b = CButton(title, action)
        b.isBordered = false
        b.wantsLayer = true
        b.layer?.cornerRadius = 6
        b.layer?.backgroundColor = (primary ? c.hot : NSColor.clear).cgColor
        b.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: primary ? .semibold : .regular),
            .foregroundColor: primary ? c.ink : c.text1])
        b.heightAnchor.constraint(equalToConstant: 30).isActive = true
        b.widthAnchor.constraint(greaterThanOrEqualToConstant: primary ? 96 : 88).isActive = true
        b.refusesFirstResponder = true
        return b
    }

    private func run() async -> Bool {
        await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
            cont = k
            win.contentView?.layoutSubtreeIfNeeded()
            fitPreview()
            win.setContentSize(win.contentView!.fittingSize)
            place()
            let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            win.alphaValue = motion ? 0 : 1
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            if motion {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.13
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    win.animator().alphaValue = 1
                }
            }
            if let f = firsts.first { win.makeFirstResponder(f) }
        }
    }

    /// Mittig über dem Zeiger, ganz auf dem Bildschirm; sehr viele Lücken: höchstens so hoch wie der Bildschirm.
    private func place() {
        let p = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main!
        let wa = screen.visibleFrame
        var f = win.frame
        f.size.height = min(f.height, wa.height)
        f.origin.x = max(wa.minX, min(wa.maxX - f.width, p.x - f.width / 2))
        f.origin.y = max(wa.minY, min(wa.maxY - f.height, p.y - f.height / 2))
        win.setFrame(f, display: true)
    }

    private func key(_ e: NSEvent) -> Bool {
        switch Int(e.keyCode) {
        case kVK_Escape:
            finish(false)
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if e.modifierFlags.contains(.command) || e.modifierFlags.contains(.control) { finish(true); return true }
            // Enter springt zur nächsten Lücke; in der letzten fügt es ein.
            let at = currentIndex()
            if at >= 0 && at + 1 < firsts.count { win.makeFirstResponder(firsts[at + 1]) } else { finish(true) }
            return true
        default:
            return false
        }
    }

    private func currentIndex() -> Int {
        guard let r = win.firstResponder as? NSView else { return -1 }
        for (i, f) in firsts.enumerated() {
            if r === f || r.isDescendant(of: f) || f.superview.map({ r.isDescendant(of: $0) && !($0 is NSStackView) }) == true { return i }
            if let tf = f as? NSTextField, let ed = tf.currentEditor(), r === ed { return i }
            if let row = r as? OptionRow, let first = f as? OptionRow, row.group === first.group { return i }
        }
        return -1
    }

    private func activate(_ g: Gaps.Gap) {
        if active === g { return }
        active = g
        render()
    }

    private func render() {
        guard countMax == 0, let text = text else { return }
        let s = NSMutableAttributedString()
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = 20
        para.maximumLineHeight = 20
        let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: c.text2, .paragraphStyle: para]
        var activeRange: NSRange?
        for (lit, gap) in Gaps.pieces(Placeholders.preview(text), gaps) {
            if let l = lit { s.append(NSAttributedString(string: l, attributes: base)); continue }
            guard let g = gap else { continue }
            let v = g.result()
            let hot = g === active
            var a = base
            a[.foregroundColor] = hot ? c.hotText : v.isEmpty ? c.text3 : c.text1
            if hot { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            let piece = NSAttributedString(string: v.isEmpty ? "[\(g.name)]" : v, attributes: a)
            if hot && activeRange == nil { activeRange = NSRange(location: s.length, length: piece.length) }
            s.append(piece)
        }
        preview.textStorage?.setAttributedString(s)
        fitPreview()
        // Lange Texte: die aktive Lücke in den sichtbaren Bereich holen.
        if let r = activeRange { preview.scrollRangeToVisible(r) }
    }

    private var previewHeight: NSLayoutConstraint?

    private func fitPreview() {
        guard countMax == 0, let lm = preview.layoutManager, let tc = preview.textContainer else { return }
        let width = 480 - 40 - 24.0
        preview.frame.size.width = width
        tc.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let h = min(140, max(20, ceil(lm.usedRect(for: tc).height)))
        if previewHeight == nil { previewHeight = previewScroll.constraints.first { $0.firstAttribute == .height } }
        if previewHeight?.constant != h {
            previewHeight?.constant = h
            if win.isVisible {
                win.contentView?.layoutSubtreeIfNeeded()
                let size = win.contentView!.fittingSize
                var f = win.frame
                f.origin.y += f.height - size.height
                f.size = size
                win.setFrame(f, display: true)
            }
        }
    }

    private func finish(_ ok: Bool) {
        guard let k = cont else { return }
        if ok && !countsValid() { return }
        cont = nil
        win.orderOut(nil)
        k.resume(returning: ok)
    }

    private func countsValid() -> Bool {
        guard countMax > 0 else { return true }
        for (i, g) in gaps.enumerated() {
            if let v = Int(g.value.trimmingCharacters(in: .whitespaces)), v >= 1 && v <= countMax { continue }
            countError?.isHidden = false
            win.makeFirstResponder(firsts[i])
            return false
        }
        return true
    }

    // ---------------------------------------------------------------- Sichtprüfung

    /// Baut das Fenster mit Beispielwerten und liefert seinen Inhalt – für --dev-fill.
    static func devBuild(_ text: String, title: String, hot: NSColor, skin: Skin, fill: ([Gaps.Gap]) -> Void, focus: Int) -> NSView {
        let f = FillWindow(text: text, gaps: Gaps.parse(text), title: title, hot: hot, skin: skin, countMax: 0)
        fill(f.gaps)
        if focus >= 0 && focus < f.gaps.count { f.active = f.gaps[focus] }
        // Kästchen und Felder auf die vorgegebenen Werte setzen.
        for (i, first) in f.firsts.enumerated() {
            let g = f.gaps[i]
            if let tf = first as? CField { tf.stringValue = g.value }
            if let row = first as? OptionRow, let group = row.group {
                for (k, r) in group.subviews.flatMap({ $0.subviews }).compactMap({ $0 as? OptionRow }).enumerated() where k < g.picked.count {
                    r.checked = g.picked[k]
                }
            }
        }
        f.render()
        f.win.contentView?.layoutSubtreeIfNeeded()
        f.win.setContentSize(f.win.contentView!.fittingSize)
        return f.win.contentView!
    }
}

/// Meldet, wenn ein Textfeld den Fokus bekommt (NSTextField sagt das selbst nicht).
final class FocusField: NSObject {
    static var key = 0
    private var obs: NSObjectProtocol?

    static func watch(_ f: NSTextField, _ onFocus: @escaping () -> Void) -> FocusField {
        let w = FocusField()
        w.obs = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { [weak f] _ in
            guard let f = f, let win = f.window, let ed = f.currentEditor(), win.firstResponder === ed else { return }
            if !w.had { w.had = true; ed.selectAll(nil); onFocus() }
        }
        w.lost = NotificationCenter.default.addObserver(forName: NSControl.textDidEndEditingNotification, object: f, queue: .main) { _ in
            w.had = false
        }
        return w
    }

    private var had = false
    private var lost: NSObjectProtocol?

    deinit {
        if let o = obs { NotificationCenter.default.removeObserver(o) }
        if let o = lost { NotificationCenter.default.removeObserver(o) }
    }
}
