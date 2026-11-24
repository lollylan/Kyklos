import Foundation

/// Lädt und speichert die Konfiguration unter ~/Library/Application Support/Kyklos/Kyklos.json – dasselbe Format wie
/// die Kyklos.json neben der Windows-Exe.
enum ConfigStore {
    static let fileName = "Kyklos.json"

    static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let d = base.appendingPathComponent("Kyklos", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static var path: URL { dir.appendingPathComponent(fileName) }

    static func read(_ url: URL) throws -> Config {
        let data = try Data(contentsOf: url)
        guard let d = try J.parse(data) as? JDict else {
            throw NSError(domain: "Kyklos", code: 1, userInfo: [NSLocalizedDescriptionKey: "Die Datei enthält keine Kyklos-Konfiguration."])
        }
        return Config.fromJson(d)
    }

    /// Liest die Datei. problem nennt, was schiefging, falls auf die Vorgabe ausgewichen wurde.
    static func load() -> (Config, created: Bool, problem: String?) {
        let p = path
        if !FileManager.default.fileExists(atPath: p.path) { return (defaultConfig(), true, nil) }
        do {
            let cfg = try read(p)
            if cfg.wheels.isEmpty { cfg.wheels.append(defaultConfig().wheels[0]) }
            return (cfg, false, nil)
        } catch {
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmmss"
            let backup = p.deletingLastPathComponent().appendingPathComponent(fileName + ".defekt-" + f.string(from: Date()))
            try? FileManager.default.copyItem(at: p, to: backup)
            return (defaultConfig(), false,
                    "Die Konfiguration konnte nicht gelesen werden (\(error.localizedDescription)).\n\nSie wurde gesichert unter\n\(backup.path)\n\nKyklos startet mit den Beispiel-Rädern.")
        }
    }

    static func save(_ cfg: Config) throws {
        let data = try J.write(cfg.toJson())
        try data.write(to: path, options: .atomic)
    }

    /// Beispiel-Räder für den ersten Start – dieselben wie unter Windows.
    static func defaultConfig() -> Config {
        let orange = "#FF8A3D", gelb = "#F5C542", gruen = "#5DD28B", tuerkis = "#45CFC6",
            blau = "#62ABFF", violett = "#AC94FF", rot = "#FF7B7B", hell = "#E8EAED"

        func text(_ label: String, _ icon: String, _ color: String, _ t: String, sample: Bool = false) -> Slot {
            let a = ActionDef(.text); a.text = t; a.sample = sample
            return Slot(label: label, icon: icon, color: color, action: a)
        }
        func keys(_ label: String, _ icon: String, _ color: String, _ c: Chord) -> Slot {
            let a = ActionDef(.keys); a.keys = c
            return Slot(label: label, icon: icon, color: color, action: a)
        }

        let tools = ActionDef(.folder)
        tools.slots.append(keys("Kopieren", "v:kopieren", blau, .key("C", ctrl: true)))
        tools.slots.append(keys("Einfügen", "v:einfuegen", blau, .key("V", ctrl: true)))
        let all = ActionDef(.macro)
        all.stepDelayMs = 80
        let s1 = ActionDef(.keys); s1.keys = .key("A", ctrl: true)
        let s2 = ActionDef(.keys); s2.keys = .key("C", ctrl: true)
        all.steps = [s1, s2]
        tools.slots.append(Slot(label: "Alles kopieren", icon: "v:auswahl", color: violett, action: all))
        let snip = ActionDef(.media); snip.media = "snip"
        tools.slots.append(Slot(label: "Ausschnitt", icon: "v:ausschnitt", color: gruen, action: snip))
        let ocr = ActionDef(.media); ocr.media = "ocr"
        tools.slots.append(Slot(label: "Text erkennen", icon: "v:texterkennung", color: tuerkis, action: ocr))
        let calc = ActionDef(.open); calc.path = "/System/Applications/Calculator.app"
        tools.slots.append(Slot(label: "Rechner", icon: "v:rechner", color: gelb, action: calc))
        let lock = ActionDef(.media); lock.media = "lock"
        tools.slots.append(Slot(label: "Mac sperren", icon: "v:schloss", color: rot, action: lock))

        let w = Wheel()
        w.name = "Befunde"
        w.trigger = .key(0xDC)      // die ^-Taste auf deutscher Tastatur
        w.slots.append(text("Lunge", "v:lunge", blau,
            "Pulmo: Thorax symmetrisch, seitengleich belüftet. Vesikuläres Atemgeräusch beidseits, keine Rasselgeräusche, kein Giemen oder Brummen. Sonorer Klopfschall, Lungengrenzen gut atemverschieblich.", sample: true))
        w.slots.append(text("Herz", "v:herz", rot,
            "Cor: Herztöne rein und rhythmisch, keine pathologischen Herzgeräusche, normofrequent. Keine peripheren Ödeme, Halsvenen nicht gestaut.", sample: true))
        w.slots.append(text("Abdomen", "", gelb,
            "Abdomen: Bauchdecke weich, kein Druckschmerz, keine Abwehrspannung, keine Resistenzen. Darmgeräusche regelrecht über allen vier Quadranten. Leber und Milz nicht vergrößert tastbar, Nierenlager beidseits frei.", sample: true))
        w.slots.append(text("HNO", "v:ohr", gruen,
            "HNO: Rachen reizlos, Tonsillen nicht vergrößert, keine Beläge. Trommelfelle beidseits spiegelnd und intakt. Keine zervikalen Lymphknotenschwellungen.", sample: true))
        w.slots.append(text("Allgemein", "v:person", hell,
            "Patient in gutem Allgemein- und normalem Ernährungszustand, wach, zu allen Qualitäten orientiert, afebril.\n{oder}\n" +
            "Guter AZ, normaler EZ. Patient wach und allseits orientiert, {~kein Fieber | afebril | Temperatur im Normbereich}.\n{oder}\n" +
            "Patient wach, zeitlich, örtlich und zur Person orientiert, in gutem Allgemein- und normalem Ernährungszustand, fieberfrei.", sample: true))
        w.slots.append(text("Datum", "v:kalender", tuerkis, "{datum}: "))
        w.slots.append(Slot(label: "Werkzeuge", icon: "v:werkzeug", color: orange, action: tools))
        w.slots.append(Slot())

        let cfg = Config()
        cfg.wheels.append(w)
        return cfg
    }
}
