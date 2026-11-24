import AppKit

/// Mehrzeiliger, zentrierter Text mit Höchstzahl an Zeilen und „…“ am Ende – wie FormattedText unter WPF.
final class TextBox {
    let storage: NSTextStorage
    let layout = NSLayoutManager()
    let container: NSTextContainer
    let width: CGFloat

    init(_ s: String, font: NSFont, color: NSColor, maxWidth: CGFloat, maxLines: Int) {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byWordWrapping
        storage = NSTextStorage(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
        container = NSTextContainer(size: CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = maxLines
        container.lineBreakMode = .byTruncatingTail
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        width = maxWidth
        layout.ensureLayout(for: container)
    }

    var height: CGFloat { layout.usedRect(for: container).height }

    /// Zeichnet mit der oberen linken Ecke der Box bei p (Kontext mit y nach unten).
    func draw(_ ctx: CGContext, at p: CGPoint) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let range = layout.glyphRange(for: container)
        layout.drawGlyphs(forGlyphRange: range, at: p)
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Zeichnet das Rad: Scheibe, keilförmige Tasten mit gleich breiten Fugen, Display in der Nabe – dieselben Maße wie
/// unter Windows (src/WheelView.cs). Alle Maße sind Punkte bei Skalierung 1, Ursprung ist die Radmitte, y nach unten.
class WheelView: NSView {
    static let hubRadius: CGFloat = 84, innerRadius: CGFloat = 93, rimWidth: CGFloat = 6, keyGap: CGFloat = 5
    static let keyCorner: CGFloat = 8, liftPx: CGFloat = 4
    static let shadowPad: CGFloat = 84, maxOuter: CGFloat = 258
    static let halfExtent = maxOuter + shadowPad
    static let deadZone: CGFloat = 34
    static let recedeSeconds = 0.16

    static func outerFor(_ n: Int) -> CGFloat { n <= 4 ? 200 : n <= 6 ? 208 : n <= 8 ? 222 : n <= 10 ? 240 : maxOuter }

    override var isFlipped: Bool { true }

    private var slots: [Slot] = []
    private var title = "", hint = ""
    private var geo: [CGPath] = []
    private var glow: [CGFloat] = []
    private var labels: [[TextBox?]] = []
    private var labelW: [CGFloat] = []
    private var hubTitle: TextBox?, hubDesc: TextBox?
    private var hubFor = Int.min
    private(set) var outer: CGFloat = 222
    var skin = Skin.graphit { didSet { refresh() } }

    var hover = -1          // Segment unter dem Zeiger
    var selected = -1       // gewähltes Segment (nur Einstellungen)
    var flash = -1          // ausgelöstes Segment, bleibt beim Ausblenden erleuchtet
    var editMode = false
    var motion = true       // false, wenn „Bewegung reduzieren“ an ist
    var pointerOn = false
    var pointerAngle: CGFloat = 0
    var scale: CGFloat = 1
    var openT: CGFloat = 1  // 0..1, Einblendung
    var fade: CGFloat = 1   // 1..0, Ausblendung
    var deeper = false      // Unterrad: wächst stärker heraus
    var recede: CGFloat = 0 // 0..1: Wechsel ins Unterrad – dieses Rad tritt zurück

    var count: Int { slots.count }

    // Schmuck: Uhr, Blick des Auges, Lider, Schleier über dem Auge, solange das Display Text zeigt.
    private var time = 0.0, sinceOpen = 10.0, veil: CGFloat = 0, blinkAt = -1.0, nextBlink = 3.0
    private var gaze = CGPoint.zero
    var gazeTarget = CGPoint.zero       // Zeiger relativ zur Radmitte (Punkte bei Skalierung 1)
    var backdrop: CGImage?              // Milchglas: weichgezeichneter Bildschirm hinter dem Fenster
    var backdropRect = CGRect.zero      // wo dieses Bild in der Ansicht liegt
    /// Größe und Deckkraft der Scheibe im letzten Bild – für das Milchglas dahinter.
    private(set) var drawnScale: CGFloat = 1, drawnAlpha: CGFloat = 1

    /// Beim Erscheinen des Rads: Das Auge schlägt sich auf, die Spinne pendelt neu aus.
    func resetDecor() {
        sinceOpen = motion ? 0 : 10
        gaze = gazeTarget
        veil = 0
        blinkAt = -1
        nextBlink = time + 2.5 + Double.random(in: 0..<3)
    }

    private func closure() -> CGFloat {
        if !motion { return 0 }
        var c = 1 - WheelView.easeOut(CGFloat(min(1, sinceOpen / SkinDecor.openEyeSeconds)))
        if blinkAt >= 0 { c = max(c, CGFloat(sin(.pi * min(1, (time - blinkAt) / SkinDecor.blinkSeconds)))) }
        return c
    }

    static let semibold = { (s: CGFloat) in NSFont.systemFont(ofSize: s, weight: .semibold) }
    static let regular = { (s: CGFloat) in NSFont.systemFont(ofSize: s, weight: .regular) }

    func setContent(_ slots: [Slot], title: String, hint: String) {
        self.slots = slots
        self.title = title
        self.hint = hint
        let n = slots.count
        outer = WheelView.outerFor(n)
        glow = Array(repeating: 0, count: n)
        let step = 2 * CGFloat.pi / CGFloat(max(1, n))
        geo = (0..<n).map { i in
            let mid = -CGFloat.pi / 2 + CGFloat(i) * step
            return WheelView.buildKey(rIn: WheelView.innerRadius, rOut: outer - WheelView.rimWidth, a0: mid - step / 2,
                                      a1: mid + step / 2, gap: WheelView.keyGap, corner: WheelView.keyCorner)
        }
        refresh()
    }

    /// Nach Änderungen an Beschriftung, Symbol oder Aktion: Textlayouts verwerfen und neu zeichnen.
    func refresh() {
        labels = Array(repeating: [nil, nil], count: slots.count)
        labelW = Array(repeating: .nan, count: slots.count)
        hubFor = Int.min
        needsDisplay = true
    }

    /// Führt die Leucht-Übergänge nach; liefert true, solange sich noch etwas bewegt.
    func tick(_ dt: Double) -> Bool {
        var moving = false
        for i in 0..<glow.count {
            let target: CGFloat = (i == hover && !slots[i].isEmpty) || i == flash ? 1 : 0
            var g = glow[i]
            if g == target { continue }
            g += (target - g) * CGFloat(1 - exp(-dt / (target > g ? 0.03 : 0.085)))
            if abs(target - g) < 0.012 { g = target }
            glow[i] = g
            moving = true
        }
        if skin.animated {
            time += dt
            sinceOpen += dt
            let v: CGFloat = hover >= 0 || flash >= 0 ? 1 : 0
            if motion {
                let k = CGFloat(1 - exp(-dt / 0.06))
                gaze = CGPoint(x: gaze.x + (gazeTarget.x - gaze.x) * k, y: gaze.y + (gazeTarget.y - gaze.y) * k)
                veil += (v - veil) * CGFloat(1 - exp(-dt / 0.05))
                if blinkAt < 0 && time > nextBlink && veil < 0.5 { blinkAt = time }
                if blinkAt >= 0 && time - blinkAt > SkinDecor.blinkSeconds {
                    blinkAt = -1
                    nextBlink = time + 2.5 + Double.random(in: 0..<4.5)
                }
                moving = true
            } else {
                moving = moving || gaze != gazeTarget || veil != v
                gaze = gazeTarget
                veil = v
            }
        }
        return moving
    }

    static func indexFromAngle(_ angle: CGFloat, _ n: Int) -> Int {
        let step = 2 * CGFloat.pi / CGFloat(n)
        let i = Int(((angle + .pi / 2) / step).rounded())
        return ((i % n) + n) % n
    }

    /// Segment an einem Punkt der Ansicht; -1 = Nabe, -2 = außerhalb.
    func hitTest(at p: CGPoint) -> Int {
        let n = slots.count
        if n == 0 { return -2 }
        let dx = (p.x - bounds.width / 2) / scale, dy = (p.y - bounds.height / 2) / scale
        let d = sqrt(dx * dx + dy * dy)
        if d < WheelView.innerRadius - 4 { return -1 }
        if d > outer + WheelView.liftPx { return -2 }
        return WheelView.indexFromAngle(atan2(dy, dx), n)
    }

    static func polar(_ r: CGFloat, _ a: CGFloat) -> CGPoint { CGPoint(x: cos(a) * r, y: sin(a) * r) }

    /// Ringsegment mit runden Ecken. Die Seitenkanten laufen parallel zur Trennlinie, dadurch ist die Fuge innen wie
    /// außen gleich breit. Rundung: erst um den Radius verkleinern, dann mit rundem Stift aufweiten.
    static func buildKey(rIn: CGFloat, rOut: CGFloat, a0: CGFloat, a1: CGFloat, gap: CGFloat, corner: CGFloat) -> CGPath {
        let r1 = rIn + corner, r2 = rOut - corner, h = gap / 2 + corner
        let o1 = asin(h / r1), o2 = asin(h / r2)
        let core = CGMutablePath()
        core.addArc(center: .zero, radius: r2, startAngle: a0 + o2, endAngle: a1 - o2, clockwise: false)
        core.addLine(to: polar(r1, a1 - o1))
        core.addArc(center: .zero, radius: r1, startAngle: a1 - o1, endAngle: a0 + o1, clockwise: true)
        core.closeSubpath()
        let widened = core.copy(strokingWithWidth: corner * 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return core.union(widened)
    }

    static func easeOut(_ t: CGFloat) -> CGFloat { t >= 1 ? 1 : 1 - pow(2, -10 * t) }

    /// Schattenschicht: bis inner volle Deckkraft, dann in acht Stufen weich auslaufend.
    private func falloff(_ ctx: CGContext, center: CGPoint, inner: CGFloat, radius: CGFloat, alpha: CGFloat, power: CGFloat) {
        var colors: [CGColor] = [NSColor(white: 0, alpha: alpha / 255).cgColor]
        var locs: [CGFloat] = [0]
        for i in 0...8 {
            let t = CGFloat(i) / 8
            colors.append(NSColor(white: 0, alpha: (alpha * pow(1 - t, power)).rounded() / 255).cgColor)
            locs.append((inner + (radius - inner) * t) / radius)
        }
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locs) else { return }
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    private func ellipse(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, fill: NSColor?, stroke: NSColor? = nil, width: CGFloat = 1) {
        let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        if let f = fill { ctx.setFillColor(f.cgColor); ctx.fillEllipse(in: rect) }
        if let s = stroke { ctx.setStrokeColor(s.cgColor); ctx.setLineWidth(width); ctx.strokeEllipse(in: rect) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        render(ctx, size: bounds.size)
    }

    func render(_ ctx: CGContext, size: CGSize) {
        let n = slots.count
        if n == 0 { return }
        let e = deeper ? 1 - pow(1 - min(1, openT), 3) : WheelView.easeOut(openT)
        let show = deeper ? min(1, openT / 0.2) : e
        let rec = max(0, min(1, recede))
        let alpha = max(0, min(1, show * fade * (1 - rec * rec * (3 - 2 * rec))))
        let grow: CGFloat = deeper ? 0.24 : 0.06
        let s = scale * (1 - grow + grow * e) * (1 + 0.02 * (1 - fade)) * (1 - 0.08 * (1 - pow(1 - rec, 3)))
        drawnScale = s
        drawnAlpha = alpha
        if alpha < 0.004 { return }

        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        let sk = skin
        ctx.translateBy(x: size.width / 2, y: size.height / 2)
        ctx.scaleBy(x: s, y: s)

        // Zwei Schichten, beide nach unten versetzt: weiter Raumschatten und enger Kontaktschatten.
        falloff(ctx, center: CGPoint(x: 0, y: 22), inner: outer - 30, radius: outer + 60, alpha: sk.ambient, power: 2.0)
        falloff(ctx, center: CGPoint(x: 0, y: 5), inner: outer - 6, radius: outer + 10, alpha: sk.contact, power: 1.6)

        // Milchglas: unter der Scheibe der weichgezeichnete Bildschirm. Er steht beim Einblenden still, nur die Scheibe
        // wächst – wie eine Glasplatte, die über das Bild gelegt wird.
        if sk.decor == .frost, let bd = backdrop {
            ctx.saveGState()
            ctx.scaleBy(x: 1 / s, y: 1 / s)
            ctx.translateBy(x: -size.width / 2, y: -size.height / 2)
            let r = outer * s
            ctx.addEllipse(in: CGRect(x: size.width / 2 - r, y: size.height / 2 - r, width: 2 * r, height: 2 * r))
            ctx.clip()
            ctx.translateBy(x: 0, y: backdropRect.maxY + backdropRect.minY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(bd, in: backdropRect)
            ctx.restoreGState()
        }
        ellipse(ctx, .zero, outer - 0.5, fill: sk.chassis, stroke: sk.rim)
        if sk.decor == .frost { ellipse(ctx, .zero, outer + 0.5, fill: nil, stroke: NSColor(white: 0, alpha: 0.2)) }

        let step = 2 * CGFloat.pi / CGFloat(n)
        for i in 0..<n {
            let slot = slots[i]
            let empty = slot.isEmpty
            let g = editMode ? (i == selected && !empty ? 1 : 0) : glow[i]
            let mid = -CGFloat.pi / 2 + CGFloat(i) * step
            let fill: NSColor
            if empty { fill = editMode && i == hover ? sk.key : sk.keyEmpty }
            else { fill = (editMode && i == hover && i != selected ? sk.keyHot : sk.key).lerp(to: slot.colorValue, g) }

            let lift = motion ? WheelView.liftPx * g : 0
            ctx.saveGState()
            if lift > 0.01 {
                // Die gehobene Taste hinterlässt eine dunkle Mulde – so liest sich der Versatz als Hub.
                ctx.addPath(geo[i]); ctx.setFillColor(sk.seat.cgColor); ctx.fillPath()
                ctx.translateBy(x: cos(mid) * lift, y: sin(mid) * lift)
            }
            ctx.addPath(geo[i]); ctx.setFillColor(fill.cgColor); ctx.fillPath()
            if editMode && i == selected {
                ctx.addPath(geo[i]); ctx.setStrokeColor(sk.select.cgColor); ctx.setLineWidth(2); ctx.strokePath()
            }
            drawKeyContent(ctx, i, slot, mid, g > 0.5)
            ctx.restoreGState()
        }

        if sk.decor == .xmas { SkinDecor.drawXmas(ctx, outer: outer, time: time, motion: motion) }
        if sk.decor == .frost {
            // Lichtkante des Glases: oben hell, zu den Seiten auslaufend.
            ctx.saveGState()
            let ring = CGPath(ellipseIn: CGRect(x: -(outer - 1.25), y: -(outer - 1.25), width: 2 * (outer - 1.25), height: 2 * (outer - 1.25)), transform: nil)
            ctx.addPath(ring.copy(strokingWithWidth: 1.5, lineCap: .butt, lineJoin: .miter, miterLimit: 10))
            ctx.clip()
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                               colors: [NSColor(white: 1, alpha: 0.94).cgColor, NSColor(white: 1, alpha: 0).cgColor] as CFArray,
                               locations: [0, 0.55])!
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: -outer), end: CGPoint(x: 0, y: outer), options: [])
            ctx.restoreGState()
        }

        drawHub(ctx, n)

        if pointerOn && !editMode {
            let r = (WheelView.hubRadius + WheelView.innerRadius) / 2, d: CGFloat = 0.17
            let onKey = hover >= 0 && hover < n && !slots[hover].isEmpty
            ctx.addArc(center: .zero, radius: r, startAngle: pointerAngle - d, endAngle: pointerAngle + d, clockwise: false)
            ctx.setStrokeColor((onKey ? sk.tint(slots[hover].colorValue) : sk.text2).cgColor)
            ctx.setLineWidth(4)
            ctx.setLineCap(.round)
            ctx.strokePath()
        }

        if sk.decor == .eye { SkinDecor.drawSpider(ctx, outer: outer, time: time, sinceOpen: sinceOpen, motion: motion) }

        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private func drawKeyContent(_ ctx: CGContext, _ i: Int, _ slot: Slot, _ mid: CGFloat, _ lit: Bool) {
        let rOut = outer - WheelView.rimWidth
        let rc = (WheelView.innerRadius + rOut) / 2 + 1
        let px = cos(mid) * rc, py = sin(mid) * rc

        if slot.isEmpty {
            if editMode { Icons.draw(ctx, icon: "v:plus", image: nil, box: CGRect(x: px - 10, y: py - 10, width: 20, height: 20), color: skin.text3) }
            return
        }

        let folder = slot.action.type == .folder
        let hasIcon = slot.hasIcon
        let bmp = slot.bitmap
        let hasImage = bmp != nil
        let label = slot.displayLabel
        let showLabel = !label.isEmpty && !(hasIcon && slot.label.trimmingCharacters(in: .whitespaces).isEmpty)

        let tint = lit ? skin.ink : skin.tint(slot.colorValue)
        let labelY = hasIcon && showLabel ? py + (hasImage ? 20.5 : 15.5) : py
        let maxW = labelWidth(i, px, labelY, mid, folder)

        if hasIcon && showLabel {
            let ft = labelBox(i, label, lit, lit ? skin.ink : skin.text, 12.5, maxW, 2)
            let icon: CGFloat = hasImage ? 36 : 26, gap: CGFloat = 5
            let top = py - (icon + gap + ft.height) / 2
            Icons.draw(ctx, icon: slot.icon, image: bmp, box: CGRect(x: px - icon / 2, y: top, width: icon, height: icon), color: tint)
            ft.draw(ctx, at: CGPoint(x: px - maxW / 2, y: top + icon + gap))
        } else if hasIcon {
            let icon: CGFloat = hasImage ? 60 : 36
            Icons.draw(ctx, icon: slot.icon, image: bmp, box: CGRect(x: px - icon / 2, y: py - icon / 2, width: icon, height: icon), color: tint)
        } else {
            let ft = labelBox(i, label, lit, tint, 13.5, maxW, 3)
            ft.draw(ctx, at: CGPoint(x: px - maxW / 2, y: py - ft.height / 2))
        }

        if folder {
            // Winkel am Außenrand: hier geht es eine Ebene tiefer.
            let c = cos(mid), s = sin(mid)
            let tip = CGPoint(x: c * (rOut - 8), y: s * (rOut - 8))
            let back = CGPoint(x: c * (rOut - 12.5), y: s * (rOut - 12.5))
            ctx.setStrokeColor((lit ? skin.ink : skin.text2).cgColor)
            ctx.setLineWidth(1.75)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: back.x - s * 5.5, y: back.y + c * 5.5)); ctx.addLine(to: tip)
            ctx.move(to: CGPoint(x: back.x + s * 5.5, y: back.y - c * 5.5)); ctx.addLine(to: tip)
            ctx.strokePath()
        }
    }

    /// Breite, die eine waagerechte Beschriftung um (px, y) in dieser Taste hat.
    private func labelWidth(_ i: Int, _ px: CGFloat, _ y: CGFloat, _ mid: CGFloat, _ folder: Bool) -> CGFloat {
        if !labelW[i].isNaN { return labelW[i] }
        let half = CGFloat.pi / CGFloat(slots.count), rIn = WheelView.innerRadius + 5
        let rOut = outer - WheelView.rimWidth - (folder ? 17 : 5)
        func inside(_ x: CGFloat, _ yy: CGFloat) -> Bool {
            let r = sqrt(x * x + yy * yy)
            if r < rIn || r > rOut { return false }
            let a = atan2(yy, x) - mid
            let edge = half - abs(atan2(sin(a), cos(a)))
            return edge > 0 && r * sin(min(edge, .pi / 2)) >= WheelView.keyGap / 2 + 5
        }
        var room: CGFloat = 0
        var d: CGFloat = 2
        while d <= 70 {
            if !inside(px - d, y - 9) || !inside(px + d, y - 9) || !inside(px - d, y + 9) || !inside(px + d, y + 9) { break }
            room = d
            d += 2
        }
        labelW[i] = max(44, 2 * room)
        return labelW[i]
    }

    private func labelBox(_ i: Int, _ text: String, _ lit: Bool, _ color: NSColor, _ size: CGFloat, _ maxW: CGFloat, _ lines: Int) -> TextBox {
        let k = lit ? 1 : 0
        if let b = labels[i][k] { return b }
        let b = TextBox(text, font: WheelView.semibold(size), color: color, maxWidth: maxW, maxLines: lines)
        labels[i][k] = b
        return b
    }

    private func drawHub(_ ctx: CGContext, _ n: Int) {
        let sk = skin
        let key = hover >= 0 && hover < n ? hover : -1
        let eye = sk.decor == .eye
        if eye {
            // Halloween: In der Nabe sitzt ein Auge. Zeigt das Display Text, legt sich ein Schatten darüber.
            SkinDecor.drawEye(ctx, sk, gaze: gaze, closure: closure(), dilate: veil)
            if veil > 0.004 {
                ellipse(ctx, .zero, WheelView.hubRadius - 4, fill: NSColor(srgbRed: 8 / 255, green: 3 / 255, blue: 6 / 255, alpha: 176 / 255 * veil))
            }
            if key < 0 || veil < 0.004 { return }
        } else {
            // Blende und eingelassenes Display: der Ring macht aus der Scheibe eine Anzeige.
            if sk.decor == .xmas {
                // Messingblende um die Schneekugel.
                ctx.saveGState()
                ctx.addEllipse(in: CGRect(x: -WheelView.hubRadius, y: -WheelView.hubRadius, width: 2 * WheelView.hubRadius, height: 2 * WheelView.hubRadius))
                ctx.clip()
                let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                   colors: ["#F1D488", "#B98A35", "#7A561C", "#D7B260"].map { hexColor($0)!.cgColor } as CFArray, locations: [0, 0.45, 0.7, 1])!
                ctx.drawLinearGradient(g, start: CGPoint(x: -0.6 * WheelView.hubRadius, y: -WheelView.hubRadius),
                                       end: CGPoint(x: 0.6 * WheelView.hubRadius, y: WheelView.hubRadius), options: [])
                ctx.restoreGState()
                ellipse(ctx, .zero, WheelView.hubRadius, fill: nil, stroke: sk.hubRim)
            } else {
                ellipse(ctx, .zero, WheelView.hubRadius, fill: sk.bezel, stroke: sk.hubRim)
            }
            ellipse(ctx, .zero, WheelView.hubRadius - 4, fill: sk.hub)
            if sk.decor == .xmas { SkinDecor.drawSnowGlobe(ctx, time: time, motion: motion) }
        }

        if hubFor != key {
            hubFor = key
            var t: String, d: String
            if key < 0 { t = title; d = hint }
            else if slots[key].isEmpty { t = "Frei"; d = editMode ? "Anklicken und belegen" : "Keine Aktion" }
            else { t = slots[key].displayLabel; d = slots[key].action.summary() }
            if t == d { d = "" }
            hubTitle = t.isEmpty ? nil : TextBox(t, font: WheelView.semibold(15), color: sk.text, maxWidth: 128, maxLines: 2)
            let lines = (hubTitle?.height ?? 0) > 26 ? 3 : 4
            hubDesc = d.isEmpty ? nil : TextBox(d, font: WheelView.regular(12), color: sk.text2, maxWidth: 126, maxLines: lines)
        }
        let th = hubTitle?.height ?? 0, dh = hubDesc?.height ?? 0
        let gap: CGFloat = th > 0 && dh > 0 ? 5 : 0
        let y = -(th + gap + dh) / 2 - 1
        if eye { ctx.saveGState(); ctx.setAlpha(veil) }
        hubTitle?.draw(ctx, at: CGPoint(x: -64, y: y))
        hubDesc?.draw(ctx, at: CGPoint(x: -63, y: y + th + gap))
        if eye { ctx.restoreGState() }
    }
}
