import AppKit
import Carbon.HIToolbox

/// Globale Tastatur- und Mausüberwachung über einen Event-Tap. Er läuft auf einem eigenen Thread, damit die Eingabe
/// des ganzen Systems nie auf die Oberfläche warten muss; der Rückruf entscheidet nur „schlucken oder durchlassen“
/// und reicht alles Weitere an den Hauptthread.
///
/// Wie unter Windows öffnet nur die Auslösetaste allein (bzw. genau mit den eingestellten Zusatztasten) das Rad;
/// ⇧ + ^ und alle anderen Kombinationen gehen unverändert an das Programm.
final class InputHook {
    struct Binding {
        let trigger: Chord
        let macCode: Int        // bei Tasten: der Mac-Tastencode, bei Maustasten: 1–3
        let wheelId: String
        let apps: [AppScope]
    }

    static let shared = InputHook()

    /// Kennzeichnet Eingaben, die Kyklos selbst erzeugt – der Tap lässt sie durch.
    static let signature: Int64 = 0x4B594B4C

    var onTriggerDown: ((Binding) -> Void)?
    var onTriggerUp: (() -> Void)?
    var onRepress: (() -> Void)?
    var onClick: (() -> Void)?
    var onCancel: (() -> Void)?
    /// Wartet ein Feld auf eine Taste: bekommt Mac-Tastencode bzw. Maustaste samt Zusatztasten; nil = abgebrochen.
    var recordCallback: ((_ mouse: Bool, _ code: Int, _ flags: CGEventFlags) -> Void)?
    var recordAllowMouse = false
    /// Solange ein Makro aufgenommen wird: bekommt jede Taste, die in einem anderen Programm gedrückt wird.
    var macroSink: ((RecordedKey) -> Void)?
    var recordAllowEscape = false

    // Alles Folgende teilen sich Hauptthread und Tap-Thread – nur unter dem Schloss anfassen.
    private let lock = NSLock()
    private var bindings: [Binding] = []
    private var active: Binding?
    private var released = false
    private var eaten = Set<Int>()        // Tasten, deren Drücken geschluckt wurde – ihr Loslassen muss auch weg
    private var _paused = false
    private var _watchEscape = false
    private var _loopAborted = false
    private var recording = false
    private var macroRecording = false

    private var tap: CFMachPort?
    private var thread: Thread?

    var installed: Bool { tap != nil }

    var paused: Bool {
        get { locked { _paused } }
        set { locked { _paused = newValue } }
    }

    /// Solange eine Schleife läuft: Esc geht nicht ans Programm, sondern setzt loopAborted.
    var watchEscape: Bool {
        get { locked { _watchEscape } }
        set { locked { _watchEscape = newValue } }
    }

    var loopAborted: Bool {
        get { locked { _loopAborted } }
        set { locked { _loopAborted = newValue } }
    }

    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    func setBindings(_ b: [Binding]) { locked { bindings = b } }

    /// Das Rad ist zu: Eingaben gehen wieder ungefiltert an die Programme.
    func endSession() { locked { active = nil; released = false } }

    func startRecording(allowMouse: Bool, allowEscape: Bool, _ cb: @escaping (Bool, Int, CGEventFlags) -> Void) {
        recordAllowMouse = allowMouse
        recordAllowEscape = allowEscape
        recordCallback = cb
        locked { recording = true }
    }

    func stopRecording() {
        recordCallback = nil
        locked { recording = false }
    }

    func startMacro(_ sink: @escaping (RecordedKey) -> Void) {
        macroSink = sink
        locked { macroRecording = true }
    }

    func stopMacro() {
        macroSink = nil
        locked { macroRecording = false }
    }

    /// Richtet den Tap ein. Klappt nur mit der Berechtigung „Bedienungshilfen“; sonst false.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let types: [CGEventType] = [.keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp]
        var mask: CGEventMask = 0
        for t in types { mask |= 1 << CGEventMask(t.rawValue) }
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: InputHook.callback, userInfo: me) else {
            return false
        }
        tap = port
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        let t = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            CFRunLoopRun()
        }
        t.name = "Kyklos-Eingabe"
        t.qualityOfService = .userInteractive
        t.start()
        thread = t
        return true
    }

    private static let callback: CGEventTapCallBack = { _, type, event, refcon in
        guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
        let me = Unmanaged<InputHook>.fromOpaque(refcon).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // macOS schaltet einen Tap ab, der einmal zu lange gebraucht hat – sofort wieder an.
            if let t = me.tap { CGEvent.tapEnable(tap: t, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == InputHook.signature { return Unmanaged.passUnretained(event) }
        return me.handle(type, event) ? nil : Unmanaged.passUnretained(event)
    }

    private static let relevant: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]

    private func post(_ f: @escaping () -> Void) { DispatchQueue.main.async(execute: f) }

    /// true = schlucken.
    private func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        switch type {
        case .keyDown, .keyUp:
            return handleKey(Int(e.getIntegerValueField(.keyboardEventKeycode)), down: type == .keyDown,
                             repeating: e.getIntegerValueField(.keyboardEventAutorepeat) != 0, flags: e.flags,
                             time: Int(e.timestamp / 1_000_000))
        case .leftMouseDown: return handleMouse(-1, down: true, flags: e.flags)
        case .leftMouseUp: return handleMouse(-1, down: false, flags: e.flags)
        case .rightMouseDown: return handleMouse(-2, down: true, flags: e.flags)
        case .rightMouseUp: return handleMouse(-2, down: false, flags: e.flags)
        case .otherMouseDown, .otherMouseUp:
            let n = Int(e.getIntegerValueField(.mouseEventButtonNumber))   // 2 = Mitte, 3/4 = Seitentasten
            guard (2...4).contains(n) else { return false }
            return handleMouse(n - 1, down: type == .otherMouseDown, flags: e.flags)
        default: return false
        }
    }

    private func matches(_ t: Chord, _ flags: CGEventFlags) -> Bool {
        t.ctrl == flags.contains(.maskCommand) && t.win == flags.contains(.maskControl)
            && t.alt == flags.contains(.maskAlternate) && t.shift == flags.contains(.maskShift)
    }

    /// Mehrere Räder dürfen dieselbe Taste haben, wenn sie in verschiedenen Programmen gelten. Dann entscheidet das
    /// Programm vorn: das Rad eigens dafür vor dem, das überall gilt. Passt keins, bleibt die Taste normal.
    private func match(mouse: Bool, code: Int, flags: CGEventFlags) -> Binding? {
        var best: Binding?
        var bestScore = 0
        var front: FrontApp?
        var looked = false
        for b in bindings where b.trigger.mouse == mouse && b.macCode == code && matches(b.trigger, flags) {
            if !b.apps.isEmpty && !looked { front = FrontApp.current(); looked = true }
            let score = Wheel.score(b.apps, front)
            if score > bestScore { best = b; bestScore = score }
        }
        return best
    }

    private func handleKey(_ code: Int, down: Bool, repeating: Bool, flags: CGEventFlags, time: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        // Bei der Makro-Aufnahme geht jede Taste unverändert ans Programm, und kein Rad öffnet sich.
        if macroRecording && !recording {
            if down && !repeating && !KeyMap.isModifier(macCode: code) {
                let k = RecordedKey(code: code, flags: flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskAlphaShift]), time: time)
                post { [weak self] in
                    // Tippen in Kyklos selbst gehört nicht ins Makro.
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                    self?.macroSink?(k)
                }
            }
            return false
        }
        if !down {
            guard eaten.remove(code) != nil else { return false }
            if let a = active, !a.trigger.mouse, a.macCode == code, !released {
                released = true
                post { [weak self] in self?.onTriggerUp?() }
            }
            return true
        }

        if recording {
            if KeyMap.isModifier(macCode: code) { return false }
            recording = false
            eaten.insert(code)
            let esc = code == kVK_Escape && !recordAllowEscape
            let f = flags.intersection(InputHook.relevant)
            post { [weak self] in
                guard let cb = self?.recordCallback else { return }
                self?.recordCallback = nil
                if esc { cb(false, -1, []) } else { cb(false, code, f) }
            }
            return true
        }

        if let act = active {
            if !act.trigger.mouse && act.macCode == code {
                eaten.insert(code)          // Tastenwiederholung beim Halten oder erneutes Drücken
                if released && !repeating { post { [weak self] in self?.onRepress?() } }
                return true
            }
            if code == kVK_Escape {
                eaten.insert(code)
                post { [weak self] in self?.onCancel?() }
                return true
            }
            return false
        }

        if code == kVK_Escape && _watchEscape {
            _loopAborted = true
            eaten.insert(code)
            return true
        }

        // Eine geschluckte Taste, die noch gehalten wird: Ihre Wiederholungen dürfen weder beim Programm ankommen noch
        // das Rad neu öffnen (etwa nach Esc bei weiter gehaltenem Auslöser).
        if eaten.contains(code) {
            if repeating { return true }
            eaten.remove(code)
        }
        if _paused { return false }
        guard let b = match(mouse: false, code: code, flags: flags) else { return false }
        active = b
        released = false
        eaten.insert(code)
        post { [weak self] in self?.onTriggerDown?(b) }
        return true
    }

    private func handleMouse(_ btn: Int, down: Bool, flags: CGEventFlags) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let key = 0x10000 + btn     // eigener Nummernkreis neben den Tastencodes

        if !down {
            guard eaten.remove(key) != nil else { return false }
            if let a = active, a.trigger.mouse, a.macCode == btn, !released {
                released = true
                post { [weak self] in self?.onTriggerUp?() }
            }
            return true
        }

        if recording {
            if btn <= 0 || !recordAllowMouse { return false }
            recording = false
            eaten.insert(key)
            let f = flags.intersection(InputHook.relevant)
            post { [weak self] in
                guard let cb = self?.recordCallback else { return }
                self?.recordCallback = nil
                cb(true, btn, f)
            }
            return true
        }

        if let act = active {
            if act.trigger.mouse && act.macCode == btn {
                eaten.insert(key)
                if released { post { [weak self] in self?.onRepress?() } }
                return true
            }
            if btn == -1 { eaten.insert(key); post { [weak self] in self?.onClick?() }; return true }
            if btn == -2 { eaten.insert(key); post { [weak self] in self?.onCancel?() }; return true }
            return false
        }

        eaten.remove(key)       // Maustasten wiederholen nicht: ein alter Eintrag ist ein verlorenes Loslassen
        if _paused || macroRecording || btn <= 0 { return false }
        guard let b = match(mouse: true, code: btn, flags: flags) else { return false }
        active = b
        released = false
        eaten.insert(key)
        post { [weak self] in self?.onTriggerDown?(b) }
        return true
    }
}
