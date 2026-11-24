import AppKit

/// Eingebaute Symbole. "v:name" ist ein Liniensymbol aus derselben Liste wie unter Windows (beim Bauen aus
/// src/Icons.cs übernommen, liegt als icons.json im Programm). "g:XXXX" ist unter Windows ein Zeichen der
/// Symbolschrift Segoe Fluent Icons – die gibt es auf dem Mac nicht, deshalb steht dafür das passende SF Symbol.
enum Icons {
    struct Section { let title: String; let icons: [(String, String)] }

    private(set) static var vectors: [String: String] = [:]
    private(set) static var sections: [Section] = []
    private static var cache: [String: CGPath] = [:]

    static func load() {
        guard vectors.isEmpty else { return }
        let candidates = [Bundle.main.url(forResource: "icons", withExtension: "json"),
                          URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("icons.json")]
        for case let url? in candidates {
            guard let data = try? Data(contentsOf: url), let d = (try? J.parse(data)) as? JDict else { continue }
            vectors = (d["vectors"] as? [String: String]) ?? [:]
            sections = J.a(d, "sections").compactMap { s in
                guard let s = s as? JDict else { return nil }
                let icons = J.a(s, "icons").compactMap { e -> (String, String)? in
                    guard let p = e as? [String], p.count == 2 else { return nil }
                    return (p[0], p[1])
                }
                let title = J.s(s, "title") == "Windows-Symbole" ? "Allgemeine Symbole" : J.s(s, "title")
                return Section(title: title, icons: icons)
            }
            return
        }
    }

    static func nameOf(_ id: String) -> String {
        for s in sections { if let e = s.icons.first(where: { $0.0 == id }) { return e.1 } }
        return ""
    }

    static func vector(_ name: String) -> CGPath? {
        if let p = cache[name] { return p }
        guard let data = vectors[name], let p = SvgPath.parse(data) else { return nil }
        cache[name] = p
        return p
    }

    /// SF Symbols für die Zeichen der Windows-Symbolschrift.
    static let glyphs: [String: String] = [
        "E8A5": "doc", "E70B": "note.text", "E70F": "pencil", "E8FD": "list.bullet", "E9F9": "chart.bar.doc.horizontal",
        "E787": "calendar", "E823": "clock", "E916": "stopwatch", "E77B": "person", "E716": "person.2", "E715": "envelope",
        "E8BD": "message", "E717": "phone", "E8C8": "doc.on.doc", "E77F": "doc.on.clipboard", "E8C6": "scissors",
        "E74E": "square.and.arrow.down", "E749": "printer", "E7A7": "arrow.uturn.backward", "E7A6": "arrow.uturn.forward",
        "E721": "magnifyingglass", "E72C": "arrow.clockwise", "E74D": "trash", "E710": "plus", "E73E": "checkmark",
        "E711": "xmark", "E8B7": "folder", "E8E5": "arrow.up.doc", "E8F1": "books.vertical", "E774": "globe", "E71B": "link",
        "E8A7": "macwindow.badge.plus", "E80F": "house", "E7F4": "desktopcomputer", "E765": "keyboard", "E962": "computermouse",
        "E756": "terminal", "E943": "chevron.left.forwardslash.chevron.right", "E713": "gearshape",
        "E90F": "wrench.and.screwdriver", "E8EF": "plus.forwardslash.minus", "E768": "play", "E769": "pause", "E71A": "stop",
        "E893": "forward.end", "E892": "backward.end", "E767": "speaker.wave.2", "E74F": "speaker.slash", "E8D6": "music.note",
        "E720": "mic", "E722": "camera", "E8B9": "photo", "E714": "video", "E72E": "lock", "E785": "lock.open",
        "E7E8": "power", "E708": "moon", "E706": "sun.max", "E7BA": "exclamationmark.triangle", "E946": "info.circle",
        "E897": "questionmark.circle", "E734": "star", "E8EC": "tag", "E7C1": "flag", "E718": "pin",
        "E707": "mappin.and.ellipse", "E753": "cloud", "E896": "arrow.down.circle", "E898": "arrow.up.circle",
        "E72D": "square.and.arrow.up", "E945": "bolt", "EA80": "lightbulb", "E8CB": "arrow.up.arrow.down",
        "E71C": "line.3.horizontal.decrease", "E8E1": "hand.thumbsup", "E76E": "smiley"
    ]

    /// Zeichnet Bild oder Symbol mittig in box (y nach unten). Bilder behalten ihre eigenen Farben.
    static func draw(_ ctx: CGContext, icon: String, image: NSImage?, box: CGRect, color: NSColor) {
        if let img = image, img.size.width > 0, img.size.height > 0 {
            let k = min(box.width / img.size.width, box.height / img.size.height)
            let w = img.size.width * k, h = img.size.height * k
            let r = CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
            // Runde Ecken, damit auch ein rechteckiges Foto wie ein Tastenbild sitzt und nicht wie ein Aufkleber.
            let corner = min(w, h) * 0.2
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil))
            ctx.clip()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()
            return
        }
        guard icon.count >= 3 else { return }
        if icon.hasPrefix("v:") {
            guard let p = vector(String(icon.dropFirst(2))) else { return }
            let s = min(box.width, box.height) / 24
            ctx.saveGState()
            ctx.translateBy(x: box.midX - 12 * s, y: box.midY - 12 * s)
            ctx.scaleBy(x: s, y: s)
            ctx.addPath(p)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(1.75)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            ctx.restoreGState()
            return
        }
        if icon.hasPrefix("g:") {
            let name = glyphs[String(icon.dropFirst(2)).uppercased()] ?? "square"
            let size = min(box.width, box.height) * 0.78
            // Einfarbig zeichnen und über die Form einfärben – die Palettenfarben würden mehrschichtige Symbole füllen.
            let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
            guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return }
            let k = min(box.width / img.size.width, box.height / img.size.height, 1)
            let w = img.size.width * k, h = img.size.height * k
            let r = CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
            var rect = CGRect(origin: .zero, size: img.size)
            guard let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return }
            ctx.saveGState()
            // Der Kontext zählt y nach unten, eine Maske liegt aber mit y nach oben – deshalb kurz zurückdrehen.
            ctx.translateBy(x: 0, y: r.maxY + r.minY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.beginTransparencyLayer(in: r, auxiliaryInfo: nil)
            ctx.draw(cg, in: r)
            ctx.setBlendMode(.sourceIn)
            ctx.setFillColor(color.cgColor)
            ctx.fill(r)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
    }
}

/// Liest SVG-Pfade (dieselbe Schreibweise, die WPF in Geometry.Parse versteht).
enum SvgPath {
    static func parse(_ d: String) -> CGPath? {
        var tokens: [String] = []
        var cur = ""
        func flush() { if !cur.isEmpty { tokens.append(cur); cur = "" } }
        for ch in d {
            if ch.isLetter && ch != "e" && ch != "E" { flush(); tokens.append(String(ch)) }
            else if ch == "," || ch == " " || ch == "\n" || ch == "\t" { flush() }
            else if ch == "-" {
                if let l = cur.last, l == "e" || l == "E" { cur.append(ch) } else { flush(); cur.append(ch) }
            } else if ch == "." && cur.contains(".") && !cur.contains("e") { flush(); cur.append(ch) }
            else { cur.append(ch) }
        }
        flush()

        let path = CGMutablePath()
        var i = 0
        var cmd: Character = "M"
        var p = CGPoint.zero, start = CGPoint.zero, lastCtrl: CGPoint?
        var lastCmd: Character = " "
        func num() -> CGFloat? {
            guard i < tokens.count, let v = Double(tokens[i]) else { return nil }
            i += 1
            return CGFloat(v)
        }
        func flag() -> Bool? {
            guard i < tokens.count else { return nil }
            // Flags dürfen ohne Trenner stehen ("01"); hier sind sie immer getrennt.
            let t = tokens[i]
            if t == "0" || t == "1" { i += 1; return t == "1" }
            if let v = Double(t) { i += 1; return v != 0 }
            return nil
        }
        while i < tokens.count {
            if let c = tokens[i].first, tokens[i].count == 1, c.isLetter { cmd = c; i += 1 }
            let rel = cmd.isLowercase
            let base = rel ? p : .zero
            switch cmd.uppercased().first! {
            case "M":
                guard let x = num(), let y = num() else { return nil }
                p = CGPoint(x: base.x + x, y: base.y + y)
                path.move(to: p)
                start = p
                cmd = rel ? "l" : "L"       // weitere Paare gelten als Linie
                lastCtrl = nil
            case "L":
                guard let x = num(), let y = num() else { return nil }
                p = CGPoint(x: base.x + x, y: base.y + y)
                path.addLine(to: p)
                lastCtrl = nil
            case "H":
                guard let x = num() else { return nil }
                p = CGPoint(x: (rel ? p.x : 0) + x, y: p.y)
                path.addLine(to: p)
                lastCtrl = nil
            case "V":
                guard let y = num() else { return nil }
                p = CGPoint(x: p.x, y: (rel ? p.y : 0) + y)
                path.addLine(to: p)
                lastCtrl = nil
            case "C":
                guard let x1 = num(), let y1 = num(), let x2 = num(), let y2 = num(), let x = num(), let y = num() else { return nil }
                let c1 = CGPoint(x: base.x + x1, y: base.y + y1), c2 = CGPoint(x: base.x + x2, y: base.y + y2)
                p = CGPoint(x: base.x + x, y: base.y + y)
                path.addCurve(to: p, control1: c1, control2: c2)
                lastCtrl = c2
            case "S":
                guard let x2 = num(), let y2 = num(), let x = num(), let y = num() else { return nil }
                let c1 = (lastCtrl != nil && "CcSs".contains(lastCmd)) ? CGPoint(x: 2 * p.x - lastCtrl!.x, y: 2 * p.y - lastCtrl!.y) : p
                let c2 = CGPoint(x: base.x + x2, y: base.y + y2)
                p = CGPoint(x: base.x + x, y: base.y + y)
                path.addCurve(to: p, control1: c1, control2: c2)
                lastCtrl = c2
            case "Q":
                guard let x1 = num(), let y1 = num(), let x = num(), let y = num() else { return nil }
                let c = CGPoint(x: base.x + x1, y: base.y + y1)
                p = CGPoint(x: base.x + x, y: base.y + y)
                path.addQuadCurve(to: p, control: c)
                lastCtrl = c
            case "T":
                guard let x = num(), let y = num() else { return nil }
                let c = (lastCtrl != nil && "QqTt".contains(lastCmd)) ? CGPoint(x: 2 * p.x - lastCtrl!.x, y: 2 * p.y - lastCtrl!.y) : p
                p = CGPoint(x: base.x + x, y: base.y + y)
                path.addQuadCurve(to: p, control: c)
                lastCtrl = c
            case "A":
                guard let rx = num(), let ry = num(), let rot = num(), let large = flag(), let sweep = flag(),
                      let x = num(), let y = num() else { return nil }
                let to = CGPoint(x: base.x + x, y: base.y + y)
                arc(path, from: p, to: to, rx: rx, ry: ry, angle: rot, large: large, sweep: sweep)
                p = to
                lastCtrl = nil
            case "Z":
                path.closeSubpath()
                p = start
                lastCtrl = nil
                // Nach Z muss ein Befehl folgen; Zahlen ohne Befehl wären ein Fehler im Pfad.
                if i < tokens.count, let c = tokens[i].first, !(tokens[i].count == 1 && c.isLetter) { return path }
            default:
                return nil
            }
            lastCmd = cmd
        }
        return path
    }

    /// Elliptischer Bogen nach SVG-Regeln (Endpunkt-Schreibweise → Mittelpunkt), angenähert durch Bézierkurven.
    static func arc(_ path: CGMutablePath, from p0: CGPoint, to p1: CGPoint, rx rxIn: CGFloat, ry ryIn: CGFloat,
                    angle: CGFloat, large: Bool, sweep: Bool) {
        if p0 == p1 { return }
        var rx = abs(rxIn), ry = abs(ryIn)
        if rx == 0 || ry == 0 { path.addLine(to: p1); return }
        let phi = angle * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var co = sqrt(max(0, num / den))
        if large == sweep { co = -co }
        let cxp = co * rx * y1 / ry, cyp = -co * ry * x1 / rx
        let cx = cp * cxp - sp * cyp + (p0.x + p1.x) / 2, cy = sp * cxp + cp * cyp + (p0.y + p1.y) / 2
        func ang(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let t1 = ang(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var dt = ang((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep && dt > 0 { dt -= 2 * .pi } else if sweep && dt < 0 { dt += 2 * .pi }
        let segs = max(1, Int(ceil(abs(dt) / (.pi / 2))))
        let step = dt / CGFloat(segs)
        let k = 4.0 / 3.0 * tan(step / 4)
        var t = t1
        func point(_ t: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * cos(t) * cp - ry * sin(t) * sp, y: cy + rx * cos(t) * sp + ry * sin(t) * cp)
        }
        func deriv(_ t: CGFloat) -> CGPoint {
            CGPoint(x: -rx * sin(t) * cp - ry * cos(t) * sp, y: -rx * sin(t) * sp + ry * cos(t) * cp)
        }
        for n in 0..<segs {
            let ta = t, tb = t + step
            let a = point(ta), b = n == segs - 1 ? p1 : point(tb)
            let da = deriv(ta), db = deriv(tb)
            path.addCurve(to: b, control1: CGPoint(x: a.x + k * da.x, y: a.y + k * da.y),
                          control2: CGPoint(x: b.x - k * db.x, y: b.y - k * db.y))
            t = tb
        }
    }
}
