import AppKit
import Carbon.HIToolbox

/// Eine Taste, wie der Tap sie während einer Makro-Aufnahme in einem anderen Programm gesehen hat.
struct RecordedKey {
    let code: Int               // Mac-Tastencode
    let flags: CGEventFlags
    let time: Int               // Millisekunden
}

/// Macht aus aufgenommenen Tasten Makro-Schritte – dieselben Regeln wie unter Windows (src/MacroRecorder.cs): Jede
/// Taste wird ein Tasten-Schritt, längeres Warten dazwischen eine Pause. Nur mit lettersAsText wird Getipptes zu einem
/// Text-Schritt; die Rücktaste korrigiert dann den gerade getippten Text. Standard sind Einzeltasten: Viele Programme
/// nutzen einzelne Buchstaben als Kürzel, und eingefügter Text löst die nicht aus.
@MainActor
final class MacroRecorder {
    static let minPauseMs = 300

    private(set) var steps: [ActionDef] = []
    var lettersAsText = false
    private var last = 0
    private var started = false
    private var dead: Character?        // gedrückte Tottaste (^ ´ `), wartet auf ihren Buchstaben
    private var deadGap = 0

    func add(_ k: RecordedKey) {
        let (ch, isDead) = MacroRecorder.charOf(k)
        var gap = started ? k.time - last : 0
        started = true
        last = k.time

        if !lettersAsText {
            flushDead()
            addKey(k, gap)
            return
        }
        if isDead, let c = ch?.first {
            flushDead()
            dead = c
            deadGap = gap
            return
        }
        var text = ch
        if let d = dead {
            if let c = text { text = MacroRecorder.compose(d, c); dead = nil; gap = deadGap } else { flushDead() }
        }
        if let t = text { addText(t, gap); return }

        let f = k.flags
        if k.code == kVK_Delete && !f.contains(.maskCommand) && !f.contains(.maskControl) && !f.contains(.maskAlternate) && !f.contains(.maskShift),
           let last = lastText() {
            last.text = String(last.text.dropLast())
            if last.text.isEmpty {
                steps.removeLast()
                if steps.last?.type == .delay { steps.removeLast() }
            }
            return
        }
        addKey(k, gap)
    }

    func finish() -> [ActionDef] {
        flushDead()
        return steps
    }

    private func addKey(_ k: RecordedKey, _ gap: Int) {
        pause(gap)
        let a = ActionDef(.keys)
        a.keys = Chord.key(KeyMap.vk(ofMac: k.code), ctrl: k.flags.contains(.maskCommand), alt: k.flags.contains(.maskAlternate),
                           shift: k.flags.contains(.maskShift), win: k.flags.contains(.maskControl))
        steps.append(a)
    }

    private func lastText() -> ActionDef? { steps.last?.type == .text ? steps.last : nil }

    private func addText(_ s: String, _ gap: Int) {
        if let t = lastText() { t.text += s; return }
        pause(gap)
        let a = ActionDef(.text)
        a.text = s
        steps.append(a)
    }

    private func flushDead() {
        guard let d = dead else { return }
        dead = nil
        addText(String(d), deadGap)
    }

    private func pause(_ gap: Int) {
        guard !steps.isEmpty, gap >= MacroRecorder.minPauseMs else { return }
        let a = ActionDef(.delay)
        a.delayMs = min(60000, (gap + 25) / 50 * 50)
        steps.append(a)
    }

    /// Tottaste plus Buchstabe zum fertigen Zeichen (^ + e = ê); mit Leertaste bleibt das Zeichen selbst.
    static func compose(_ dead: Character, _ ch: String) -> String {
        if ch == " " { return String(dead) }
        let mark: String
        switch dead {
        case "^": mark = "\u{0302}"
        case "´": mark = "\u{0301}"
        case "`": mark = "\u{0300}"
        case "~", "˜": mark = "\u{0303}"
        case "¨": mark = "\u{0308}"
        case "°", "˚": mark = "\u{030A}"
        default: return String(dead) + ch
        }
        let c = (ch + mark).precomposedStringWithCanonicalMapping
        return c.count == ch.count ? c : String(dead) + ch
    }

    /// Das Zeichen, das die Taste tippt, oder nil für Kürzel und Steuertasten. ⌥ zählt wie AltGr unter Windows zum
    /// Zeichen (⌥L = @), ⌘ und ⌃ machen ein Kürzel daraus.
    static func charOf(_ k: RecordedKey) -> (String?, Bool) {
        let f = k.flags
        if f.contains(.maskCommand) || f.contains(.maskControl) { return (nil, false) }
        if [kVK_Delete, kVK_Tab, kVK_Return, kVK_Escape, kVK_ANSI_KeypadEnter, kVK_ForwardDelete].contains(k.code) { return (nil, false) }
        if let vk = KeyMap.fixedBack[k.code], vk != 0x20, !(0x60...0x6F).contains(vk) { return (nil, false) }
        var dead: UInt32 = 0
        let shift = f.contains(.maskShift), option = f.contains(.maskAlternate), caps = f.contains(.maskAlphaShift)
        let s = KeyMap.translate(k.code, shift: shift, option: option, caps: caps, dead: &dead, noDead: false)
        if (s == nil || s!.isEmpty) && dead != 0 {
            var d2: UInt32 = 0
            guard let c = KeyMap.translate(k.code, shift: shift, option: option, caps: caps, dead: &d2, noDead: true),
                  let first = c.unicodeScalars.first, first.value >= 0x20 else { return (nil, false) }
            return (c, true)
        }
        guard let t = s, !t.isEmpty, !t.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return (nil, false) }
        return (t, false)
    }

    /// Zerlegt einen Text in Tasten-Schritte, wie das Tastaturlayout sie tippen würde (Großbuchstaben mit ⇧, @ mit ⌥L).
    /// Zeichen ohne eigene Taste – etwa ê, das eine Tottaste braucht – bleiben als Text dazwischen stehen.
    static func splitText(_ text: String) -> [ActionDef] {
        var out: [ActionDef] = []
        var rest = ""
        func flush() {
            guard !rest.isEmpty else { return }
            let a = ActionDef(.text); a.text = rest; out.append(a)
            rest = ""
        }
        for ch in text.replacingOccurrences(of: "\r\n", with: "\n") {
            var key: Chord?
            if ch == "\n" { key = .key(0x0D) }
            else if ch == "\t" { key = .key(0x09) }
            else if ch == " " { key = .key(0x20) }
            else if let k = KeyMap.keystroke(for: ch) { key = .key(KeyMap.vk(ofMac: k.code), alt: k.option, shift: k.shift) }
            guard let c = key else { rest.append(ch); continue }
            flush()
            let a = ActionDef(.keys); a.keys = c; out.append(a)
        }
        flush()
        return out
    }
}

/// Leiste unten am Bildschirm, solange ein Makro aufgenommen wird. Sie nimmt nie den Fokus, damit die Tasten im
/// Programm landen, in dem aufgenommen wird.
@MainActor
final class RecordBar: NSObject {
    var onDone: ((Bool) -> Void)?           // true: übernehmen, false: verwerfen
    var onLettersAsText: ((Bool) -> Void)?
    private let win: NSPanel
    private let count = UI.label("", color: .secondaryLabelColor)
    private let dot = NSView()

    override init() {
        win = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 52),
                      styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.standardWindowButton(.closeButton)?.isHidden = true
        win.standardWindowButton(.miniaturizeButton)?.isHidden = true
        win.standardWindowButton(.zoomButton)?.isHidden = true
        win.level = .floating
        win.isFloatingPanel = true
        win.becomesKeyOnlyIfNeeded = true
        win.hidesOnDeactivate = false
        win.isMovableByWindowBackground = true
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.cornerRadius = 5
        dot.widthAnchor.constraint(equalToConstant: 10).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 10).isActive = true
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1; pulse.toValue = 0.35; pulse.duration = 0.9; pulse.autoreverses = true; pulse.repeatCount = .infinity
        dot.layer?.add(pulse, forKey: "puls")

        setCount(0)
        let asText = CSwitch("Buchstaben als Text", on: false) { [weak self] on in self?.onLettersAsText?(on) }
        asText.toolTip = "Aus: Jeder Buchstabe wird ein echter Tastendruck – für Programme, die Buchstaben als Kürzel nutzen.\nAn: Getipptes wird ein Text-Schritt und beim Abspielen eingefügt."
        let discard = CButton("Verwerfen") { [weak self] in self?.finish(false) }
        let stop = CButton("Stopp") { [weak self] in self?.finish(true) }
        stop.bezelColor = .controlAccentColor
        for b in [discard, stop] { b.refusesFirstResponder = true }
        let row = UI.hstack([dot, UI.label("Aufnahme läuft", weight: .semibold), count, asText, discard, stop], spacing: 10)
        row.setCustomSpacing(20, after: count)
        row.setCustomSpacing(20, after: asText)
        let box = NSView()
        box.pin(row, NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 12))
        win.contentView = box
    }

    func show() {
        win.contentView?.layoutSubtreeIfNeeded()
        win.setContentSize(win.contentView!.fittingSize)
        let wa = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        win.setFrameOrigin(NSPoint(x: wa.midX - win.frame.width / 2, y: wa.minY + 24))
        win.orderFrontRegardless()
    }

    func setCount(_ n: Int) {
        count.stringValue = n == 0 ? "· tippe in einem anderen Programm" : n == 1 ? "· 1 Schritt" : "· \(n) Schritte"
    }

    func finish(_ keep: Bool) {
        guard win.isVisible else { return }
        win.orderOut(nil)
        onDone?(keep)
    }
}
