import AppKit
import Carbon.HIToolbox

/// Führt Aktionen nacheinander aus – dieselbe Reihenfolge und dieselben Pausen wie unter Windows (src/ActionRunner.cs).
@MainActor
enum ActionRunner {
    private static var tail: Task<Void, Never>?
    private static var skinId = Skin.defaultId

    static let sampleMark = "[Beispieltext] "

    /// origin: Segment, das die Aktion ausgelöst hat – liefert Titel und Farbe für Abfragen.
    static func enqueue(_ action: ActionDef, _ st: Settings, origin: Slot?) {
        let prev = tail
        tail = Task { @MainActor in
            await prev?.value
            InputHook.shared.loopAborted = false
            skinId = st.skin
            guard let counts = await askLoops(action, origin) else { return }
            _ = await run(action, st, origin, depth: 0, counts: counts, pause: 0)
        }
    }

    private static func sleep(_ ms: Int) async {
        if ms > 0 { try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000) }
    }

    /// Wartet und hört dabei sofort auf, wenn eine Schleife per Esc abgebrochen wird.
    private static func wait(_ ms: Int) async {
        let start = Date()
        while !InputHook.shared.loopAborted {
            let left = ms - Int(Date().timeIntervalSince(start) * 1000)
            if left <= 0 { return }
            await sleep(min(left, 50))
        }
    }

    /// Fragt die Anzahl aller Schleifen ab, die das wissen wollen – vor dem ersten Schritt.
    private static func askLoops(_ action: ActionDef, _ origin: Slot?) async -> [ObjectIdentifier: Int]? {
        var loops: [(String, ActionDef)] = []
        collectAsking(action, "", &loops)
        if loops.isEmpty { return [:] }
        let names = loops.map { l -> String in
            let n = l.1.steps.count
            if loops.count > 1 { return "Schritt \(l.0): Schleife mit " + ActionDef.stepCount(n, dative: true) }
            return n == 1 ? "Wie oft soll der Schritt laufen?" : "Wie oft sollen die \(n) Schritte laufen?"
        }
        guard let counts = await FillWindow.askCounts(names, loops.map { $0.1.repeatCount }, max: ActionDef.maxRepeat,
                                                      title: origin?.displayLabel ?? "", hot: origin?.colorValue ?? Palette.parse(Palette.defaultColor),
                                                      skin: Skin.get(skinId)) else { return nil }
        var r: [ObjectIdentifier: Int] = [:]
        for (i, l) in loops.enumerated() { r[ObjectIdentifier(l.1)] = counts[i] }
        return r
    }

    private static func collectAsking(_ a: ActionDef, _ position: String, _ found: inout [(String, ActionDef)]) {
        guard a.type == .macro || a.type == .loop else { return }
        if a.type == .loop && a.askRepeat && !a.steps.isEmpty { found.append((position, a)) }
        for (i, s) in a.steps.enumerated() { collectAsking(s, position.isEmpty ? "\(i + 1)" : position + ".\(i + 1)", &found) }
    }

    /// false, wenn ein Makro hier abbrechen soll.
    static func run(_ a: ActionDef, _ st: Settings, _ origin: Slot?, depth: Int, counts: [ObjectIdentifier: Int], pause: Int) async -> Bool {
        switch a.type {
        case .text:
            return await insertText(a, st, origin)
        case .keys:
            KeySender.combo(a.keys)
        case .open:
            if !a.path.trimmingCharacters(in: .whitespaces).isEmpty { Launcher.open(a.path, args: a.args) }
        case .url:
            Launcher.openUrl(a.url)
        case .media:
            if a.media == "ocr" {
                Alerts.warn("Text erkennen kommt in einer der nächsten Versionen", "Auf dem Mac ist diese Aktion noch nicht fertig.")
                return false
            }
            media(a.media)
        case .delay:
            await wait(max(0, min(60000, a.delayMs)))
        case .click:
            await KeySender.click(x: a.x, y: a.y, button: a.button)
        case .ai:
            Alerts.warn("KI-Anweisungen kommen in einer der nächsten Versionen", "Auf dem Mac ist diese Aktion noch nicht fertig.")
            return false
        case .focus:
            if await WindowFocus.bring(a) { break }
            NSSound.beep()
            return false
        case .macro:
            if depth > 4 { break }
            let stepPause = max(0, min(5000, a.stepDelayMs))
            for (i, s) in a.steps.enumerated() {
                if !(await run(s, st, origin, depth: depth + 1, counts: counts, pause: stepPause)) { return false }
                if i + 1 < a.steps.count { await sleep(stepPause) }
            }
        case .loop:
            return await runLoop(a, st, origin, depth: depth, counts: counts, pause: pause)
        case .folder, .none:
            break
        }
        return true
    }

    private static func runLoop(_ a: ActionDef, _ st: Settings, _ origin: Slot?, depth: Int, counts: [ObjectIdentifier: Int], pause: Int) async -> Bool {
        if depth > 4 || a.steps.isEmpty { return true }
        let times = counts[ObjectIdentifier(a)] ?? ActionDef.clampRepeat(a.repeatCount)
        let hook = InputHook.shared
        let outer = hook.watchEscape
        defer { hook.watchEscape = outer }
        for n in 0..<times {
            for (i, s) in a.steps.enumerated() {
                // Fenster, die selbst auf Esc hören, behalten die Taste.
                hook.watchEscape = !ownsEscape(s)
                if !(await run(s, st, origin, depth: depth + 1, counts: counts, pause: pause)) { return false }
                hook.watchEscape = true
                if n + 1 < times || i + 1 < a.steps.count { await wait(pause) }
                if hook.loopAborted { NSSound.beep(); return false }
            }
        }
        return true
    }

    private static func ownsEscape(_ s: ActionDef) -> Bool {
        (s.type == .text && Gaps.has(s.text)) || (s.type == .media && s.media == "ocr")
    }

    static func media(_ id: String) {
        switch id {
        case "playpause", "stop": Media.key(Media.play)
        case "next": Media.key(Media.next)
        case "prev": Media.key(Media.previous)
        case "volup": Media.key(Media.soundUp)
        case "voldown": Media.key(Media.soundDown)
        case "mute": Media.key(Media.mute)
        // ⌃⇧⌘4: Bereich auswählen, Bild landet in der Zwischenablage – wie Win + Umschalt + S.
        case "snip": KeySender.combo(Chord.key("4", ctrl: true, shift: true, win: true))
        case "desktop":
            let mc = URL(fileURLWithPath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")
            if FileManager.default.fileExists(atPath: mc.path) { _ = try? Process.run(mc, arguments: ["1"]) }
        // ⌃⌘Q: Bildschirm sperren.
        case "lock": KeySender.combo(Chord.key("Q", ctrl: true, win: true))
        default: break
        }
    }

    /// false, wenn die Abfrage der Lücken abgebrochen wurde.
    private static func insertText(_ a: ActionDef, _ st: Settings, _ origin: Slot?) async -> Bool {
        var raw = Variants.resolve(a.text)
        if Gaps.has(raw) {
            guard let filled = await FillWindow.ask(raw, title: origin?.displayLabel ?? "", hot: origin?.colorValue ?? Palette.parse(Palette.defaultColor),
                                                    skin: Skin.get(st.skin)) else { return false }
            raw = filled
        }
        var (text, back) = Placeholders.expand(raw, clipboard: Clipboard.get)
        if text.isEmpty { return true }
        // Mitgelieferte Beispieltexte dürfen nicht unbemerkt als eigener Befund in einer Karteikarte landen.
        if a.sample { text = sampleMark + text }

        if a.mode == .type {
            await KeySender.typeText(text)
        } else {
            let snap = st.restoreClipboard ? Clipboard.Snapshot.take() : nil
            let mine = Clipboard.set(text)
            await sleep(40)
            KeySender.paste()
            if let snap = snap {
                // Das Zielprogramm liest die Zwischenablage erst, wenn es ⌘V verarbeitet.
                await sleep(st.pasteDelayMs)
                // Hat inzwischen jemand anderes etwas kopiert, bleibt das stehen.
                if NSPasteboard.general.changeCount == mine { snap.restore() }
            }
        }

        if back > 0 {
            await sleep(a.mode == .type ? 30 : 90)
            KeySender.tap(kVK_LeftArrow, times: back)
        }
        return true
    }
}
