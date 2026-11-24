import AppKit

/// Was ein Aussehen über die Grundfarben hinaus zeichnet.
enum Decor { case none, frost, eye, xmas }

/// Ein Aussehen des Rads – dieselben Farben wie unter Windows (src/Skin.cs).
final class Skin {
    static let defaultId = "graphit"

    let id: String, name: String, note: String
    var decor: Decor = .none
    var light = false
    var chassis, rim, key, keyHot, keyEmpty, seat, hub, bezel, hubRim, text, text2, text3, ink, select, fieldHover: NSColor
    var ambient: CGFloat = 74, contact: CGFloat = 132

    var animated: Bool { decor == .eye || decor == .xmas }

    init(id: String, name: String, note: String, decor: Decor = .none, light: Bool = false, _ c: [String],
         ambient: CGFloat = 74, contact: CGFloat = 132) {
        self.id = id; self.name = name; self.note = note; self.decor = decor; self.light = light
        let k = c.map { hexColor($0)! }
        chassis = k[0]; rim = k[1]; key = k[2]; keyHot = k[3]; keyEmpty = k[4]; seat = k[5]; hub = k[6]; bezel = k[7]
        hubRim = k[8]; text = k[9]; text2 = k[10]; text3 = k[11]; ink = k[12]; select = k[13]; fieldHover = k[14]
        self.ambient = ambient; self.contact = contact
    }

    static let graphit = Skin(id: "graphit", name: "Graphit", note: "Matt und dunkel, wie ein Bedienteil. Die Voreinstellung.",
        ["#15161A", "#2E3036", "#26282E", "#343841", "#1B1C20", "#0C0D10", "#0A0B0D", "#1D1F24", "#2A2C32",
         "#EDEEF0", "#A4A9B1", "#7B808A", "#15161A", "#FFFFFF", "#4A4E57"])

    static let hell = Skin(id: "hell", name: "Hell",
        note: "Helles Gehäuse, weiße Tasten. Die Tastenfarben werden in Ruhe abgedunkelt, damit sie auf Weiß lesbar bleiben.",
        light: true,
        ["#DFE2E6", "#C3C8CF", "#FBFBFC", "#EEF0F3", "#E9EBEE", "#B9BEC6", "#F6F7F8", "#CDD1D7", "#B4BAC2",
         "#15161A", "#4F545D", "#7E838C", "#15161A", "#15161A", "#9AA0A9"], ambient: 46, contact: 64)

    static let milchglas = Skin(id: "milchglas", name: "Milchglas",
        note: "Das Rad liegt wie eine Mattglasscheibe über dem Bildschirm, was dahinter ist, schimmert weichgezeichnet durch.",
        decor: .frost, light: true,
        ["#5CF2F4F8", "#C8FFFFFF", "#9EFFFFFF", "#C4FFFFFF", "#3DFFFFFF", "#24000000", "#B0FFFFFF", "#5CFFFFFF", "#D9FFFFFF",
         "#111216", "#3A3E46", "#5E636C", "#15161A", "#15161A", "#9AA0A9"], ambient: 40, contact: 52)

    static let halloween = Skin(id: "halloween", name: "Halloween",
        note: "In der Mitte sitzt ein Auge, das deinem Mauszeiger folgt und ab und zu blinzelt.",
        decor: .eye,
        ["#120D17", "#2C2035", "#221A2A", "#30253A", "#18121D", "#08050B", "#0A060C", "#2A1119", "#3D1A24",
         "#F2EADC", "#BBAE9F", "#7E7186", "#120D17", "#F2EADC", "#4A3B55"])

    static let weihnachten = Skin(id: "weihnachten", name: "Weihnachten",
        note: "Tannengrün mit Lichterkette, Schneehaube und Stechpalme, in der Mitte rieselt Schnee wie in einer Schneekugel.",
        decor: .xmas,
        ["#0F2A20", "#24503D", "#1A3C2E", "#244B3B", "#133225", "#061510", "#0A1D15", "#B98A35", "#5E4718",
         "#F7F2E8", "#B9CCC0", "#71917F", "#0F2A20", "#F7F2E8", "#3C6B56"])

    static let all = [graphit, hell, milchglas, halloween, weihnachten]

    static func get(_ id: String) -> Skin { all.first { $0.id == id } ?? graphit }
    static func exists(_ id: String) -> Bool { all.contains { $0.id == id } }

    // ---------------------------------------------------------------- Lesbarkeit auf hellen Geräten

    private static func lum(_ c: NSColor) -> CGFloat {
        let s = c.usingColorSpace(.sRGB) ?? c
        func ch(_ x: CGFloat) -> CGFloat { x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * ch(s.redComponent) + 0.7152 * ch(s.greenComponent) + 0.0722 * ch(s.blueComponent)
    }

    private static func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let la = lum(a), lb = lum(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Farbe von Symbol und Beschriftung einer Taste in Ruhe: auf hellen Geräten so weit abgedunkelt, dass sie auf der
    /// Tastenkappe 4,5:1 erreicht.
    func tint(_ input: NSColor) -> NSColor {
        guard light else { return input }
        var c = input.usingColorSpace(.sRGB) ?? input
        let against = decor == .frost ? hexColor("#E4E6EA")! : key
        var n = 0
        while n < 20 && Skin.contrast(c, against) < 4.5 {
            c = NSColor(srgbRed: c.redComponent * 0.9, green: c.greenComponent * 0.9, blue: c.blueComponent * 0.9, alpha: 1)
            n += 1
        }
        return c
    }
}

extension NSColor {
    func lerp(to b: NSColor, _ t: CGFloat) -> NSColor {
        let x = usingColorSpace(.sRGB) ?? self, y = b.usingColorSpace(.sRGB) ?? b
        return NSColor(srgbRed: x.redComponent + (y.redComponent - x.redComponent) * t,
                       green: x.greenComponent + (y.greenComponent - x.greenComponent) * t,
                       blue: x.blueComponent + (y.blueComponent - x.blueComponent) * t,
                       alpha: x.alphaComponent + (y.alphaComponent - x.alphaComponent) * t)
    }
}
