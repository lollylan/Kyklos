import Carbon.HIToolbox
import AppKit

/// Entwicklerhilfen ohne Berechtigungen und ohne Fenster:
///   --dev-render <ordner>   rendert das Rad in allen Aussehen als PNG zur Sichtprüfung
///   --dev-icon <datei.png>  rendert das Programmsymbol (1024 × 1024) für build.sh
enum Dev {
    static func png(_ size: CGSize, scale: CGFloat = 2, to url: URL, _ draw: (CGContext) -> Void) {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        draw(ctx)
        guard let img = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: img)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    static func render(_ dir: String) {
        Icons.load()
        let out = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let cfg = ConfigStore.defaultConfig()
        let side = 2 * WheelView.halfExtent
        for (k, skin) in Skin.all.enumerated() {
            for (name, slots, hover) in [("rad", cfg.wheels[0].slots, k % 2 == 0 ? 0 : 1),
                                         ("unterrad", cfg.wheels[0].slots[6].action.slots, 2)] {
                let v = WheelView(frame: NSRect(x: 0, y: 0, width: side, height: side))
                v.skin = skin
                v.setContent(slots, title: name == "rad" ? cfg.wheels[0].name : "Werkzeuge", hint: "Mitte bricht ab")
                v.hover = hover
                v.pointerOn = true
                v.pointerAngle = -CGFloat.pi / 2 + CGFloat(hover) * 2 * .pi / CGFloat(slots.count)
                for _ in 0..<60 { _ = v.tick(1.0 / 60) }
                let bg = skin.light ? NSColor(white: 0.55, alpha: 1) : NSColor(white: 0.93, alpha: 1)
                png(CGSize(width: side, height: side), to: out.appendingPathComponent("\(name)-\(skin.id).png")) { ctx in
                    ctx.setFillColor(bg.cgColor)
                    ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
                    ctx.translateBy(x: 0, y: side)
                    ctx.scaleBy(x: 1, y: -1)
                    v.render(ctx, size: CGSize(width: side, height: side))
                }
            }
        }
        // Milchglas über einem bunten Fenster-Hintergrund – durch dieselbe Weichzeichnung wie am Bildschirm.
        let bgSize = CGSize(width: side, height: side)
        let bgCtx = CGContext(data: nil, width: Int(side * 2), height: Int(side * 2), bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        bgCtx.scaleBy(x: 2, y: 2)
        bgCtx.setFillColor(NSColor.white.cgColor); bgCtx.fill(CGRect(origin: .zero, size: bgSize))
        for (i, col) in ["#2F6FB5", "#FF8A3D", "#5DD28B", "#AC94FF", "#15161A"].enumerated() {
            bgCtx.setFillColor(hexColor(col)!.cgColor)
            bgCtx.fill(CGRect(x: 40 + CGFloat(i) * 120, y: 60 + CGFloat(i % 2) * 260, width: 150, height: 260))
        }
        for row in 0..<18 { bgCtx.setFillColor(NSColor.darkGray.cgColor); bgCtx.fill(CGRect(x: 60, y: 30 + CGFloat(row) * 36, width: side - 160, height: 6)) }
        let bg = bgCtx.makeImage()!
        let gv = WheelView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        gv.skin = .milchglas
        gv.setContent(cfg.wheels[0].slots, title: "Befunde", hint: "Mitte bricht ab")
        gv.backdrop = Overlay.blur(bg, points: side)
        gv.backdropRect = CGRect(origin: .zero, size: bgSize)
        png(bgSize, to: out.appendingPathComponent("milchglas-echt.png")) { ctx in
            ctx.translateBy(x: 0, y: side)
            ctx.scaleBy(x: 1, y: -1)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: side); ctx.scaleBy(x: 1, y: -1)
            ctx.draw(bg, in: CGRect(origin: .zero, size: bgSize))
            ctx.restoreGState()
            gv.render(ctx, size: bgSize)
        }

        // Das Auge ohne gewähltes Segment, Blick nach rechts oben.
        let ev = WheelView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        ev.skin = .halloween
        ev.setContent(cfg.wheels[0].slots, title: "Befunde", hint: "")
        ev.gazeTarget = CGPoint(x: 120, y: -60)
        ev.resetDecor()
        for _ in 0..<60 { _ = ev.tick(1.0 / 60) }
        png(CGSize(width: side, height: side), to: out.appendingPathComponent("auge.png")) { ctx in
            ctx.setFillColor(NSColor(white: 0.93, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            ctx.translateBy(x: 0, y: side)
            ctx.scaleBy(x: 1, y: -1)
            ev.render(ctx, size: CGSize(width: side, height: side))
        }
        // Alle Symbole auf einen Blick.
        let all = Icons.sections.flatMap { $0.icons }
        let cols = 12, cell: CGFloat = 56
        let rows = (all.count + cols - 1) / cols
        let size = CGSize(width: CGFloat(cols) * cell, height: CGFloat(rows) * cell)
        png(size, to: out.appendingPathComponent("symbole.png")) { ctx in
            ctx.setFillColor(hexColor("#15161A")!.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            for (i, e) in all.enumerated() {
                let x = CGFloat(i % cols) * cell, y = CGFloat(i / cols) * cell
                Icons.draw(ctx, icon: e.0, image: nil, box: CGRect(x: x + 14, y: y + 14, width: 28, height: 28), color: .white)
            }
        }
        print("Gerendert nach \(out.path)")
    }

    static func icon(_ file: String) {
        // macOS-Symbole lassen rundum Luft (Raster 824 von 1024) – sonst wirkt das Rad größer als die anderen.
        png(CGSize(width: 1024, height: 1024), scale: 1, to: URL(fileURLWithPath: file)) { ctx in
            Logo.draw(ctx, size: 1024, inset: 100)
        }
    }
}

extension Dev {
    /// Prüft Tastenzuordnung und Textlogik ohne Berechtigungen.
    @MainActor static func selftest() -> Int32 {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ got: Any = "") {
            print((ok ? "ok    " : "FEHLER") + "  " + name + (ok ? "" : "  → \(got)"))
            if !ok { fails += 1 }
        }
        KeyMap.refreshLayout()
        let caret = KeyMap.macCode(0xDC)
        check("^ (VK 0xDC) liegt auf einer Mac-Taste", caret != nil, caret as Any)
        if let c = caret {
            check("… und diese Taste ergibt ^", KeyMap.character(ofMac: c) == "^", KeyMap.character(ofMac: c) as Any)
            check("… und wird wieder als 0xDC gespeichert", KeyMap.vk(ofMac: c) == 0xDC, KeyMap.vk(ofMac: c))
        }
        for ch in ["V", "C", "Z", "Y", "A", "4", "Q"] {
            let vk = Int(Character(ch).asciiValue!)
            let m = KeyMap.macCode(vk)
            check("\(ch) → Mac-Taste → \(ch)", m.map { KeyMap.character(ofMac: $0) == Character(ch.lowercased()) } ?? false,
                  m.map { String(describing: KeyMap.character(ofMac: $0)) } ?? "nil")
        }
        check("Pfeil links fest", KeyMap.macCode(0x25) == 123)
        check("Anzeige ⌘ + C", Chord.key("C", ctrl: true).display() == "⌘ + C", Chord.key("C", ctrl: true).display())
        check("Anzeige Taste ^", Chord.key(0xDC).display() == "Taste ^", Chord.key(0xDC).display())

        let t = "Seit {?Tage} Tagen {?Symptome: Husten | Schnupfen | Fieber}, Impfung {?FSME: ja / nein}, Dosis 5/10 mg {?Tage}."
        let gaps = Gaps.parse(t)
        check("drei Lücken (doppelte einmal)", gaps.count == 3, gaps.count)
        if gaps.count == 3 {
            check("Mehrfachauswahl", gaps[1].options == ["Husten", "Schnupfen", "Fieber"] && !gaps[1].single)
            check("Entweder-oder", gaps[2].single && gaps[2].options == ["ja", "nein"])
            gaps[0].value = "3"; gaps[1].picked = [true, false, true]; gaps[2].picked = [false, true]
            let f = Gaps.fill(t, gaps)
            check("gefüllt", f == "Seit 3 Tagen Husten und Fieber, Impfung nein, Dosis 5/10 mg 3.", f)
        }
        let v = "A {~x | y}\n{oder}\nB"
        check("zwei Varianten", Variants.of(v).count == 2)
        var seen = Set<String>()
        for _ in 0..<40 { seen.insert(Variants.resolve(v)) }
        check("alle Fassungen kommen vor", seen == ["A x", "A y", "B"], seen)
        let (e, back) = Placeholders.expand("Am {datum}: {cursor}Ende", clipboard: { "" })
        check("{cursor} und {datum}", back == 4 && e.hasSuffix(": Ende") && e.count == 19, "\(e) / \(back)")
        check("Summary mit Varianten", ActionDef.fromJson(["type": "text", "text": v]).summary().hasPrefix("2 Varianten · A x / y"))

        // Makro-Aufnahme mit simulierten Tasten.
        func code(_ c: Character) -> Int { KeyMap.keystroke(for: c)?.code ?? -1 }
        let caretCode = KeyMap.macCode(0xDC) ?? -1
        let r1 = MacroRecorder()
        r1.add(RecordedKey(code: code("h"), flags: [], time: 0))
        r1.add(RecordedKey(code: code("i"), flags: [], time: 100))
        r1.add(RecordedKey(code: code("c"), flags: .maskCommand, time: 900))
        let s1 = r1.finish().map { $0.type == .keys ? $0.keys.display() : $0.type == .delay ? "Pause \($0.delayMs)" : $0.text }
        check("Einzeltasten mit Pause", s1 == ["Taste H", "Taste I", "Pause 800", "⌘ + C"], s1)
        let r2 = MacroRecorder()
        r2.lettersAsText = true
        for (i, c) in "Hallx".enumerated() {
            r2.add(RecordedKey(code: code(Character(c.lowercased())), flags: c.isUppercase ? .maskShift : [], time: i * 100))
        }
        r2.add(RecordedKey(code: kVK_Delete, flags: [], time: 600))
        r2.add(RecordedKey(code: code("o"), flags: [], time: 700))
        r2.add(RecordedKey(code: caretCode, flags: [], time: 800))
        r2.add(RecordedKey(code: code("e"), flags: [], time: 900))
        r2.add(RecordedKey(code: kVK_Tab, flags: [], time: 1000))
        let s2 = r2.finish().map { $0.type == .keys ? $0.keys.display() : $0.text }
        check("Text, Rücktaste und ^ + e", s2 == ["Hallo" + "ê", "Tab"], s2)
        let sp = MacroRecorder.splitText("Hi @").map { $0.type == .keys ? $0.keys.display() : $0.text }
        check("„Hi @“ in Einzeltasten", sp == ["⇧ + H", "Taste I", "Leertaste", "⌥ + L"], sp)

        let cfg = ConfigStore.defaultConfig()
        let round = Config.fromJson(cfg.toJson())
        check("Konfiguration hin und zurück", NSDictionary(dictionary: round.toJson()).isEqual(to: cfg.toJson()))
        print(fails == 0 ? "Alles in Ordnung." : "\(fails) Fehler.")
        return fails == 0 ? 0 : 1
    }
}

extension Dev {
    /// Zeichnet die Einstellungen in mehreren Zuständen als PNG – ohne sichtbares Fenster und ohne Berechtigungen.
    @MainActor static func settings(_ dir: String, _ args: [String]) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Icons.load()
        KeyMap.refreshLayout()
        if args.count >= 4 { NSApp.appearance = NSAppearance(named: args[3] == "hell" ? .aqua : .darkAqua) }
        let host = AppHost()
        host.config = ConfigStore.defaultConfig()
        let w = SettingsWindow(host: host)
        w.win.setContentSize(NSSize(width: 1220, height: 800))
        func shot(_ name: String) {
            let v = w.win.contentView!
            v.layoutSubtreeIfNeeded()
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.windowBackgroundColor.setFill()
            v.bounds.fill()
            NSGraphicsContext.restoreGraphicsState()
            v.displayIgnoringOpacity(v.bounds, in: NSGraphicsContext(bitmapImageRep: rep)!)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        shot("einstellungen-text")
        for (name, part) in [("mitte", w.preview.superview!), ("seite", w.win.contentView!.subviews[0])] {
            guard let rep = part.bitmapImageRepForCachingDisplay(in: part.bounds) else { continue }
            part.cacheDisplay(in: part.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("teil-" + name + ".png"))
        }
        w.selectSlot(6)
        shot("einstellungen-unterrad-segment")
        w.enterFolder(w.slots[6])
        w.selectSlot(2)
        shot("einstellungen-makro")
        let m = w.cur.action
        let loop = ActionDef(.loop); loop.repeatCount = 3
        let d = ActionDef(.delay); loop.steps = [d]
        m.steps.append(loop)
        let f = ActionDef(.focus); f.path = "tomedo"
        m.steps.append(f)
        w.loadInspector()
        shot("einstellungen-schleife")
        w.showEditor(); w.selectWheel(host.config.wheels[0]); w.selectSlot(1)
        let k = w.cur; k.action.type = .keys; k.action.keys = .key("S", ctrl: true, shift: true)
        w.loadInspector()
        shot("einstellungen-tasten")
        w.showGeneral()
        shot("einstellungen-allgemein")
        print("Gerendert nach \(dir)")
    }
}

extension Dev {
    /// Zeigt die Einstellungen kurz wirklich auf dem Bildschirm und fotografiert das eigene Fenster.
    @MainActor static func settingsLive(_ file: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Icons.load()
        KeyMap.refreshLayout()
        let host = AppHost()
        host.config = ConfigStore.defaultConfig()
        let w = SettingsWindow(host: host)
        w.win.setFrameAutosaveName("")
        w.win.setContentSize(NSSize(width: 1220, height: 800))
        w.win.center()
        w.win.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            let id = CGWindowID(w.win.windowNumber)
            typealias Fn = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> Unmanaged<CGImage>?
            if let h = dlopen(nil, RTLD_NOW), let sym = dlsym(h, "CGWindowListCreateImage") {
                let f = unsafeBitCast(sym, to: Fn.self)
                if let img = f(.null, 1 << 3, id, 1 << 0)?.takeRetainedValue() {
                    try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                    print("Foto gespeichert")
                } else { print("Kein Bild erhalten") }
            }
            exit(0)
        }
        app.run()
    }
}

extension Dev {
    static func photo(_ w: NSWindow, _ file: String) {
        typealias Fn = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> Unmanaged<CGImage>?
        guard let h = dlopen(nil, RTLD_NOW), let sym = dlsym(h, "CGWindowListCreateImage") else { return }
        let f = unsafeBitCast(sym, to: Fn.self)
        if let img = f(.null, 1 << 3, CGWindowID(w.windowNumber), 1 << 0)?.takeRetainedValue() {
            try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
        } else if let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
        }
    }

    /// Öffnet ein Lückenfenster oder die Abfrage der Schleifen kurz wirklich und fotografiert es.
    @MainActor static func fillLive(_ file: String, counts: Bool) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Icons.load()
        Task { @MainActor in
            if counts {
                _ = await FillWindow.askCounts(["Schritt 2: Schleife mit 3 Schritten", "Schritt 4: Schleife mit 1 Schritt"], [10, 3], max: 999,
                                              title: "Etiketten drucken", hot: Palette.parse("#AC94FF"), skin: .graphit)
            } else {
                _ = await FillWindow.ask("Erkältungssymptome seit {?Tage} Tagen mit {?Symptome: Husten | Schnupfen | Heiserkeit | Kopfschmerzen}.\nFSME-Impfung aktuell: {?FSME-Impfung: ja / nein / unbekannt}. Datum {datum}.",
                                         title: "Infekt", hot: Palette.parse("#5DD28B"), skin: .graphit)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if let w = NSApp.windows.first(where: { $0.isVisible }) { photo(w, file) }
            exit(0)
        }
        app.run()
    }
}

extension Dev {
    @MainActor static func galleryLive(_ file: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Icons.load()
        Gallery.show(skin: .graphit) { _ in 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            if let w = NSApp.windows.first(where: { $0.isVisible }) { photo(w, file) }
            exit(0)
        }
        app.run()
    }
}

extension Dev {
    /// Zeichnet einen Briefausschnitt und liest ihn mit der Texterkennung.
    static func ocrTest() {
        let size = CGSize(width: 900, height: 330)
        let ctx = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        ctx.setFillColor(.white); ctx.fill(CGRect(origin: .zero, size: size))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let f = NSFont(name: "Times New Roman", size: 18) ?? .systemFont(ofSize: 18)
        let a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: NSColor.black]
        let rows = [(20.0, "Entlassmedikation:"), (50, "Ramipril 5 mg   1-0-0"), (80, "Metoprolol 47,5 mg   1-0-1"),
                    (140, "Kreatinin   1,1 mg/dl   0,7 – 1,2"), (170, "Hämoglobin   13,8 g/dl   12 – 16"), (230, "Größere Lücke darüber, Übergabe an den Hausarzt.")]
        for (y, t) in rows { NSAttributedString(string: t, attributes: a).draw(at: NSPoint(x: 30, y: size.height - 40 - y)) }
        let img = ctx.makeImage()!
        print((try? TextCapture.recognize(img)) ?? "FEHLER")
    }
}

extension Dev {
    static func aiTest() async {
        let p = AiProvider()
        p.kind = AiKinds.ollama
        print("lokal:", !p.external, "Adresse:", p.baseUrl)
        do {
            let models = try await AiClient.models(p, key: nil)
            print("Modelle:", models)
            p.model = models.first ?? ""
            let t0 = Date()
            let r = try await AiClient.complete(p, key: nil, instruction: AiTemplates.all[2].1,
                                                text: "Das wetter ist heute schön, und wir gehn spazieren", timeout: 300)
            print(String(format: "Antwort nach %.1f s: %@", Date().timeIntervalSince(t0), r.text))
        } catch let e as AiError { print("Fehler:", e.message, e.help) } catch { print("Fehler:", error) }
        for (u, exp) in [("http://192.168.178.20:11434", true), ("http://praxis-server:11434", true), ("https://ollama.example.com", false), ("http://10.1.2.3", true)] {
            print(u, AiProvider.isLocalAddress(u) == exp ? "ok" : "FEHLER")
        }
    }
}

extension Dev {
    @MainActor static func wheelLive(_ file: String, skin: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Icons.load()
        KeyMap.refreshLayout()
        let host = AppHost()
        host.config = ConfigStore.defaultConfig()
        host.config.settings.skin = skin
        let o = Overlay(host: host)
        o.open(host.config.wheels[0])
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if let w = NSApp.windows.first(where: { $0.isVisible && $0 is WheelPanel }) { photo(w, file) }
            exit(0)
        }
        app.run()
    }
}

extension Dev {
    @MainActor static func toastLive() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Icons.load()
        func make() {
            let t = Toast(hot: Palette.parse("#5DD28B"), skin: .graphit)
            t.busy("v:ki", "KI arbeitet …", "Ollama")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { t.done("v:haken", "Ersetzt", "2 s", "Testtext", ms: 800) }
        }
        make()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { print("sichtbar nach 0,8 s:", NSApp.windows.filter { $0.isVisible }.count) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { print("sichtbar nach 2,5 s:", NSApp.windows.filter { $0.isVisible }.count); exit(0) }
        app.run()
    }
}

let args = CommandLine.arguments
if args.count >= 2 && args[1] == "--dev-toast-live" { MainActor.assumeIsolated { Dev.toastLive() } }
if args.count >= 4 && args[1] == "--dev-wheel-live" { MainActor.assumeIsolated { Dev.wheelLive(args[2], skin: args[3]) } }
if args.count >= 2 && args[1] == "--dev-ai" {
    let done = DispatchSemaphore(value: 0)
    Task { await Dev.aiTest(); done.signal() }
    done.wait()
    exit(0)
}
if args.count >= 2 && args[1] == "--dev-ocr" { Dev.ocrTest(); exit(0) }
if args.count >= 3 && args[1] == "--dev-gallery-live" { MainActor.assumeIsolated { Dev.galleryLive(args[2]) } }
if args.count >= 2 && args[1] == "--dev-selftest" { exit(MainActor.assumeIsolated { Dev.selftest() }) }
if args.count >= 3 && (args[1] == "--dev-fill-live" || args[1] == "--dev-counts-live") {
    MainActor.assumeIsolated { Dev.fillLive(args[2], counts: args[1] == "--dev-counts-live") }
}
if args.count >= 3 && args[1] == "--dev-settings-live" {
    MainActor.assumeIsolated { Dev.settingsLive(args[2]) }
}
if args.count >= 3 && args[1] == "--dev-settings" {
    MainActor.assumeIsolated { Dev.settings(args[2], args) }
    exit(0)
}
if args.count >= 3 && args[1] == "--dev-render" {
    Dev.render(args[2])
    exit(0)
}
if args.count >= 3 && args[1] == "--dev-icon" {
    Dev.icon(args[2])
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let host = MainActor.assumeIsolated { AppHost() }
app.delegate = host
app.run()
