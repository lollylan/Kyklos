import AppKit

/// Kleine Tafel am Zeiger: was in der Zwischenablage liegt, oder warum nichts – wie unter Windows (CaptureToast in
/// src/TextCapture.cs). Nimmt keinen Fokus, lässt Klicks durch und verschwindet von selbst.
@MainActor
final class Toast {
    /// Die sichtbare Tafel. Bewusst fest gehalten – sonst verschwindet das Objekt, bevor es sich ausblenden kann, und
    /// das Fenster bliebe stehen.
    private static var current: Toast?

    private let win: NSPanel
    private let icon = NSImageView()
    private let title = UI.label("", size: 13, weight: .semibold)
    private let meta = UI.label("", size: 12)
    private let body = UI.wrap("", size: 12)
    private let sk: Skin
    private let hot: NSColor
    private var at: CGPoint               // Zeiger, Ursprung oben links
    private var timer: Timer?
    private var shown = false
    private(set) var closed = false

    /// Gerätefarben wie im Lückentext: Milchglas wird deckend hell, damit Schrift auf jedem Hintergrund trägt.
    static func plate(_ skin: Skin) -> Skin { skin.decor == .frost ? .hell : skin }

    init(hot: NSColor, skin: Skin, at: CGPoint? = nil) {
        self.hot = hot
        sk = Toast.plate(skin)
        self.at = at ?? KeySender.mouseLocation
        win = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 80), styleMask: [.borderless, .nonactivatingPanel],
                      backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.level = .popUpMenu
        win.ignoresMouseEvents = true
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        title.textColor = sk.text
        meta.textColor = sk.text2
        body.textColor = sk.text2
        body.maximumNumberOfLines = 4
        body.cell?.truncatesLastVisibleLine = true
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 18).isActive = true
        let head = UI.hstack([title, UI.spacer(), meta], spacing: 16)
        let text = UI.vstack([head, body], spacing: 4)
        text.widthAnchor.constraint(equalToConstant: 320).isActive = true
        let row = NSStackView(views: [icon, text])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 12
        let plate = FillWindow.Chassis(fill: sk.chassis, edge: sk.rim, radius: 10)
        plate.pin(row, NSEdgeInsets(top: 12, left: 14, bottom: 13, right: 16))
        win.contentView = plate
    }

    private func setIcon(_ id: String, _ color: NSColor) {
        icon.image = UI.iconImage(id, image: nil, size: 18, color: color)
    }

    private static func preview(_ text: String, wrap: Bool) -> String {
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var p = lines.prefix(3).joined(separator: "\n") + (lines.count > 3 ? " …" : "")
        if p.count > 240 { p = String(p.prefix(238)).trimmingCharacters(in: .whitespaces) + " …" }
        return p
    }

    func busy(_ iconId: String, _ t: String, _ m: String = "") { set(iconId, sk.text2, t, m, nil, 0) }

    /// Die ersten Zeilen, wie sie im Brief stehen – zum Gegenlesen, bevor eingefügt wird.
    func done(_ iconId: String, _ t: String, _ m: String, _ text: String, ms: Int) {
        set(iconId, sk.tint(hot), t, m, Toast.preview(text, wrap: true), ms)
    }

    func fail(_ iconId: String, _ t: String, _ help: String) { set(iconId, sk.text3, t, "", help, 6000) }

    /// Die nächste Meldung erscheint dort, wo der Zeiger jetzt ist.
    func move(to p: CGPoint) { at = p }

    private func set(_ iconId: String, _ iconColor: NSColor, _ t: String, _ m: String, _ b: String?, _ ms: Int) {
        setIcon(iconId, iconColor)
        title.stringValue = t
        meta.stringValue = m
        body.stringValue = b ?? ""
        body.isHidden = (b ?? "").isEmpty
        if !shown { show() } else { place() }
        timer?.invalidate()
        if ms > 0 {
            timer = Timer.scheduledTimer(withTimeInterval: Double(ms) / 1000, repeats: false) { _ in
                MainActor.assumeIsolated { self.hide() }
            }
        }
    }

    private func show() {
        if let c = Toast.current, c !== self { c.close() }
        Toast.current = self
        shown = true
        place()
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        win.alphaValue = motion ? 0 : 1
        win.orderFrontRegardless()
        if motion {
            NSAnimationContext.runAnimationGroup { c in c.duration = 0.13; win.animator().alphaValue = 1 }
        }
    }

    /// Rechts unter dem Zeiger, ganz im Arbeitsbereich; wo kein Platz ist, auf der anderen Seite.
    private func place() {
        win.contentView?.layoutSubtreeIfNeeded()
        win.setContentSize(win.contentView!.fittingSize)
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let p = NSPoint(x: at.x, y: primaryH - at.y)
        let screen = NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main!
        let wa = screen.visibleFrame
        let w = win.frame.width, h = win.frame.height
        var x = p.x + 8, y = p.y - 8 - h
        if x + w > wa.maxX { x = p.x - w - 8 }
        if y < wa.minY { y = p.y + 8 }
        x = max(wa.minX, min(wa.maxX - w, x))
        y = max(wa.minY, min(wa.maxY - h, y))
        win.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func hide() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { close(); return }
        NSAnimationContext.runAnimationGroup({ c in c.duration = 0.22; win.animator().alphaValue = 0 },
                                             completionHandler: { MainActor.assumeIsolated { self.close() } })
    }

    func close() {
        closed = true
        timer?.invalidate()
        if Toast.current === self { Toast.current = nil }
        win.orderOut(nil)
    }

    /// Die Tafel als Ansicht – für die Sichtprüfung.
    var devView: NSView { win.contentView!.layoutSubtreeIfNeeded(); win.setContentSize(win.contentView!.fittingSize); return win.contentView! }
}
