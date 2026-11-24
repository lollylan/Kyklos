import AppKit
import CoreImage

/// Ein Fenster, das nie den Fokus nimmt und Klicks durchlässt.
final class WheelPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Das Rad am Mauszeiger – derselbe Ablauf wie unter Windows (src/Overlay.cs): Halten → Wählen → Loslassen.
/// Auswahl und Klicks kommen über den Tap, die Zeigerposition wird pro Bild abgefragt.
///
/// Zwei Fenster wechseln sich ab: Ein Unterrad erscheint im anderen Fenster, während das alte Rad in seinem stehen
/// bleibt und zurücktritt.
@MainActor
final class Overlay {
    enum Mode { case closed, held, sticky, closing }

    static let openSeconds = 0.13, subOpenSeconds = 0.17, closeSeconds = 0.11, tapSeconds = 0.28, dwellSeconds = 0.45

    @MainActor final class Layer {
        let view = WheelView(frame: .zero)
        let win: WheelPanel
        var recedeAt = 0.0
        /// Milchglas: das System zeichnet weichgezeichnet, was hinter dem Fenster liegt – ausgeschnitten auf die Scheibe.
        let glass = NSVisualEffectView()
        private let mask = CAShapeLayer()

        init() {
            win = WheelPanel(contentRect: NSRect(x: -10000, y: -10000, width: 64, height: 64),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
            win.ignoresMouseEvents = true
            win.level = .screenSaver
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            win.isReleasedWhenClosed = false
            win.hidesOnDeactivate = false
            win.animationBehavior = .none
            let box = NSView()
            glass.material = .fullScreenUI
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.appearance = NSAppearance(named: .aqua)
            glass.wantsLayer = true
            glass.layer?.mask = mask
            glass.isHidden = true
            box.addSubview(glass)
            box.addSubview(view)
            win.contentView = box
        }

        /// Fenstergröße setzen; Rad und Glas füllen es.
        func resize(_ size: NSSize) {
            view.frame = NSRect(origin: .zero, size: size)
            glass.frame = view.frame
        }

        /// Glas auf die Scheibe zuschneiden, wie sie gerade gezeichnet ist (wächst beim Öffnen mit).
        func syncGlass() {
            // Nur als Ersatz, wenn es kein eigenes Bild vom Bildschirm gibt (Freigabe „Bildschirmaufnahme“ fehlt).
            let on = view.skin.decor == .frost && view.backdrop == nil && view.drawnAlpha > 0.004
            glass.isHidden = !on
            guard on else { return }
            let r = view.outer * view.drawnScale
            let c = CGPoint(x: glass.bounds.midX, y: glass.bounds.midY)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mask.path = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
            CATransaction.commit()
            glass.alphaValue = view.drawnAlpha
        }

        var showing: Bool { win.isVisible }

        func retire() {
            guard win.isVisible else { return }
            view.fade = 0
            view.display()
            glass.isHidden = true
            win.orderOut(nil)
        }
    }

    private weak var host: AppHost?
    private let layers = [Layer(), Layer()]
    private var cur: Layer
    private var old: Layer?
    private let clock = Date()
    private var mode = Mode.closed
    private var slots: [Slot] = []
    private var origin = CGPoint.zero, center = CGPoint.zero
    private var scale: CGFloat = 1
    private var last = 0.0, openAt = 0.0, openDuration = Overlay.openSeconds, closeAt = 0.0, downAt = 0.0, dwellAt = 0.0
    private var dwell = -1
    private var timer: Timer?
    private var motion = true
    private var backdrop: CGImage?           // Milchglas: der Bildschirm, wie er vor dem Öffnen aussah
    private var backdropOf = CGRect.zero     // abgegriffener Bereich, Ursprung oben links
    private var capturing = false
    private var serial = 0                   // zählt die Öffnungen – eine späte Aufnahme gehört nur zu ihrer

    init(host: AppHost) {
        self.host = host
        cur = layers[0]
    }

    private var view: WheelView { cur.view }
    private func other(_ l: Layer) -> Layer { l === layers[0] ? layers[1] : layers[0] }
    var isOpen: Bool { mode == .held || mode == .sticky }
    private var now: Double { Date().timeIntervalSince(clock) }

    func open(_ wheel: Wheel) {
        guard !isOpen, let host = host else { return }
        scale = CGFloat(host.config.settings.scale)
        origin = KeySender.mouseLocation
        downAt = now
        backdrop = nil
        serial += 1
        show(wheel.slots, title: wheel.name, at: origin, mode: .held)
    }

    /// Bildschirm unter einem Punkt (Koordinaten mit Ursprung oben links).
    private static func screen(at p: CGPoint) -> (NSScreen, CGRect)? {
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        for s in NSScreen.screens {
            let f = s.frame
            let top = CGRect(x: f.minX, y: primaryH - f.maxY, width: f.width, height: f.height)
            if top.contains(p) { return (s, top) }
        }
        if let s = NSScreen.main {
            let f = s.frame
            return (s, CGRect(x: f.minX, y: primaryH - f.maxY, width: f.width, height: f.height))
        }
        return nil
    }

    private func show(_ slots: [Slot], title: String, at p: CGPoint, mode m: Mode) {
        guard let host = host else { return }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let sub = cur.showing && isOpen
        let skin = sub ? cur.view.skin : Skin.get(host.config.settings.skin)
        if cur.showing {
            let prev = cur
            if let o = old { o.retire(); old = nil }
            cur = other(prev)
            if sub && !reduce {
                old = prev
                prev.recedeAt = now
                prev.view.pointerOn = false
            } else { prev.retire() }
        }
        let v = view
        v.skin = skin
        v.recede = 0
        self.slots = slots
        let outer = WheelView.outerFor(slots.count)

        // Milchglas: einmal pro Öffnen abgreifen, solange das Rad noch nicht auf dem Bildschirm liegt – ein Bereich um den
        // Zeiger, der auch Unterräder abdeckt. Unterräder nutzen dasselbe Bild.
        // Die Aufnahme braucht einen Augenblick: Bis sie da ist, steht das Ersatzglas, dann liegt das echte darunter.
        if skin.decor == .frost && backdrop == nil && !capturing && CGPreflightScreenCaptureAccess(), let (_, sr) = Overlay.screen(at: p) {
            let reach = 2 * WheelView.halfExtent * scale
            let rect = CGRect(x: p.x - reach, y: p.y - reach, width: 2 * reach, height: 2 * reach).intersection(sr)
            backdropOf = rect
            capturing = true
            let session = serial
            Task { @MainActor [weak self] in
                let shot = await ScreenShot.grab(rect)
                let img = shot.flatMap { Overlay.blur($0, points: rect.width) }
                guard let self = self else { return }
                self.capturing = false
                guard self.serial == session, self.mode != .closed, let i = img else { return }
                self.backdrop = i
                for l in self.layers where l.view.skin.decor == .frost {
                    let origin = CGPoint(x: l.win.frame.minX, y: (NSScreen.screens.first?.frame.height ?? 0) - l.win.frame.maxY)
                    l.view.backdrop = i
                    l.view.backdropRect = CGRect(x: rect.minX - origin.x, y: rect.minY - origin.y, width: rect.width, height: rect.height)
                    l.view.display()
                    l.syncGlass()
                }
            }
        }

        // Die Scheibe bleibt ganz auf dem Bildschirm; rückt die Mitte, kommt der Zeiger mit.
        var c = p
        if let (_, r) = Overlay.screen(at: p) {
            let half = ceil((outer + 10) * scale)
            if r.width > 2 * half { c.x = max(r.minX + half, min(r.maxX - half, c.x)) }
            if r.height > 2 * half { c.y = max(r.minY + half, min(r.maxY - half, c.y)) }
        }
        center = c
        if c != p { KeySender.moveMouse(to: c) }

        v.scale = scale
        v.editMode = false
        v.hover = -1
        v.flash = -1
        v.pointerOn = false
        motion = !reduce
        v.motion = motion
        v.openT = motion ? 0 : 1
        v.fade = 1
        v.deeper = sub
        openDuration = sub ? Overlay.subOpenSeconds : Overlay.openSeconds
        v.setContent(slots, title: title, hint: "Mitte bricht ab")
        v.gazeTarget = CGPoint(x: (p.x - c.x) / scale, y: (p.y - c.y) / scale)
        let halfWin = ceil(WheelView.halfExtent * scale)
        v.backdrop = skin.decor == .frost ? backdrop : nil
        v.backdropRect = CGRect(x: backdropOf.minX - (c.x - halfWin), y: backdropOf.minY - (c.y - halfWin),
                                width: backdropOf.width, height: backdropOf.height)
        v.resetDecor()

        let half = ceil(WheelView.halfExtent * scale)
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let frame = NSRect(x: c.x - half, y: primaryH - c.y - half, width: 2 * half, height: 2 * half)
        cur.win.setFrame(frame, display: false)
        cur.resize(frame.size)
        v.display()
        cur.syncGlass()
        cur.win.orderFrontRegardless()

        mode = m
        openAt = now
        last = openAt
        dwell = -1
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.frame() } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    nonisolated(unsafe) private static let ci = CIContext(options: [.useSoftwareRenderer: false])

    /// Verkleinert ein Bildschirmbild und zeichnet es weich – wie unter Windows (src/Backdrop.cs), rund 20 Punkte.
    nonisolated static func blur(_ shot: CGImage, points: CGFloat) -> CGImage? {
        let rect = CGRect(x: 0, y: 0, width: points, height: points)
        let k: CGFloat = 1.0 / 6 * rect.width / CGFloat(shot.width) * 2      // auf ein Drittel der Punktgröße
        var img = CIImage(cgImage: shot).transformed(by: CGAffineTransform(scaleX: k, y: k))
        let extent = img.extent
        img = img.clampedToExtent().applyingGaussianBlur(sigma: 20 * k * CGFloat(shot.width) / rect.width).cropped(to: extent)
        return ci.createCGImage(img, from: extent)
    }

    /// Segment unter dem Zeiger, frisch gemessen (-1 = Mitte).
    private func probe() -> (index: Int, dist: CGFloat, angle: CGFloat, p: CGPoint) {
        let p = KeySender.mouseLocation
        let dx = (p.x - center.x) / scale, dy = (p.y - center.y) / scale
        let dist = sqrt(dx * dx + dy * dy)
        let angle = atan2(dy, dx)
        if dist < WheelView.deadZone || slots.isEmpty { return (-1, dist, angle, p) }
        return (WheelView.indexFromAngle(angle, slots.count), dist, angle, p)
    }

    private func frame() {
        let t0 = now, dt = min(0.05, t0 - last)
        last = t0

        if let o = old {
            let t = (t0 - o.recedeAt) / WheelView.recedeSeconds
            if t >= 1 { o.retire(); old = nil }
            else {
                o.view.recede = CGFloat(t)
                _ = o.view.tick(dt)
                o.view.display()
                o.syncGlass()
            }
        }

        if mode == .closing {
            let t = (t0 - closeAt) / Overlay.closeSeconds
            if t >= 1 { finish() }
            else {
                view.fade = CGFloat(1 - t * t)
                _ = view.tick(dt)
                view.display()
                cur.syncGlass()
            }
        } else if mode != .closed { steer(t0, dt) }

        if mode == .closed && old == nil && !layers[0].showing && !layers[1].showing {
            timer?.invalidate()
            timer = nil
        }
    }

    private func steer(_ t0: Double, _ dt: Double) {
        let v = view
        let (hover, dist, angle, p) = probe()
        let dirty = hover != v.hover || v.openT < 1 || (hover >= 0 && abs(angle - v.pointerAngle) > 0.004) || v.pointerOn != (hover >= 0)
        v.openT = motion ? CGFloat(min(1, (t0 - openAt) / openDuration)) : 1
        v.hover = hover
        v.pointerOn = hover >= 0
        v.pointerAngle = angle
        v.gazeTarget = CGPoint(x: cos(angle) * dist, y: sin(angle) * dist)

        // Unterrad: am Außenrand sofort, sonst nach kurzem Verweilen auf der Taste.
        if hover >= 0 && slots[hover].action.type == .folder && slots[hover].action.slots.count >= Wheel.minSlots {
            if dwell != hover { dwell = hover; dwellAt = t0 }
            if dist >= WheelView.outerFor(slots.count) - 6 || t0 - dwellAt > Overlay.dwellSeconds {
                _ = v.tick(dt)
                v.display()
                show(slots[hover].action.slots, title: slots[hover].displayLabel, at: p, mode: mode)
                return
            }
        } else { dwell = -1 }

        if v.tick(dt) || dirty {
            v.display()
            cur.syncGlass()
        }
    }

    func onTriggerUp() {
        guard mode == .held, let host = host else { return }
        let (hover, _, _, p) = probe()
        if hover >= 0 { commit(hover, p) }
        else if host.config.settings.tapSticky && now - downAt < Overlay.tapSeconds { mode = .sticky }
        else { cancel() }
    }

    func onClick() {
        guard isOpen else { return }
        let (hover, _, _, p) = probe()
        if hover >= 0 { commit(hover, p) } else { cancel() }
    }

    func onRepress() { if mode == .sticky { cancel() } }

    func cancel() {
        guard isOpen else { return }
        close(-1)
    }

    private func commit(_ index: Int, _ cursor: CGPoint) {
        let slot = slots[index]
        let a = slot.action
        if a.type == .none { cancel(); return }
        if a.type == .folder {
            if a.slots.count < Wheel.minSlots { cancel(); return }
            show(a.slots, title: slot.displayLabel, at: cursor, mode: .sticky)
            return
        }
        close(index)
        host?.run(a, origin: slot)
    }

    private func close(_ flash: Int) {
        view.flash = flash
        view.hover = -1
        view.pointerOn = false
        mode = .closing
        closeAt = now
        InputHook.shared.endSession()
        if (host?.config.settings.restoreCursor ?? true) || center != origin { KeySender.moveMouse(to: origin) }
        if !motion { finish() }
    }

    private func finish() {
        mode = .closed
        cur.retire()
        if let o = old { o.retire(); old = nil }
    }
}
