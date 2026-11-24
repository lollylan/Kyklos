import AppKit
import Carbon.HIToolbox
import Vision
import ScreenCaptureKit

/// Text erkennen – wie unter Windows (src/TextCapture.cs): Der Bildschirm unter dem Zeiger wird eingefroren und
/// abgedunkelt, mit gedrückter Maustaste wird ein Rahmen um den Text aufgezogen, der erkannte Text landet in der
/// Zwischenablage, und eine Tafel am Zeiger zeigt die ersten Zeilen zum Gegenlesen.
///
/// Erkannt wird mit der in macOS eingebauten Texterkennung (Vision): alles bleibt auf dem Mac, nichts geht ins
/// Internet. Korrigiert wird nichts – Zahlen und Dosierungen bleiben so, wie sie im Bild stehen.
@MainActor
enum TextCapture {
    /// false bei Abbruch oder ohne erkannten Text – ein Makro hält dann an, statt Altes einzufügen.
    static func run(hot: NSColor, skin: Skin) async -> Bool {
        let prev = NSWorkspace.shared.frontmostApplication
        // Das Rad blendet gerade aus; auf dem eingefrorenen Bild soll es nicht mehr zu sehen sein.
        try? await Task.sleep(nanoseconds: 200_000_000)

        if !CGPreflightScreenCaptureAccess() {
            ScreenShot.requestAccess(openSettings: false)
            Toast(hot: hot, skin: skin).fail("v:texterkennung", "Freigabe „Bildschirmaufnahme“ nötig",
                "Systemeinstellungen › Datenschutz & Sicherheit › Aufnahme von Bildschirm & Systemaudio: Kyklos einschalten und Kyklos danach neu starten (macOS bietet das an).")
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(u) }
            return false
        }

        let pick = await CaptureWindow.pick(hot: hot, skin: skin)
        await FillWindow.giveBack(prev)
        guard let (image, release) = pick else { return false }

        let toast = Toast(hot: hot, skin: skin, at: release)
        var finished = false
        let job = Task.detached { () -> String? in try? recognize(image) }
        // Kurze Erkennungen ohne Zwischenstand, sonst flackert die Meldung.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if !finished { toast.busy("v:texterkennung", "Text wird erkannt …") }
        }
        let text = await job.value
        finished = true

        guard let t = text else {
            toast.fail("v:texterkennung", "Texterkennung fehlgeschlagen", "Bitte noch einmal versuchen.")
            return false
        }
        if t.isEmpty {
            toast.fail("v:texterkennung", "Kein Text erkannt", "Den Ausschnitt größer zoomen und noch einmal markieren.")
            return false
        }
        // Wie bei den Bausteinen: Zwischenablage-Verläufe werden gebeten, Patientendaten nicht zu behalten.
        Clipboard.set(t)
        let lines = t.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        toast.done("v:haken", "Text kopiert", lines == 1 ? "1 Zeile" : "\(lines) Zeilen", t, ms: 2600)
        return true
    }

    /// Erkennt den Text eines Bilds. Zeilen werden nach ihrer Lage zusammengesetzt, sodass Tabellenzeilen (Wert, Einheit,
    /// Referenz) zusammenbleiben; ein größerer Abstand zwischen zwei Zeilen wird zur Leerzeile.
    nonisolated static func recognize(_ image: CGImage) throws -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        req.recognitionLanguages = ["de-DE", "en-US"]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        struct Piece { let text: String; let x: CGFloat; let top: CGFloat; let bottom: CGFloat }
        let pieces: [Piece] = (req.results ?? []).compactMap { o in
            guard let s = o.topCandidates(1).first?.string, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            let b = o.boundingBox     // normiert, Ursprung unten links
            return Piece(text: s, x: b.minX, top: 1 - b.maxY, bottom: 1 - b.minY)
        }
        if pieces.isEmpty { return "" }
        var lines: [[Piece]] = []
        for p in pieces.sorted(by: { ($0.top + $0.bottom) < ($1.top + $1.bottom) }) {
            if var last = lines.last, let ref = last.first {
                let overlap = min(ref.bottom, p.bottom) - max(ref.top, p.top)
                if overlap > 0.5 * min(ref.bottom - ref.top, p.bottom - p.top) {
                    last.append(p)
                    lines[lines.count - 1] = last
                    continue
                }
            }
            lines.append([p])
        }
        let heights = lines.compactMap { $0.first.map { $0.bottom - $0.top } }.sorted()
        let typical = heights[heights.count / 2]
        var out: [String] = []
        var prevBottom: CGFloat?
        for l in lines {
            let top = l.map { $0.top }.min()!, bottom = l.map { $0.bottom }.max()!
            if let pb = prevBottom, top - pb > typical * 0.9 { out.append("") }
            out.append(l.sorted { $0.x < $1.x }.map { $0.text }.joined(separator: "   "))
            prevBottom = bottom
        }
        return out.joined(separator: "\n")
    }
}

/// Bildschirm unter dem Zeiger als Bild (braucht die Freigabe „Bildschirmaufnahme“).
enum ScreenShot {
    /// Trägt Kyklos unter „Aufnahme von Bildschirm & Systemaudio“ ein und öffnet diese Seite. macOS nimmt ein Programm
    /// erst in die Liste auf, wenn es wirklich aufzunehmen versucht – nur zu fragen genügt nicht.
    static func requestAccess(openSettings: Bool = true) {
        if openSettings, let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(u)
        }
        Task {
            if #available(macOS 14.0, *) {
                _ = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            } else {
                _ = CGRequestScreenCaptureAccess()
                _ = legacyGrab(CGRect(x: 0, y: 0, width: 4, height: 4))
            }
        }
    }

    /// Bildschirmbereich (Ursprung oben links, Punkte) ohne die Fenster von Kyklos selbst.
    static func grab(_ rect: CGRect) async -> CGImage? {
        guard #available(macOS 14.0, *) else { return legacyGrab(rect) }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return nil }
        let mid = CGPoint(x: rect.midX, y: rect.midY)
        guard let display = content.displays.first(where: { $0.frame.contains(mid) }) ?? content.displays.first else { return nil }
        let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
        let cfg = SCStreamConfiguration()
        let local = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        let scale = await MainActor.run { () -> CGFloat in
            NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == display.displayID }?.backingScaleFactor ?? 2
        }
        cfg.sourceRect = local
        cfg.width = max(1, Int(local.width * scale))
        cfg.height = max(1, Int(local.height * scale))
        cfg.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
    }

    /// Ältere Schnittstelle für macOS 13.
    static func legacyGrab(_ rectTopLeft: CGRect) -> CGImage? {
        typealias Fn = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> Unmanaged<CGImage>?
        guard let h = dlopen(nil, RTLD_NOW), let sym = dlsym(h, "CGWindowListCreateImage") else { return nil }
        let f = unsafeBitCast(sym, to: Fn.self)
        // optionOnScreenOnly, kCGNullWindowID, bestResolution
        return f(rectTopLeft, 1 << 0, 0, 1 << 3)?.takeRetainedValue()
    }
}

/// Das eingefrorene, abgedunkelte Bild, auf dem der Rahmen aufgezogen wird.
@MainActor
final class CaptureWindow: NSObject {
    final class Win: NSWindow {
        var onKey: ((NSEvent) -> Void)?
        override var canBecomeKey: Bool { true }
        override func keyDown(with e: NSEvent) { onKey?(e) }
    }

    final class Stage: NSView {
        var shot: CGImage?
        var sel: CGRect?
        var hot: NSColor = .orange
        var onDown: ((CGPoint) -> Void)?, onDrag: ((CGPoint) -> Void)?, onUp: ((CGPoint) -> Void)?, onCancel: (() -> Void)?
        override var isFlipped: Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }

        override func draw(_ r: NSRect) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            if let s = shot {
                ctx.saveGState()
                ctx.translateBy(x: 0, y: bounds.height)
                ctx.scaleBy(x: 1, y: -1)
                ctx.interpolationQuality = .none
                ctx.draw(s, in: bounds)
                ctx.restoreGState()
            }
            // Der Schleier ist das Gerät selbst: Graphit über dem Bildschirm, ausgespart, wo der Rahmen liegt.
            ctx.saveGState()
            ctx.addRect(bounds)
            if let s = sel { ctx.addRect(s) }
            ctx.setFillColor(NSColor(srgbRed: 0x15 / 255, green: 0x16 / 255, blue: 0x1A / 255, alpha: 0.55).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
            if let s = sel {
                // Rahmen in der Segmentfarbe, außen eine Graphit-Haarlinie – sichtbar auf weißem Papier wie auf dunklen Fenstern.
                ctx.setStrokeColor(hexColor("#15161A")!.cgColor)
                ctx.setLineWidth(1)
                ctx.stroke(s.insetBy(dx: -1.5, dy: -1.5))
                ctx.setStrokeColor(hot.cgColor)
                ctx.setLineWidth(2)
                ctx.stroke(s)
            }
        }

        override func mouseDown(with e: NSEvent) { onDown?(convert(e.locationInWindow, from: nil)) }
        override func mouseDragged(with e: NSEvent) { onDrag?(convert(e.locationInWindow, from: nil)) }
        override func mouseUp(with e: NSEvent) { onUp?(convert(e.locationInWindow, from: nil)) }
        override func rightMouseDown(with e: NSEvent) { onCancel?() }
    }

    private let win: Win
    private let stage = Stage()
    private let hint: NSView
    private let shot: CGImage
    private let screenTop: CGRect        // Bildschirm, Ursprung oben links
    private var start: CGPoint?
    private var cont: CheckedContinuation<(CGImage, CGPoint)?, Never>?
    private var resign: NSObjectProtocol?

    /// Zeigt das eingefrorene Bild und wartet auf den Rahmen. nil bei Abbruch.
    static func pick(hot: NSColor, skin: Skin) async -> (CGImage, CGPoint)? {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return nil }
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let f = screen.frame
        let top = CGRect(x: f.minX, y: primaryH - f.maxY, width: f.width, height: f.height)
        guard let img = await ScreenShot.grab(top) else { return nil }
        let w = CaptureWindow(screen: screen, top: top, shot: img, hot: hot, skin: skin)
        return await w.run()
    }

    private init(screen: NSScreen, top: CGRect, shot: CGImage, hot: NSColor, skin: Skin) {
        self.shot = shot
        screenTop = top
        win = Win(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        let sk = Toast.plate(skin)
        let t1 = UI.label("Rahmen um den Text aufziehen", size: 14, weight: .semibold, color: sk.text)
        let t2 = UI.label("Esc oder Rechtsklick bricht ab", size: 12, color: sk.text2)
        let plate = FillWindow.Chassis(fill: sk.chassis, edge: sk.rim, radius: 10)
        let icon = NSImageView(image: UI.iconImage("v:texterkennung", image: nil, size: 20, color: sk.tint(hot)))
        plate.pin(UI.hstack([icon, UI.vstack([t1, t2], spacing: 2, fill: false)], spacing: 12), NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 18))
        hint = plate
        super.init()
        stage.shot = shot
        stage.hot = hot
        win.level = .screenSaver
        win.isOpaque = true
        win.backgroundColor = .black
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        win.contentView = stage
        hint.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(hint)
        NSLayoutConstraint.activate([
            hint.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            hint.topAnchor.constraint(equalTo: stage.topAnchor, constant: 48)
        ])
        stage.onDown = { [weak self] p in
            self?.start = p
            self?.hint.isHidden = true
        }
        stage.onDrag = { [weak self] p in
            guard let self = self, let s = self.start else { return }
            self.stage.sel = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y)).integral
            self.stage.needsDisplay = true
        }
        stage.onUp = { [weak self] p in
            guard let self = self else { return }
            guard let r = self.stage.sel, r.width >= 6, r.height >= 6 else {
                // Nur geklickt: weiter warten, der Hinweis kommt wieder.
                self.start = nil; self.stage.sel = nil; self.hint.isHidden = false; self.stage.needsDisplay = true
                return
            }
            self.finish(r, release: CGPoint(x: self.screenTop.minX + p.x, y: self.screenTop.minY + p.y))
        }
        stage.onCancel = { [weak self] in self?.finish(nil, release: .zero) }
        win.onKey = { [weak self] e in if Int(e.keyCode) == kVK_Escape { self?.finish(nil, release: .zero) } }
    }

    private func run() async -> (CGImage, CGPoint)? {
        await withCheckedContinuation { k in
            cont = k
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            win.makeFirstResponder(stage)
            // Ein anderes Fenster drängt sich vor (⌘Tab): abbrechen.
            resign = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: win, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish(nil, release: .zero) }
            }
        }
    }

    private func finish(_ sel: CGRect?, release: CGPoint) {
        guard let k = cont else { return }
        cont = nil
        if let o = resign { NotificationCenter.default.removeObserver(o) }
        win.orderOut(nil)
        guard let r = sel else { k.resume(returning: nil); return }
        // Punkte → Pixel des Bildschirmfotos (Retina: meist doppelt).
        let sx = CGFloat(shot.width) / stage.bounds.width, sy = CGFloat(shot.height) / stage.bounds.height
        let px = CGRect(x: r.minX * sx, y: r.minY * sy, width: r.width * sx, height: r.height * sy).integral
        guard let crop = shot.cropping(to: px) else { k.resume(returning: nil); return }
        k.resume(returning: (crop, release))
    }
}
