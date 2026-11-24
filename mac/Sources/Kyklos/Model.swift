import AppKit

// Datenmodell – dasselbe Dateiformat wie die Windows-Version (src/Model.cs), damit eine Kyklos.json vom Windows-PC
// hier unverändert läuft und umgekehrt.
//
// Tastenkombinationen speichern Windows-Tastencodes (VK). Die Zusatztasten werden so übertragen, dass ein Rad auf
// beiden Systemen dasselbe tut: „ctrl“ ist auf dem Mac ⌘ (Strg + C → ⌘C), „win“ ist ⌃, „alt“ ist ⌥.

typealias JDict = [String: Any]

enum J {
    static func s(_ d: JDict?, _ k: String, _ def: String = "") -> String { d?[k] as? String ?? def }

    static func isBool(_ v: Any?) -> Bool {
        guard let n = v as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    static func n(_ d: JDict?, _ k: String, _ def: Double = 0) -> Double {
        guard let v = d?[k], !isBool(v) else { return def }
        if let n = v as? NSNumber { return n.doubleValue }
        return def
    }

    static func i(_ d: JDict?, _ k: String, _ def: Int = 0) -> Int { Int(n(d, k, Double(def)).rounded()) }

    static func b(_ d: JDict?, _ k: String, _ def: Bool = false) -> Bool {
        guard let v = d?[k], isBool(v), let n = v as? NSNumber else { return def }
        return n.boolValue
    }

    static func o(_ d: JDict?, _ k: String) -> JDict? { d?[k] as? JDict }
    static func a(_ d: JDict?, _ k: String) -> [Any] { d?[k] as? [Any] ?? [] }

    static func parse(_ data: Data) throws -> Any {
        try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    static func write(_ v: Any) throws -> Data {
        var d = try JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        d.append(0x0A)
        return d
    }
}

enum ActionType: String, CaseIterable {
    case none, text, keys, open, url, media, macro, folder, delay, click, focus, ai, loop
}

enum TextMode { case paste, type }

/// Taste oder Maustaste samt Zusatztasten – als Auslöser eines Rads oder als zu sendende Kombination.
struct Chord: Equatable {
    var mouse = false       // true: code ist eine Maustaste (1 = Mitte, 2 = Seitentaste 1, 3 = Seitentaste 2)
    var code = 0            // Windows-Tastencode (VK) oder Maustaste; ab KeyMap.macBase eine Mac-Taste ohne Windows-Gegenstück
    var ctrl = false        // Mac: ⌘
    var alt = false         // Mac: ⌥
    var shift = false
    var win = false         // Mac: ⌃

    var isEmpty: Bool { code == 0 }

    static func key(_ vk: Int, ctrl: Bool = false, alt: Bool = false, shift: Bool = false, win: Bool = false) -> Chord {
        Chord(mouse: false, code: vk, ctrl: ctrl, alt: alt, shift: shift, win: win)
    }

    static func key(_ c: Character, ctrl: Bool = false, alt: Bool = false, shift: Bool = false, win: Bool = false) -> Chord {
        key(Int(c.asciiValue ?? 0), ctrl: ctrl, alt: alt, shift: shift, win: win)
    }

    /// „⌘ + C“, „Taste ^“ – in der Reihenfolge, in der der Mac Zusatztasten nennt (⌃ ⌥ ⇧ ⌘).
    func display() -> String {
        if isEmpty { return "Nicht belegt" }
        var p: [String] = []
        if win { p.append("⌃") }
        if alt { p.append("⌥") }
        if shift { p.append("⇧") }
        if ctrl { p.append("⌘") }
        var name = mouse ? KeyMap.mouseName(code) : KeyMap.name(code)
        // Ein einzelnes Zeichen wie ^ liest sich allein wie ein Pfeil – deshalb beim Namen nennen.
        if !mouse && p.isEmpty && name.count == 1 { name = "Taste " + name }
        p.append(name)
        return p.joined(separator: " + ")
    }

    func toJson() -> JDict {
        var d: JDict = [:]
        if mouse { d["mouse"] = true }
        d["code"] = code
        if ctrl { d["ctrl"] = true }
        if alt { d["alt"] = true }
        if shift { d["shift"] = true }
        if win { d["win"] = true }
        return d
    }

    static func fromJson(_ d: JDict?) -> Chord {
        Chord(mouse: J.b(d, "mouse"), code: J.i(d, "code"), ctrl: J.b(d, "ctrl"), alt: J.b(d, "alt"),
              shift: J.b(d, "shift"), win: J.b(d, "win"))
    }
}

enum AiSources { static let selection = "selection", clipboard = "clipboard" }
enum AiOutputs { static let clipboard = "clipboard", replace = "replace" }

final class ActionDef {
    var type: ActionType = .none
    var text = ""
    var sample = false          // mitgelieferter Beispieltext, vom Nutzer noch nicht bestätigt oder geändert
    var mode: TextMode = .paste
    var keys = Chord()
    var path = "", args = ""
    var url = ""
    var media = "playpause"
    var steps: [ActionDef] = []
    var stepDelayMs = 60
    var repeatCount = 10        // Schleife; bei askRepeat der Vorschlag in der Abfrage
    var askRepeat = false
    var delayMs = 250
    var x = 0, y = 0            // Bildschirmpunkt (Mausklick)
    var button = "left"
    var title = ""              // Teil des Fenstertitels (Fenster nach vorn holen)
    var launch = true
    var provider = ""
    var aiSource = AiSources.selection
    var aiOutput = AiOutputs.clipboard
    var localOnly = false
    var slots: [Slot] = []

    init() {}

    init(_ type: ActionType) { self.type = type }

    static let mediaNames: [(String, String)] = [
        ("playpause", "Wiedergabe / Pause"), ("next", "Nächster Titel"), ("prev", "Vorheriger Titel"),
        ("stop", "Wiedergabe stoppen"), ("volup", "Lauter"), ("voldown", "Leiser"), ("mute", "Ton aus / an"),
        ("snip", "Bildschirmausschnitt"), ("ocr", "Text erkennen (Bereich markieren)"), ("desktop", "Schreibtisch anzeigen"),
        ("lock", "Mac sperren")
    ]

    static let buttonNames: [(String, String)] = [
        ("left", "Linksklick"), ("double", "Doppelklick"), ("right", "Rechtsklick"), ("middle", "Mittelklick")
    ]

    static let maxRepeat = 999
    static func clampRepeat(_ n: Int) -> Int { max(1, min(maxRepeat, n)) }

    static func stepCount(_ n: Int, dative: Bool = false) -> String {
        n == 1 ? "1 Schritt" : "\(n)" + (dative ? " Schritten" : " Schritte")
    }

    static func buttonName(_ id: String) -> String { buttonNames.first { $0.0 == id }?.1 ?? "Linksklick" }
    static func mediaName(_ id: String) -> String { mediaNames.first { $0.0 == id }?.1 ?? id }

    static func typeName(_ t: ActionType) -> String {
        switch t {
        case .text: return "Text einfügen"
        case .keys: return "Tastenkombination"
        case .open: return "Programm, Datei oder Ordner öffnen"
        case .url: return "Website öffnen"
        case .media: return "Medien und System"
        case .macro: return "Makro (mehrere Schritte)"
        case .folder: return "Unterrad"
        case .delay: return "Pause"
        case .click: return "Mausklick"
        case .focus: return "Fenster nach vorn holen"
        case .ai: return "KI-Anweisung"
        case .loop: return "Schleife (Schritte wiederholen)"
        case .none: return "Keine Aktion"
        }
    }

    /// Einzeiler für das Display in der Radmitte.
    func summary() -> String {
        switch type {
        case .text:
            let variants = Variants.of(text)
            var t = Variants.outline(Gaps.outline(variants[0])).replacingOccurrences(of: "{cursor}", with: "")
            t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return "Noch kein Text hinterlegt" }
            if variants.count > 1 { t = "\(variants.count) Varianten · " + t }
            if sample { t = "Beispieltext: " + t }
            return Self.clip(t, 120)
        case .keys: return keys.display()
        case .open:
            if path.trimmingCharacters(in: .whitespaces).isEmpty { return "Noch kein Ziel gewählt" }
            return Self.fileName(path)
        case .url:
            if url.trimmingCharacters(in: .whitespaces).isEmpty { return "Noch keine Adresse" }
            return url.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^https?://(www\\.)?", with: "", options: .regularExpression)
        case .media: return Self.mediaName(media)
        case .macro: return steps.count == 1 ? "Makro · 1 Schritt" : "Makro · \(steps.count) Schritte"
        case .folder:
            let n = slots.filter { !$0.isEmpty }.count
            return n == 1 ? "Unterrad · 1 Eintrag" : "Unterrad · \(n) Einträge"
        case .delay: return "Pause \(delayMs) ms"
        case .loop:
            return "Schleife · " + Self.stepCount(steps.count) + (askRepeat ? ", Anzahl beim Auslösen" : ", \(repeatCount)-mal")
        case .click: return Self.buttonName(button) + " bei \(x), \(y)"
        case .focus:
            let p = path.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let who = p.isEmpty ? "" : Self.fileName(p)
            let t = title.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return who.isEmpty ? "Noch kein Fenster gewählt" : "Fenster von " + who }
            return (who.isEmpty ? "Fenster " : who + " · ") + "„" + t + "“"
        case .ai:
            let p = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if p.isEmpty { return "Noch keine Anweisung" }
            return Self.clip("KI · " + p, 120)
        case .none: return "Keine Aktion"
        }
    }

    static func clip(_ s: String, _ n: Int) -> String {
        s.count > n ? String(s.prefix(n - 2)).trimmingCharacters(in: .whitespaces) + " …" : s
    }

    /// Letzter Teil eines Pfads – Windows- wie Mac-Pfade.
    static func fileName(_ path: String) -> String {
        let t = path.trimmingCharacters(in: CharacterSet(charactersIn: "\\/"))
        let last = t.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? t
        return last.isEmpty ? path : last
    }

    static func fileStem(_ path: String) -> String {
        let f = fileName(path)
        if let dot = f.lastIndex(of: "."), dot != f.startIndex { return String(f[..<dot]) }
        return f
    }

    func toJson() -> JDict {
        var d: JDict = ["type": type.rawValue]
        switch type {
        case .text:
            d["text"] = text
            if mode == .type { d["mode"] = "type" }
            if sample { d["sample"] = true }
        case .keys: d["keys"] = keys.toJson()
        case .open:
            d["path"] = path
            if !args.isEmpty { d["args"] = args }
        case .url: d["url"] = url
        case .media: d["media"] = media
        case .macro:
            d["stepDelayMs"] = stepDelayMs
            d["steps"] = steps.map { $0.toJson() }
        case .loop:
            d["repeat"] = repeatCount
            if askRepeat { d["askRepeat"] = true }
            d["steps"] = steps.map { $0.toJson() }
        case .folder: d["slots"] = slots.map { $0.toJson() }
        case .delay: d["delayMs"] = delayMs
        case .click:
            d["x"] = x; d["y"] = y; d["button"] = button
        case .focus:
            d["path"] = path
            if !title.isEmpty { d["title"] = title }
            d["launch"] = launch
        case .ai:
            d["text"] = text
            if !provider.isEmpty { d["provider"] = provider }
            d["source"] = aiSource
            d["output"] = aiOutput
            if localOnly { d["localOnly"] = true }
        case .none: break
        }
        return d
    }

    static func fromJson(_ d: JDict?) -> ActionDef {
        let a = ActionDef()
        guard let d = d else { return a }
        a.type = ActionType(rawValue: J.s(d, "type", "none").lowercased()) ?? .none
        a.text = J.s(d, "text")
        a.mode = J.s(d, "mode") == "type" ? .type : .paste
        a.sample = J.b(d, "sample")
        if let k = J.o(d, "keys") { a.keys = Chord.fromJson(k) }
        a.path = J.s(d, "path")
        a.args = J.s(d, "args")
        a.url = J.s(d, "url")
        a.media = J.s(d, "media", "playpause")
        a.stepDelayMs = J.i(d, "stepDelayMs", 60)
        a.delayMs = J.i(d, "delayMs", 250)
        a.repeatCount = clampRepeat(J.i(d, "repeat", 10))
        a.askRepeat = J.b(d, "askRepeat")
        a.x = J.i(d, "x")
        a.y = J.i(d, "y")
        a.button = J.s(d, "button", "left")
        a.title = J.s(d, "title")
        a.launch = J.b(d, "launch", true)
        a.provider = J.s(d, "provider")
        a.aiSource = J.s(d, "source") == AiSources.clipboard ? AiSources.clipboard : AiSources.selection
        a.aiOutput = J.s(d, "output") == AiOutputs.replace ? AiOutputs.replace : AiOutputs.clipboard
        a.localOnly = J.b(d, "localOnly")
        a.steps = J.a(d, "steps").map { fromJson($0 as? JDict) }
        a.slots = J.a(d, "slots").map { Slot.fromJson($0 as? JDict) }
        return a
    }
}

final class Slot {
    var label = ""
    var icon = ""           // eingebautes Symbol: "g:E8C8" (Symbolschrift) oder "v:lunge" (Vektor)
    var image = ""          // eigenes Bild als Base64-PNG
    var color = Palette.defaultColor
    var action = ActionDef()

    private var _img: NSImage?
    private var _imgOf: String?

    init() {}

    init(label: String, icon: String = "", color: String, action: ActionDef) {
        self.label = label; self.icon = icon; self.color = color; self.action = action
    }

    var hasIcon: Bool { !icon.isEmpty || !image.isEmpty }
    var isEmpty: Bool { action.type == .none && label.trimmingCharacters(in: .whitespaces).isEmpty && !hasIcon }
    var colorValue: NSColor { Palette.parse(color) }

    /// Beschriftung, notfalls aus der Aktion abgeleitet.
    var displayLabel: String {
        let l = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !l.isEmpty { return l }
        switch action.type {
        case .none: return ""
        case .macro: return "Makro"
        case .folder: return "Unterrad"
        case .open:
            let f = ActionDef.fileStem(action.path)
            return f.isEmpty ? "Öffnen" : f
        default:
            let s = action.summary()
            return s.count > 22 ? String(s.prefix(20)).trimmingCharacters(in: .whitespaces) + " …" : s
        }
    }

    var bitmap: NSImage? {
        if image.isEmpty { return nil }
        if _imgOf != image {
            _imgOf = image
            _img = Data(base64Encoded: image, options: .ignoreUnknownCharacters).flatMap { NSImage(data: $0) }
        }
        return _img
    }

    func toJson() -> JDict {
        var d: JDict = ["label": label, "color": color, "action": action.toJson()]
        if !icon.isEmpty { d["icon"] = icon }
        if !image.isEmpty { d["image"] = image }
        return d
    }

    func copy() -> Slot { Slot.fromJson(toJson()) }

    static func fromJson(_ d: JDict?) -> Slot {
        let s = Slot()
        guard let d = d else { return s }
        s.label = J.s(d, "label")
        s.icon = J.s(d, "icon")
        s.image = J.s(d, "image")
        s.color = J.s(d, "color", Palette.defaultColor)
        s.action = ActionDef.fromJson(J.o(d, "action"))
        return s
    }
}

/// Ein Programm, in dem ein Rad gilt. Unter Windows der Name der Exe („outlook“), auf dem Mac der Name des Programms
/// („Microsoft Outlook“) – beides wird gegen das Programm vorn geprüft, ohne Groß- und Kleinschreibung.
final class AppScope {
    var exe = ""        // Windows: Dateiname der Exe; Mac: Name des Programms
    var path = ""
    var name = ""
    var title = ""      // Teil des Fenstertitels, optional

    var key: String { AppScope.programKey(exe) }
    var titleKey: String { title.trimmingCharacters(in: .whitespaces) }
    var isEmpty: Bool { key.isEmpty && titleKey.isEmpty }

    var displayName: String {
        var n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { n = key }
        if n.isEmpty { n = titleKey }
        return n.isEmpty ? "Programm" : n
    }

    static func programKey(_ path: String) -> String {
        ActionDef.fileStem(path.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
    }

    /// 0 = passt nicht, 2 = Programm, 3 = Programm und Titel.
    func score(_ front: FrontApp) -> Int {
        if isEmpty { return 0 }
        let k = key, t = titleKey
        if !k.isEmpty && !front.matches(k) { return 0 }
        if t.isEmpty { return 2 }
        return front.title.range(of: t, options: .caseInsensitive) != nil ? 3 : 0
    }

    func sameAs(_ o: AppScope) -> Bool {
        key.caseInsensitiveCompare(o.key) == .orderedSame && titleKey.caseInsensitiveCompare(o.titleKey) == .orderedSame
    }

    func toJson() -> JDict {
        var d: JDict = ["exe": exe, "name": name]
        if !path.isEmpty { d["path"] = path }
        if !title.trimmingCharacters(in: .whitespaces).isEmpty { d["title"] = title }
        return d
    }

    static func fromJson(_ d: JDict) -> AppScope {
        let a = AppScope()
        a.exe = J.s(d, "exe"); a.path = J.s(d, "path"); a.name = J.s(d, "name"); a.title = J.s(d, "title")
        return a
    }
}

final class Wheel {
    var id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(8))
    var name = "Neues Rad"
    var trigger = Chord()
    var trigger2 = Chord()
    var apps: [AppScope] = []
    var slots: [Slot] = []

    static let minSlots = 2, maxSlots = 12

    var everywhere: Bool { !apps.contains { !$0.isEmpty } }

    var triggers: [Chord] { [trigger, trigger2].filter { !$0.isEmpty } }
    var hasTrigger: Bool { !trigger.isEmpty || !trigger2.isEmpty }

    /// „⌘ + Leertaste oder Taste ^“ – für Seitenleiste und Bedienhinweis.
    func triggerDisplay() -> String { triggers.map { $0.display() }.joined(separator: " oder ") }

    /// „tomedo und Mail“ – für Seitenleiste und Hinweise.
    func appsDisplay() -> String {
        var names: [String] = []
        for a in apps where !a.isEmpty && !names.contains(a.displayName) { names.append(a.displayName) }
        if names.count <= 1 { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " und " + names.last!
    }

    /// Würden beide Räder in mindestens einem Fenster um denselben Auslöser konkurrieren?
    func sameScope(_ o: Wheel) -> Bool {
        if everywhere || o.everywhere { return everywhere && o.everywhere }
        return apps.contains { a in !a.isEmpty && o.apps.contains { a.sameAs($0) } }
    }

    func copy() -> Wheel { Wheel.fromJson(toJson()) }

    /// 0 = passt nicht, 1 = gilt überall (Rückfall), 2 und 3 = eigens für dieses Programm bzw. Fenster.
    static func score(_ apps: [AppScope], _ front: FrontApp?) -> Int {
        var best = 0, any = false
        for a in apps where !a.isEmpty {
            any = true
            if let f = front { best = max(best, a.score(f)) }
        }
        return any ? best : 1
    }

    func toJson() -> JDict {
        var d: JDict = ["id": id, "name": name, "trigger": trigger.toJson(), "slots": slots.map { $0.toJson() }]
        if !trigger2.isEmpty { d["trigger2"] = trigger2.toJson() }
        if !everywhere { d["apps"] = apps.filter { !$0.isEmpty }.map { $0.toJson() } }
        return d
    }

    static func fromJson(_ d: JDict) -> Wheel {
        let w = Wheel()
        w.id = J.s(d, "id", w.id)
        w.name = J.s(d, "name", "Rad")
        if let t = J.o(d, "trigger") { w.trigger = Chord.fromJson(t) }
        if let t = J.o(d, "trigger2") { w.trigger2 = Chord.fromJson(t) }
        if w.trigger.isEmpty && !w.trigger2.isEmpty { w.trigger = w.trigger2; w.trigger2 = Chord() }
        w.apps = J.a(d, "apps").compactMap { ($0 as? JDict).map(AppScope.fromJson) }
        w.slots = J.a(d, "slots").map { Slot.fromJson($0 as? JDict) }
        normalize(&w.slots)
        return w
    }

    /// Hält jede Segmentliste (auch in Unterrädern) im erlaubten Bereich von 2 bis 12.
    static func normalize(_ slots: inout [Slot]) {
        while slots.count < minSlots { slots.append(Slot()) }
        if slots.count > maxSlots { slots.removeLast(slots.count - maxSlots) }
        for s in slots where s.action.type == .folder { normalize(&s.action.slots) }
    }
}

final class Settings {
    var scale = 1.0
    var tapSticky = true
    var restoreCursor = true
    var restoreClipboard = true
    var pasteDelayMs = 350
    var skin = Skin.defaultId
    var providers: [JDict] = []     // KI-Anbieter – unverändert durchgereicht, bis die Mac-Version sie bearbeiten kann
    var defaultProvider = ""

    func toJson() -> JDict {
        var d: JDict = ["scale": scale, "tapSticky": tapSticky, "restoreCursor": restoreCursor,
                        "restoreClipboard": restoreClipboard, "pasteDelayMs": pasteDelayMs, "skin": skin]
        if !providers.isEmpty { d["providers"] = providers }
        if !defaultProvider.isEmpty { d["defaultProvider"] = defaultProvider }
        return d
    }

    static func fromJson(_ d: JDict?) -> Settings {
        let s = Settings()
        s.scale = max(0.7, min(1.4, J.n(d, "scale", 1.0)))
        s.tapSticky = J.b(d, "tapSticky", true)
        s.restoreCursor = J.b(d, "restoreCursor", true)
        s.restoreClipboard = J.b(d, "restoreClipboard", true)
        s.pasteDelayMs = max(50, min(3000, J.i(d, "pasteDelayMs", 350)))
        s.skin = J.s(d, "skin", Skin.defaultId)
        if !Skin.exists(s.skin) { s.skin = Skin.defaultId }
        s.providers = J.a(d, "providers").compactMap { $0 as? JDict }
        s.defaultProvider = J.s(d, "defaultProvider")
        return s
    }
}

final class Config {
    var settings = Settings()
    var wheels: [Wheel] = []

    func toJson() -> JDict {
        ["version": 1, "settings": settings.toJson(), "wheels": wheels.map { $0.toJson() }]
    }

    static func fromJson(_ d: JDict?) -> Config {
        let c = Config()
        c.settings = Settings.fromJson(J.o(d, "settings"))
        c.wheels = J.a(d, "wheels").compactMap { ($0 as? JDict).map(Wheel.fromJson) }
        return c
    }
}

/// Die acht Tastenfarben.
enum Palette {
    static let defaultColor = "#FF8A3D"

    static let colors: [(String, String)] = [
        ("#FF8A3D", "Orange"), ("#F5C542", "Gelb"), ("#5DD28B", "Grün"), ("#45CFC6", "Türkis"),
        ("#62ABFF", "Blau"), ("#AC94FF", "Violett"), ("#FF7B7B", "Rot"), ("#E8EAED", "Hell")
    ]

    static func parse(_ hex: String) -> NSColor { hexColor(hex) ?? hexColor(defaultColor)! }
}

/// "#RRGGBB" oder "#AARRGGBB" (wie WPF).
func hexColor(_ hex: String) -> NSColor? {
    var s = hex.trimmingCharacters(in: .whitespaces)
    guard s.hasPrefix("#") else { return nil }
    s.removeFirst()
    guard let v = UInt64(s, radix: 16) else { return nil }
    let r, g, b, a: CGFloat
    switch s.count {
    case 6:
        a = 1; r = CGFloat((v >> 16) & 0xFF) / 255; g = CGFloat((v >> 8) & 0xFF) / 255; b = CGFloat(v & 0xFF) / 255
    case 8:
        a = CGFloat((v >> 24) & 0xFF) / 255; r = CGFloat((v >> 16) & 0xFF) / 255; g = CGFloat((v >> 8) & 0xFF) / 255
        b = CGFloat(v & 0xFF) / 255
    default: return nil
    }
    return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}
