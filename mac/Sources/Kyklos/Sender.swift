import AppKit
import Carbon.HIToolbox

/// Erzeugt Tastatur- und Mauseingaben. Alle Ereignisse tragen die Signatur, damit der eigene Tap sie durchlässt.
enum KeySender {
    private static let source: CGEventSource? = {
        let s = CGEventSource(stateID: .privateState)
        s?.userData = InputHook.signature
        return s
    }()

    private static func post(_ e: CGEvent?) {
        guard let e = e else { return }
        e.setIntegerValueField(.eventSourceUserData, value: InputHook.signature)
        e.post(tap: .cghidEventTap)
    }

    static func key(_ code: Int, down: Bool, flags: CGEventFlags = []) {
        let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
        e?.flags = flags
        post(e)
    }

    static func tap(_ code: Int, times: Int = 1, flags: CGEventFlags = []) {
        for _ in 0..<max(0, times) { key(code, down: true, flags: flags); key(code, down: false, flags: flags) }
    }

    /// Zusatztasten der Konfiguration auf dem Mac: ctrl → ⌘, win → ⌃.
    static func flags(_ c: Chord) -> CGEventFlags {
        var f: CGEventFlags = []
        if c.ctrl { f.insert(.maskCommand) }
        if c.win { f.insert(.maskControl) }
        if c.alt { f.insert(.maskAlternate) }
        if c.shift { f.insert(.maskShift) }
        return f
    }

    /// Sendet eine Tastenkombination – mit eigenen Ereignissen für die Zusatztasten, damit auch Systemkürzel
    /// (⌃⌘Q, ⌃⇧⌘4) sie sehen.
    static func combo(_ c: Chord) {
        guard !c.isEmpty, !c.mouse else { return }
        if (0xAD...0xB3).contains(c.code) {
            switch c.code {
            case 0xAD: Media.key(Media.mute)
            case 0xAE: Media.key(Media.soundDown)
            case 0xAF: Media.key(Media.soundUp)
            case 0xB0: Media.key(Media.next)
            case 0xB1: Media.key(Media.previous)
            default: Media.key(Media.play)
            }
            return
        }
        guard let code = KeyMap.macCode(c.code) else { return }
        var mods: [(Int, CGEventFlags)] = []
        if c.win { mods.append((kVK_Control, .maskControl)) }
        if c.alt { mods.append((kVK_Option, .maskAlternate)) }
        if c.shift { mods.append((kVK_Shift, .maskShift)) }
        if c.ctrl { mods.append((kVK_Command, .maskCommand)) }
        var f: CGEventFlags = []
        for (k, m) in mods { f.insert(m); key(k, down: true, flags: f) }
        key(code, down: true, flags: f)
        key(code, down: false, flags: f)
        for (k, m) in mods.reversed() { f.remove(m); key(k, down: false, flags: f) }
    }

    static func paste() { combo(Chord.key("V", ctrl: true)) }

    /// Tippt Text Zeichen für Zeichen; funktioniert auch dort, wo Einfügen gesperrt ist.
    static func typeText(_ text: String) async {
        var n = 0
        for ch in text {
            if ch == "\r" { continue }
            if ch == "\n" || ch == "\r\n" { tap(kVK_Return) }
            else if ch == "\t" { tap(kVK_Tab) }
            else {
                let u = Array(String(ch).utf16)
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    e?.flags = []
                    u.withUnsafeBufferPointer { e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: $0.baseAddress) }
                    post(e)
                }
            }
            n += 1
            if n % 24 == 0 { try? await Task.sleep(nanoseconds: 8_000_000) }   // langsame Programme verlieren sonst Zeichen
        }
    }

    /// Ort des Zeigers in Bildschirmpunkten, Ursprung oben links (wie die Klick-Koordinaten).
    static var mouseLocation: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// Bewegt den Zeiger. Als Ereignis statt CGWarpMouseCursorPosition – das ließe die Maus danach kurz stocken.
    static func moveMouse(to p: CGPoint) {
        post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left))
    }

    /// Klickt an einem Bildschirmpunkt und stellt den Zeiger danach zurück.
    static func click(x: Int, y: Int, button: String) async {
        let back = mouseLocation
        let p = CGPoint(x: x, y: y)
        moveMouse(to: p)
        try? await Task.sleep(nanoseconds: 30_000_000)
        let (downT, upT, btn): (CGEventType, CGEventType, CGMouseButton)
        switch button {
        case "right": (downT, upT, btn) = (.rightMouseDown, .rightMouseUp, .right)
        case "middle": (downT, upT, btn) = (.otherMouseDown, .otherMouseUp, .center)
        default: (downT, upT, btn) = (.leftMouseDown, .leftMouseUp, .left)
        }
        let clicks = button == "double" ? 2 : 1
        for n in 1...clicks {
            for t in [downT, upT] {
                let e = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: btn)
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                post(e)
            }
        }
        try? await Task.sleep(nanoseconds: 60_000_000)
        moveMouse(to: back)
    }
}

/// Medientasten wie auf der Mac-Tastatur (F7–F12).
enum Media {
    static let soundUp = 0, soundDown = 1, mute = 7, play = 16, next = 17, previous = 18

    static func key(_ k: Int) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = (k << 16) | ((down ? 0xA : 0xB) << 8)
            let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                                       windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)
            e?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

/// Zwischenablage: Bausteine gehen als „vorübergehend“ markiert hinein, damit Zwischenablage-Verläufe sie nicht
/// aufzeichnen (dieselbe Absicht wie unter Windows).
enum Clipboard {
    static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    struct Snapshot {
        let items: [[(NSPasteboard.PasteboardType, Data)]]

        static func take() -> Snapshot {
            let pb = NSPasteboard.general
            let items = (pb.pasteboardItems ?? []).map { item in
                item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
            }
            return Snapshot(items: items)
        }

        func restore() {
            let pb = NSPasteboard.general
            pb.clearContents()
            let objs: [NSPasteboardItem] = items.map { list in
                let it = NSPasteboardItem()
                for (t, d) in list { it.setData(d, forType: t) }
                return it
            }
            if !objs.isEmpty { pb.writeObjects(objs) }
        }
    }

    @discardableResult
    static func set(_ text: String) -> Int {
        let pb = NSPasteboard.general
        pb.clearContents()
        let it = NSPasteboardItem()
        it.setString(text, forType: .string)
        it.setData(Data(), forType: transient)
        it.setData(Data(), forType: concealed)
        pb.writeObjects([it])
        return pb.changeCount
    }

    static func get() -> String { NSPasteboard.general.string(forType: .string) ?? "" }
}

/// Öffnet Programme, Dateien, Ordner und Websites. Versteht auch Pfade und Programmnamen aus einer
/// Windows-Konfiguration, soweit es ein Gegenstück gibt (calc.exe → Rechner).
enum Launcher {
    static let windowsNames: [String: String] = [
        "calc": "Calculator", "notepad": "TextEdit", "wordpad": "TextEdit", "explorer": "Finder", "cmd": "Terminal",
        "powershell": "Terminal", "wt": "Terminal", "mspaint": "Preview", "snippingtool": "Screenshot",
        "outlook": "Microsoft Outlook", "winword": "Microsoft Word", "excel": "Microsoft Excel",
        "powerpnt": "Microsoft PowerPoint", "chrome": "Google Chrome", "msedge": "Microsoft Edge", "firefox": "Firefox",
        "teams": "Microsoft Teams", "ms-teams": "Microsoft Teams", "control": "System Settings", "taskmgr": "Activity Monitor"
    ]

    /// %USERPROFILE%, $HOME und ~ auflösen.
    static func expand(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        var env = ProcessInfo.processInfo.environment
        env["USERPROFILE"] = NSHomeDirectory()
        func look(_ m: NSTextCheckingResult, _ src: String) -> String {
            let name = group(m, 1, src) ?? ""
            return env[name] ?? env[name.uppercased()] ?? (group(m, 0, src) ?? "")
        }
        var r = regex("%([A-Za-z_][A-Za-z0-9_]*)%").replace(t) { look($0, t) }
        let r0 = r
        r = regex("\\$([A-Za-z_][A-Za-z0-9_]*)").replace(r0) { look($0, r0) }
        return (r as NSString).expandingTildeInPath
    }

    private static var appIndex: [String: URL]?

    /// Alle Programme in den üblichen Ordnern, auffindbar unter Datei- und Anzeigename (z. B. „Rechner“).
    static func findApp(_ name: String) -> URL? {
        if appIndex == nil {
            var idx: [String: URL] = [:]
            let fm = FileManager.default
            let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                        NSHomeDirectory() + "/Applications", "/System/Library/CoreServices", "/System/Library/CoreServices/Applications"]
            for d in dirs {
                for f in (try? fm.contentsOfDirectory(atPath: d)) ?? [] where f.hasSuffix(".app") {
                    let u = URL(fileURLWithPath: d).appendingPathComponent(f)
                    let stem = (f as NSString).deletingPathExtension.lowercased()
                    if idx[stem] == nil { idx[stem] = u }
                    let disp = (fm.displayName(atPath: u.path) as NSString).deletingPathExtension.lowercased()
                    if idx[disp] == nil { idx[disp] = u }
                }
            }
            appIndex = idx
        }
        return appIndex?[name.lowercased()]
    }

    static func resolve(_ target: String) -> URL? {
        let t = expand(target)
        if t.isEmpty { return nil }
        if t.contains("://"), let u = URL(string: t) { return u }
        if t.hasPrefix("/") && FileManager.default.fileExists(atPath: t) { return URL(fileURLWithPath: t) }
        // Windows-Pfad oder bloßer Name: am Programmnamen suchen.
        var stem = ActionDef.fileStem(t)
        if let mac = windowsNames[stem.lowercased()] { stem = mac }
        if let u = findApp(stem) { return u }
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: t) { return u }
        return nil
    }

    @discardableResult
    static func open(_ target: String, args: String, quiet: Bool = false) -> Bool {
        guard let url = resolve(target) else {
            if !quiet { Alerts.warn("„\(target)“ konnte nicht geöffnet werden.", "Das Programm, die Datei oder der Ordner wurde auf diesem Mac nicht gefunden.") }
            return false
        }
        if url.isFileURL && url.pathExtension == "app" {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            let a = args.trimmingCharacters(in: .whitespaces)
            if !a.isEmpty { cfg.arguments = splitArgs(a) }
            NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, err in
                if let err = err, !quiet {
                    DispatchQueue.main.async { Alerts.warn("„\(target)“ konnte nicht geöffnet werden.", err.localizedDescription) }
                }
            }
            return true
        }
        if NSWorkspace.shared.open(url) { return true }
        if !quiet { Alerts.warn("„\(target)“ konnte nicht geöffnet werden.", "") }
        return false
    }

    static func openUrl(_ raw: String) {
        var u = raw.trimmingCharacters(in: .whitespaces)
        if u.isEmpty { return }
        if !u.contains("://") { u = "https://" + u }
        if let url = URL(string: u) ?? URL(string: u.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "") {
            NSWorkspace.shared.open(url)
        }
    }

    static func splitArgs(_ s: String) -> [String] {
        var out: [String] = [], cur = "", quoted = false
        for ch in s {
            if ch == "\"" { quoted.toggle(); continue }
            if ch == " " && !quoted { if !cur.isEmpty { out.append(cur); cur = "" }; continue }
            cur.append(ch)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}

enum Alerts {
    static func warn(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
