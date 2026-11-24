import AppKit

/// Galerie: zeigt die Räder aus dem Ordner galerie/ des Kyklos-Repos – dieselben wie unter Windows (src/Gallery.cs).
/// Liste (index.json) und Räder werden beim Öffnen geladen, die Vorschau zeichnet die App selbst. Was ein fremdes Rad
/// tut (Programme starten, Websites öffnen, Makros), ermittelt die App aus dem Rad selbst und nicht aus der Liste –
/// vor dem Hinzufügen steht es im Klartext da.
@MainActor
final class Gallery: NSObject, NSWindowDelegate {
    // Zum Ausprobieren vor dem Veröffentlichen: Umgebungsvariable KYKLOS_GALERIE auf einen Ordner oder eine Adresse setzen.
    static let defaultBase = "https://raw.githubusercontent.com/lollylan/Kyklos/main/galerie/"
    static let maxBytes = 256 * 1024, maxEntries = 200

    final class Entry {
        var file = "", name = "", author = "", description = "", program = ""
        var raw = Data()
        var first: Wheel?
        var details: [String] = []
        var summary = ""
        var card: NSView?
        var addBtn: CButton?
    }

    private static var open: Gallery?

    private let win: NSWindow
    private let add: ([Wheel]) -> Int
    private let skin: Skin
    private let base: String
    private let addText: String, doneText: String
    private let closeAfter: Bool
    private var entries: [Entry] = []
    private let grid = NSStackView()
    private let status = UI.help("Lade die Liste …")
    private let search = NSSearchField()
    private var closed = false

    /// Öffnet die Galerie – oder holt die schon offene nach vorn. add hängt Räder an und liefert, wie viele.
    static func show(skin: Skin, addText: String = "Hinzufügen", doneText: String = "Hinzugefügt", closeAfter: Bool = false,
                     _ add: @escaping ([Wheel]) -> Int) {
        if let o = open {
            if o.addText == addText { o.win.makeKeyAndOrderFront(nil); return }
            o.win.close()
        }
        let g = Gallery(skin: skin, addText: addText, doneText: doneText, closeAfter: closeAfter, add: add)
        open = g
        g.win.center()
        g.win.makeKeyAndOrderFront(nil)
        Task { await g.load() }
    }

    private init(skin: Skin, addText: String, doneText: String, closeAfter: Bool, add: @escaping ([Wheel]) -> Int) {
        self.add = add
        self.addText = addText; self.doneText = doneText; self.closeAfter = closeAfter
        self.skin = skin.decor == .frost ? .graphit : skin
        var b = ProcessInfo.processInfo.environment["KYKLOS_GALERIE"] ?? ""
        if b.trimmingCharacters(in: .whitespaces).isEmpty { b = Gallery.defaultBase }
        base = b.hasSuffix("/") ? b : b + "/"
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 700), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                       backing: .buffered, defer: false)
        super.init()
        win.title = "Räder aus dem Internet"
        win.minSize = NSSize(width: 560, height: 420)
        win.isReleasedWhenClosed = false
        win.delegate = self
        build()
    }

    func windowWillClose(_ n: Notification) {
        closed = true
        if Gallery.open === self { Gallery.open = nil }
    }

    private func build() {
        let title = UI.label("Räder aus dem Internet", size: 20, weight: .semibold)
        let sub = UI.help("Räder anderer Anwender. Vor dem Hinzufügen zeigt Kyklos, was ein Rad ausführt.")
        search.placeholderString = "Suchen nach Name, Autor, Programm"
        search.target = self
        search.action = #selector(filter)
        search.widthAnchor.constraint(equalToConstant: 240).isActive = true
        sub.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        sub.preferredMaxLayoutWidth = 560
        let titles = UI.vstack([title, sub], spacing: 4)
        titles.widthAnchor.constraint(greaterThanOrEqualToConstant: 380).isActive = true
        let head = UI.hstack([titles, UI.spacer(), search], spacing: 16)
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 14
        let sv = scrolling(grid, insets: NSEdgeInsets(top: 0, left: 0, bottom: 8, right: 0))
        let root = BackgroundView()
        for v in [head, sv, status] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            head.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            head.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            sv.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 14),
            sv.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            sv.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            sv.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -10),
            status.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            status.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            status.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14)
        ])
        win.contentView = root
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: win, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutGrid() }
        }
    }

    // ---------------------------------------------------------------- Laden

    private func fetch(_ name: String) async throws -> Data {
        let data: Data
        if base.hasPrefix("http://") || base.hasPrefix("https://") {
            guard let url = URL(string: base + name) else { throw URLError(.badURL) }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.setValue("Kyklos", forHTTPHeaderField: "User-Agent")
            let (d, resp) = try await URLSession.shared.data(for: req)
            if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw URLError(.badServerResponse) }
            data = d
        } else {
            data = try Data(contentsOf: URL(fileURLWithPath: base + name))
        }
        if data.count > Gallery.maxBytes { throw NSError(domain: "Kyklos", code: 3, userInfo: [NSLocalizedDescriptionKey: "Die Datei ist zu groß."]) }
        // Von PowerShell geschriebene Dateien beginnen mit einer Byte-Reihenfolge-Markierung.
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return data.dropFirst(3) }
        return data
    }

    /// Nur ein einfacher Dateiname – nichts, was aus dem Galerie-Ordner hinausführt.
    private static func safeName(_ f: String) -> Bool {
        !f.isEmpty && f.lowercased().hasSuffix(".json") && f.count < 120 && f.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:?#%")) == nil && !f.contains("..")
    }

    private static func parse(_ raw: Data) throws -> [Wheel] {
        guard let d = try J.parse(raw) as? JDict else { throw NSError(domain: "Kyklos", code: 1) }
        let w = Config.fromJson(d).wheels
        if w.isEmpty { throw NSError(domain: "Kyklos", code: 2, userInfo: [NSLocalizedDescriptionKey: "Die Datei enthält keine Räder."]) }
        return w
    }

    private func load() async {
        do {
            guard let d = try J.parse(try await fetch("index.json")) as? JDict else { throw NSError(domain: "Kyklos", code: 1) }
            for o in J.a(d, "raeder") {
                guard let e = o as? JDict, entries.count < Gallery.maxEntries else { continue }
                let file = J.s(e, "datei")
                guard Gallery.safeName(file) else { continue }
                let en = Entry()
                en.file = file; en.name = J.s(e, "name", file); en.author = J.s(e, "autor")
                en.description = J.s(e, "beschreibung"); en.program = J.s(e, "programm")
                entries.append(en)
            }
        } catch {
            if closed { return }
            status.stringValue = (error as? URLError) != nil
                ? "Die Galerie ist gerade nicht erreichbar. Bitte die Internetverbindung prüfen und später noch einmal öffnen."
                : "Die Galerie konnte nicht gelesen werden: \(error.localizedDescription)"
            return
        }
        if closed { return }
        if entries.isEmpty { status.stringValue = "Die Galerie ist noch leer."; return }
        status.stringValue = entries.count == 1 ? "1 Rad wird geladen …" : "\(entries.count) Räder werden geladen …"
        var failed = 0
        for en in entries {
            if closed { return }
            do {
                en.raw = try await fetch("raeder/" + (en.file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? en.file))
                let wheels = try Gallery.parse(en.raw)
                en.first = wheels[0]
                Gallery.describe(en, wheels)
                en.card = card(en)
                layoutGrid()
            } catch { failed += 1 }
        }
        if closed { return }
        filter()
        status.stringValue = failed == 0 ? "" : "\(failed) \(failed == 1 ? "Rad konnte" : "Räder konnten") nicht geladen werden."
    }

    // ---------------------------------------------------------------- Was ein Rad tut

    private static func describe(_ en: Entry, _ wheels: [Wheel]) {
        var found: [String] = []
        for w in wheels { scan(w.slots, &found) }
        var seen = Set<String>()
        en.details = found.filter { seen.insert($0).inserted }
        var prog = false, web = false, macro = false
        for w in wheels { flags(w.slots, &prog, &web, &macro) }
        var parts: [String] = []
        if prog { parts.append("Startet Programme") }
        if web { parts.append("Öffnet Websites") }
        if macro { parts.append("Enthält Makros") }
        en.summary = parts.isEmpty ? "Nur Text, Tasten und Medien" : parts.joined(separator: ", ")
    }

    private static func flags(_ slots: [Slot], _ prog: inout Bool, _ web: inout Bool, _ macro: inout Bool) {
        for s in slots { flags(s.action, &prog, &web, &macro) }
    }

    private static func flags(_ a: ActionDef, _ prog: inout Bool, _ web: inout Bool, _ macro: inout Bool) {
        switch a.type {
        case .open: prog = true
        case .focus: if a.launch { prog = true }
        case .url: web = true
        case .click: macro = true
        case .macro, .loop:
            macro = true
            for s in a.steps { flags(s, &prog, &web, &macro) }
        case .folder: flags(a.slots, &prog, &web, &macro)
        default: break
        }
    }

    private static func scan(_ slots: [Slot], _ found: inout [String]) { for s in slots { scan(s.action, &found) } }

    private static func scan(_ a: ActionDef, _ found: inout [String]) {
        switch a.type {
        case .open:
            let args = a.args.trimmingCharacters(in: .whitespaces)
            found.append("startet „" + a.path.trimmingCharacters(in: .whitespaces) + (args.isEmpty ? "" : " " + args) + "“")
        case .focus: if a.launch { found.append("startet bei Bedarf „" + a.path.trimmingCharacters(in: .whitespaces) + "“") }
        case .url: found.append("öffnet die Website " + a.url.trimmingCharacters(in: .whitespaces))
        case .click: found.append("klickt mit der Maus auf eine feste Bildschirmposition")
        case .macro:
            found.append("führt ein Makro mit \(a.steps.count) \(a.steps.count == 1 ? "Schritt" : "Schritten") aus")
            for s in a.steps { scan(s, &found) }
        case .loop:
            found.append("wiederholt " + ActionDef.stepCount(a.steps.count) + (a.askRepeat ? " so oft wie beim Auslösen angegeben" : " \(a.repeatCount)-mal"))
            for s in a.steps { scan(s, &found) }
        case .folder: scan(a.slots, &found)
        default: break
        }
    }

    // ---------------------------------------------------------------- Karten

    private func preview(_ w: Wheel) -> NSImage {
        let side = 2 * (WheelView.outerFor(w.slots.count) + EditWheelView.previewPad + 24)
        let v = WheelView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        v.skin = skin
        v.motion = false
        v.setContent(w.slots, title: w.name, hint: "")
        return NSImage(size: NSSize(width: side, height: side), flipped: true) { r in
            if let ctx = NSGraphicsContext.current?.cgContext { v.render(ctx, size: r.size) }
            return true
        }
    }

    private func card(_ en: Entry) -> NSView {
        let pic = NSImageView()
        if let w = en.first { pic.image = preview(w) }
        pic.imageScaling = .scaleProportionallyUpOrDown
        pic.widthAnchor.constraint(equalToConstant: 216).isActive = true
        pic.heightAnchor.constraint(equalToConstant: 216).isActive = true
        let name = UI.label(en.name, size: 14, weight: .semibold)
        let by = [en.author, en.program].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " · ")
        let desc = UI.help(en.description)
        desc.maximumNumberOfLines = 3
        desc.lineBreakMode = .byWordWrapping
        desc.cell?.truncatesLastVisibleLine = true
        desc.toolTip = en.description
        desc.heightAnchor.constraint(equalToConstant: 46).isActive = true
        let note = UI.label(en.summary, size: 11.5, color: .secondaryLabelColor)
        let btn = CButton(addText) { [weak self] in self?.addEntry(en) }
        btn.bezelColor = .controlAccentColor
        en.addBtn = btn
        var views: [NSView] = [UI.hstack([UI.spacer(), pic, UI.spacer()]), name]
        if !by.isEmpty { views.append(UI.label(by, size: 11.5, color: .secondaryLabelColor)) }
        views += [desc, note, btn]
        let col = UI.vstack(views, spacing: 6)
        let card = BackgroundView()
        card.color = .controlBackgroundColor
        card.wantsLayer = true
        card.layer?.cornerRadius = 8
        card.layer?.borderWidth = 1
        card.layer?.borderColor = NSColor.separatorColor.cgColor
        card.pin(col, NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14))
        card.widthAnchor.constraint(equalToConstant: 248).isActive = true
        return card
    }

    /// Karten in Reihen, so viele nebeneinander, wie ins Fenster passen.
    private func layoutGrid() {
        let cards = entries.compactMap { en -> NSView? in
            guard let c = en.card, match(en) else { return nil }
            return c
        }
        grid.arrangedSubviews.forEach { row in
            (row as? NSStackView)?.arrangedSubviews.forEach { $0.removeFromSuperview() }
            row.removeFromSuperview()
        }
        let width = max(248, (win.contentView?.bounds.width ?? 920) - 48)
        let perRow = max(1, Int((width + 14) / (248 + 14)))
        var i = 0
        while i < cards.count {
            let row = NSStackView(views: Array(cards[i..<min(cards.count, i + perRow)]))
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 14
            grid.addArrangedSubview(row)
            i += perRow
        }
    }

    private func match(_ en: Entry) -> Bool {
        let q = search.stringValue.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || [en.name, en.author, en.program, en.description].contains { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    @objc private func filter() {
        layoutGrid()
        let q = search.stringValue.trimmingCharacters(in: .whitespaces)
        let shown = entries.filter { $0.card != nil && match($0) }.count
        if !q.isEmpty && shown == 0 && entries.contains(where: { $0.card != nil }) { status.stringValue = "Kein Rad passt zu „\(q)“." }
        else if status.stringValue.hasPrefix("Kein Rad passt") { status.stringValue = "" }
    }

    private func addEntry(_ en: Entry) {
        let wheels: [Wheel]
        do { wheels = try Gallery.parse(en.raw) }   // jedes Mal frisch, damit zwei Hinzufügungen nicht dasselbe Objekt teilen
        catch { Alerts.warn("Das Rad ist beschädigt", error.localizedDescription); return }
        if !en.details.isEmpty {
            var t = "Das Rad „\(en.name)“ stammt von " + (en.author.trimmingCharacters(in: .whitespaces).isEmpty ? "einem anderen Anwender" : en.author) + " und führt aus:\n\n"
            for d in en.details.prefix(8) { t += "•  " + d + "\n" }
            if en.details.count > 8 { t += "•  … und \(en.details.count - 8) weitere\n" }
            t += "\nNur hinzufügen, wenn du das nachvollziehen kannst und der Quelle traust."
            let a = NSAlert()
            a.alertStyle = .warning
            a.messageText = "Rad hinzufügen"
            a.informativeText = t
            a.addButton(withTitle: addText)
            a.addButton(withTitle: "Abbrechen")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        guard add(wheels) > 0 else { return }
        en.addBtn?.title = doneText
        en.addBtn?.isEnabled = false
        if closeAfter { win.close() }
    }
}
