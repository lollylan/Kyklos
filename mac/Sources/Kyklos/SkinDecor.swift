import AppKit

/// Schmuck der Aussehen, ganz aus Code gezeichnet – dieselben Formen wie unter Windows (src/SkinDecor.cs): das Auge
/// und die Spinne für Halloween, Lichterkette, Schneehaube, Stechpalme und Schneekugel für Weihnachten.
/// Ursprung ist die Radmitte, y nach unten.
enum SkinDecor {
    private static func c(_ hex: String) -> NSColor { hexColor(hex)! }
    private static func a(_ col: NSColor, _ alpha: CGFloat) -> NSColor { col.withAlphaComponent(max(0, min(1, alpha))) }
    private static func polar(_ r: CGFloat, _ ang: CGFloat) -> CGPoint { CGPoint(x: cos(ang) * r, y: sin(ang) * r) }

    /// Wie ein WPF-RadialGradientBrush auf einer Ellipse: Verlauf über die Ellipse, Brennpunkt relativ (0…1).
    private static func radial(_ ctx: CGContext, _ center: CGPoint, _ rx: CGFloat, _ ry: CGFloat, _ stops: [(CGFloat, NSColor)], origin: CGPoint? = nil) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map { $0.1.cgColor } as CFArray,
                                 locations: stops.map { $0.0 }) else { return }
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: rx, y: ry)
        ctx.addEllipse(in: CGRect(x: -1, y: -1, width: 2, height: 2))
        ctx.clip()
        let f = origin.map { CGPoint(x: ($0.x - 0.5) * 2, y: ($0.y - 0.5) * 2) } ?? .zero
        ctx.drawRadialGradient(g, startCenter: f, startRadius: 0, endCenter: .zero, endRadius: 1, options: [.drawsAfterEndLocation])
        ctx.restoreGState()
    }

    private static func fillVertical(_ ctx: CGContext, _ path: CGPath, _ top: NSColor, _ bottom: NSColor) {
        let b = path.boundingBoxOfPath
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1]) else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: b.minY), end: CGPoint(x: 0, y: b.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    private static func stroke(_ ctx: CGContext, _ path: CGPath, _ col: NSColor, _ w: CGFloat) {
        ctx.addPath(path)
        ctx.setStrokeColor(col.cgColor)
        ctx.setLineWidth(w)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
    }

    private static func ellipse(_ ctx: CGContext, _ p: CGPoint, _ rx: CGFloat, _ ry: CGFloat, _ col: NSColor) {
        ctx.setFillColor(col.cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - rx, y: p.y - ry, width: 2 * rx, height: 2 * ry))
    }

    /// Reproduzierbarer Zufall (wie System.Random mit festem Startwert – die genauen Zahlen dürfen abweichen).
    private struct Rng {
        var s: UInt64
        mutating func next() -> CGFloat {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((s >> 11) & 0xFFFFF) / CGFloat(0x100000)
        }
        mutating func int(_ n: Int) -> Int { Int(next() * CGFloat(n)) % n }
    }

    // ================================================================ Halloween: das Auge

    static let eyeRadius: CGFloat = WheelView.hubRadius - 4, irisRadius: CGFloat = 31, maxGaze: CGFloat = 38
    static let blinkSeconds = 0.17, openEyeSeconds = 0.32, restingLid: CGFloat = 0.14

    private static let veins: [CGPath] = {
        var rnd = Rng(s: 13)
        let segs = [CGMutablePath(), CGMutablePath(), CGMutablePath()]
        func walk(_ start: CGPoint, _ d: CGFloat, _ steps: Int, _ len: CGFloat, _ main: Bool) {
            var p = start, dir = d
            for s in 0..<steps {
                dir += (rnd.next() - 0.5) * 0.75
                let q = CGPoint(x: p.x + cos(dir) * len, y: p.y + sin(dir) * len)
                let cls = main ? (s < 2 ? 0 : s < 4 ? 1 : 2) : 2
                segs[cls].move(to: p)
                segs[cls].addLine(to: q)
                if main && (s == 1 || s == 3) && rnd.next() < 0.75 { walk(q, dir + (rnd.next() < 0.5 ? -0.8 : 0.8), 3, len * 0.8, false) }
                p = q
                if hypot(q.x, q.y) < 34 { break }
            }
        }
        for k in 0..<13 {
            let ang = CGFloat(k) * 2 * .pi / 13 + (rnd.next() - 0.5) * 0.35
            walk(polar(eyeRadius + 2, ang), ang + .pi + (rnd.next() - 0.5) * 0.5, 6 + rnd.int(3), 6.5, true)
        }
        return segs
    }()

    private static let stria: (CGPath, CGPath) = {
        var rnd = Rng(s: 29)
        let dark = CGMutablePath(), light = CGMutablePath()
        let n = 56
        for j in 0..<n {
            let ang = CGFloat(j) * 2 * .pi / CGFloat(n) + (rnd.next() - 0.5) * 0.05
            dark.move(to: polar(irisRadius * (0.3 + rnd.next() * 0.06), ang))
            dark.addLine(to: polar(irisRadius * (0.78 + rnd.next() * 0.18), ang + (rnd.next() - 0.5) * 0.08))
            let b = ang + .pi / CGFloat(n)
            light.move(to: polar(irisRadius * 0.4, b))
            light.addLine(to: polar(irisRadius * (0.62 + rnd.next() * 0.14), b))
        }
        return (dark, light)
    }()

    /// Das Auge in der Nabe. gaze: Zeiger relativ zur Mitte, closure: 0 offen, 1 zu, dilate: 0…1 Schlitzpupille.
    static func drawEye(_ ctx: CGContext, _ skin: Skin, gaze: CGPoint, closure: CGFloat, dilate: CGFloat) {
        let R = eyeRadius
        ctx.setFillColor(skin.bezel.cgColor)
        ctx.setStrokeColor(skin.hubRim.cgColor)
        ctx.setLineWidth(1)
        let hub = CGRect(x: -WheelView.hubRadius, y: -WheelView.hubRadius, width: 2 * WheelView.hubRadius, height: 2 * WheelView.hubRadius)
        ctx.fillEllipse(in: hub)
        ctx.strokeEllipse(in: hub)
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: -R, y: -R, width: 2 * R, height: 2 * R))
        ctx.clip()

        radial(ctx, .zero, R, R, [(0, c("#FFF8EE")), (0.5, c("#F0E0CC")), (0.76, c("#DDAE98")), (0.9, c("#A9554A")), (1, c("#4A1517"))], origin: CGPoint(x: 0.4, y: 0.33))
        let veinCols: [(NSColor, CGFloat)] = [(a(c("#A3121A"), 0.62), 1.5), (a(c("#A3121A"), 0.5), 1.0), (a(c("#B0202A"), 0.38), 0.6)]
        for i in 0..<3 { stroke(ctx, veins[i], veinCols[i].0, veinCols[i].1) }

        // Die Iris wandert zum Zeiger und wird zum Rand hin perspektivisch schmaler – so liest sich die Scheibe als Kugel.
        let d = hypot(gaze.x, gaze.y)
        let shift = maxGaze * (1 - exp(-d / 70))
        let o = d > 0.001 ? CGPoint(x: gaze.x / d * shift, y: gaze.y / d * shift) : .zero
        let phi = atan2(o.y, o.x)
        let f = sqrt(max(0.2, 1 - pow(shift / (R * 1.08), 2)))
        ctx.saveGState()
        ctx.translateBy(x: o.x, y: o.y)
        ctx.rotate(by: phi)
        ctx.scaleBy(x: f, y: 1)
        ctx.rotate(by: -phi)
        radial(ctx, .zero, irisRadius + 7, irisRadius + 7, [(0, a(.black, 0)), (0.72, a(.black, 0)), (0.86, a(.black, 0.42)), (1, a(.black, 0))])
        radial(ctx, .zero, irisRadius, irisRadius, [(0, c("#FFE37A")), (0.28, c("#F6B03E")), (0.6, c("#D2561A")), (0.85, c("#6E1A08")), (1, c("#240603"))])
        stroke(ctx, stria.0, a(c("#3A0E04"), 0.36), 0.9)
        stroke(ctx, stria.1, a(c("#FFE9A8"), 0.24), 0.7)
        ctx.setStrokeColor(c("#160403").cgColor)
        ctx.setLineWidth(2.2)
        ctx.strokeEllipse(in: CGRect(x: -(irisRadius - 1), y: -(irisRadius - 1), width: 2 * (irisRadius - 1), height: 2 * (irisRadius - 1)))
        let slit = 4.5 + 9 * dilate
        ellipse(ctx, .zero, slit / 2, irisRadius * 0.86, c("#060102"))
        ctx.restoreGState()

        // Glanzlicht auf der feuchten Hornhaut: steht fest, das Licht kommt von oben links.
        let glint: [(CGFloat, NSColor)] = [(0, a(.white, 0.95)), (0.6, a(.white, 0.85)), (1, a(.white, 0))]
        ctx.saveGState()
        ctx.translateBy(x: -25, y: -30)
        ctx.rotate(by: -35 * .pi / 180)
        radial(ctx, .zero, 10.5, 7, glint)
        ctx.restoreGState()
        radial(ctx, CGPoint(x: -10, y: -42), 2.8, 2.8, glint)
        radial(ctx, .zero, R, R, [(0, a(.black, 0)), (0.7, a(.black, 0)), (1, a(.black, 0.62))])

        drawLids(ctx, max(restingLid, closure))
        ctx.restoreGState()
    }

    private static func drawLids(_ ctx: CGContext, _ cl: CGFloat) {
        let R = eyeRadius, W = R + 12
        let yu = -R - 8 + cl * (R + 20), yl = R + 8 - cl * (R - 4), k = 20 * (1 - cl)
        let edge = CGMutablePath()
        edge.move(to: CGPoint(x: -W, y: yu - k))
        edge.addQuadCurve(to: CGPoint(x: W, y: yu - k), control: CGPoint(x: 0, y: yu + k))
        stroke(ctx, edge, a(.black, 0.28), 9)

        let top = CGMutablePath()
        top.move(to: CGPoint(x: -W, y: -W))
        top.addLine(to: CGPoint(x: W, y: -W))
        top.addLine(to: CGPoint(x: W, y: yu - k))
        top.addQuadCurve(to: CGPoint(x: -W, y: yu - k), control: CGPoint(x: 0, y: yu + k))
        top.closeSubpath()
        fillVertical(ctx, top, c("#4C2331"), c("#2A1018"))
        stroke(ctx, edge, c("#0B0306"), 2)

        if yl < R + 2 {
            let bottom = CGMutablePath()
            bottom.move(to: CGPoint(x: -W, y: W))
            bottom.addLine(to: CGPoint(x: W, y: W))
            bottom.addLine(to: CGPoint(x: W, y: yl + k))
            bottom.addQuadCurve(to: CGPoint(x: -W, y: yl + k), control: CGPoint(x: 0, y: yl - k))
            bottom.closeSubpath()
            fillVertical(ctx, bottom, c("#2A1018"), c("#40202A"))
            stroke(ctx, bottom, c("#0B0306"), 2)
        }
    }

    /// Hängt rechts unten am Gehäuse und pendelt nach dem Öffnen aus.
    static func drawSpider(_ ctx: CGContext, outer: CGFloat, time: Double, sinceOpen: Double, motion: Bool) {
        let anchor = polar(outer - 2, 62 * .pi / 180)
        let swing = CGFloat(motion ? 0.32 * exp(-sinceOpen * 1.4) * sin(sinceOpen * 5.2) + 0.05 * sin(time * 1.25) : 0.04)
        let len = 34 + (motion ? 1.5 * CGFloat(sin(time * 0.9)) : 0)
        let body = CGPoint(x: anchor.x + sin(swing) * len, y: anchor.y + cos(swing) * len)
        let thread = CGMutablePath()
        thread.move(to: anchor)
        thread.addLine(to: body)
        stroke(ctx, thread, a(c("#E8E0F0"), 0.55), 0.8)

        ctx.saveGState()
        ctx.translateBy(x: body.x, y: body.y)
        ctx.rotate(by: -swing)
        ctx.translateBy(x: -body.x, y: -body.y)
        let legs = CGMutablePath()
        for side in [-1, 1] {
            let sd = CGFloat(side)
            for i in 0..<4 {
                let fi = CGFloat(i)
                let ly = body.y + 1 + fi * 2.6 - 3.5
                let knee = CGPoint(x: body.x + sd * (6.5 + fi * 0.6), y: ly - 4.5 + fi * 1.2)
                let foot = CGPoint(x: body.x + sd * (10 + fi * 1.2), y: ly + 3 + fi * 2.2)
                legs.move(to: CGPoint(x: body.x + sd * 2, y: ly))
                legs.addLine(to: knee)
                legs.addLine(to: foot)
            }
        }
        stroke(ctx, legs, c("#0B0710"), 1.4)
        ellipse(ctx, CGPoint(x: body.x, y: body.y + 5), 5.6, 6.8, c("#0B0710"))
        ellipse(ctx, CGPoint(x: body.x, y: body.y - 1.5), 3.6, 3.4, c("#0B0710"))
        ellipse(ctx, CGPoint(x: body.x - 1.3, y: body.y - 1.2), 0.8, 0.8, c("#FF4A2E"))
        ellipse(ctx, CGPoint(x: body.x + 1.3, y: body.y - 1.2), 0.8, 0.8, c("#FF4A2E"))
        ctx.restoreGState()
    }

    // ================================================================ Weihnachten

    private static let bulbColors = ["#FF5A4E", "#FFC94D", "#6FE07A", "#62B0FF", "#FF8FD0"].map { hexColor($0)! }
    private static let capFrom: CGFloat = -150 * .pi / 180, capTo: CGFloat = -30 * .pi / 180

    /// Schneehaube oben, Lichterkette rundherum, Stechpalme unten – über den Tasten, unter der Nabe.
    static func drawXmas(_ ctx: CGContext, outer: CGFloat, time: Double, motion: Bool) {
        drawLights(ctx, outer, time, motion)
        drawSnowCap(ctx, outer)
        drawHolly(ctx, CGPoint(x: 0, y: outer + 1))
    }

    private static func drawLights(_ ctx: CGContext, _ outer: CGFloat, _ time: Double, _ motion: Bool) {
        // Die Kette läuft vom rechten Ende der Schneehaube im Uhrzeigersinn bis zum linken.
        let from = capTo + 0.05, to = capFrom + 2 * .pi - 0.05
        let n = Int(((to - from) * outer / 27).rounded())
        let step = (to - from) / CGFloat(n)
        let wire = CGMutablePath()
        wire.move(to: polar(outer, from - step * 0.6))
        for i in 0...n {
            let ang = from + CGFloat(i) * step
            wire.addQuadCurve(to: polar(outer, ang), control: polar(outer + 6, ang - step / 2))
        }
        wire.addQuadCurve(to: polar(outer, to + step * 0.6), control: polar(outer + 6, to + step / 2))
        stroke(ctx, wire, c("#0A1711"), 1.1)

        for i in 0...n {
            let ang = from + CGFloat(i) * step
            let col = bulbColors[i % bulbColors.count]
            let tw = CGFloat(motion ? 0.5 + 0.5 * sin(time * (1.1 + Double(i % 5) * 0.37) + Double(i) * 2.1) : (i % 3 == 0 ? 0.55 : 1))
            let p = polar(outer + 1.5, ang)
            ctx.saveGState()
            ctx.setAlpha(0.25 + 0.75 * tw)
            radial(ctx, p, 14, 14, [(0, a(col, 0.7)), (0.35, a(col, 0.3)), (1, a(col, 0))])
            ctx.restoreGState()
            ctx.saveGState()
            ctx.translateBy(x: p.x, y: p.y)
            ctx.rotate(by: ang + .pi / 2)
            ctx.setFillColor(c("#2B3A31").cgColor)
            ctx.fill(CGRect(x: -2.2, y: 2.4, width: 4.4, height: 3))
            ellipse(ctx, CGPoint(x: 0, y: -1.2), 3.4, 4.6, col)
            ellipse(ctx, CGPoint(x: -0.9, y: -2.8), 1.1, 1.5, a(.white, 0.85 * (0.35 + 0.65 * tw)))
            ctx.restoreGState()
        }
    }

    private static func drawSnowCap(_ ctx: CGContext, _ outer: CGFloat) {
        let n = 90
        var pts = [CGPoint](repeating: .zero, count: 2 * (n + 1))
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n), ang = capFrom + (capTo - capFrom) * t
            let taper = pow(sin(.pi * t), 0.55)
            let up = taper * (7 + 2.8 * sin(ang * 9 + 1) + 1.6 * sin(ang * 23 + 0.4))
            let drip = pow(max(0, sin(ang * 13 + 0.7)), 6) * 7
            let down = taper * (7.5 + 1.5 * sin(ang * 17) + drip)
            pts[i] = polar(outer + up, ang)
            pts[2 * (n + 1) - 1 - i] = polar(outer - down, ang)
        }
        let cap = CGMutablePath()
        cap.addLines(between: pts)
        cap.closeSubpath()
        ctx.saveGState()
        ctx.translateBy(x: 0, y: 1.8)
        ctx.addPath(cap)
        ctx.setFillColor(a(.black, 0.28).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        fillVertical(ctx, cap, c("#FFFFFF"), c("#D5E3EE"))
    }

    private static let leaf: CGPath = {
        // Drei Stacheln je Seite, dazwischen nach innen gewölbte Bögen.
        let len: CGFloat = 38, width: CGFloat = 12
        let at: [CGFloat] = [0, 0.27, 0.52, 0.77, 1]
        func half(_ x: CGFloat) -> CGFloat { width * pow(sin(.pi * min(0.96, max(0.04, x))), 0.75) }
        let g = CGMutablePath()
        g.move(to: .zero)
        for side in [-1, 1] {
            let sd = CGFloat(side)
            let order = side < 0 ? [1, 2, 3, 4] : [3, 2, 1, 0]
            for k in order {
                let x = at[k]
                let prev = side < 0 ? k - 1 : k + 1
                let mid = (x + at[prev]) / 2
                let tip = (k == 4 || k == 0) ? CGPoint(x: x * len, y: 0) : CGPoint(x: x * len, y: sd * (half(x) + 2.6))
                g.addQuadCurve(to: tip, control: CGPoint(x: mid * len, y: sd * half(mid) * 0.62))
            }
        }
        g.closeSubpath()
        return g
    }()

    private static func drawHolly(_ ctx: CGContext, _ at: CGPoint) {
        for rot in [196.0, -16.0, 92.0] {
            ctx.saveGState()
            ctx.translateBy(x: at.x, y: at.y)
            ctx.rotate(by: CGFloat(rot) * .pi / 180)
            let s: CGFloat = rot == 92 ? 0.72 : 1
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: 2, y: 0)
            fillVertical(ctx, leaf, c("#2A7D45"), c("#145230"))
            stroke(ctx, leaf, c("#0D3A20"), 0.8)
            let rib = CGMutablePath()
            rib.move(to: CGPoint(x: 1, y: 0))
            rib.addLine(to: CGPoint(x: 32, y: 0))
            stroke(ctx, rib, c("#0D3A20"), 1)
            ctx.restoreGState()
        }
        for o in [CGPoint(x: -5.4, y: -2.4), CGPoint(x: 5.4, y: -2.8), CGPoint(x: 0, y: 4.4)] {
            let p = CGPoint(x: at.x + o.x, y: at.y + o.y)
            radial(ctx, p, 5.6, 5.6, [(0, c("#FF6B7A")), (0.55, c("#D41F37")), (1, c("#8E0C1F"))], origin: CGPoint(x: 0.35, y: 0.3))
            ellipse(ctx, CGPoint(x: p.x - 1.8, y: p.y - 1.9), 1.3, 1.3, a(.white, 0.85))
        }
    }

    // ---------------------------------------------------------------- Weihnachten: Schneekugel in der Nabe

    private struct Flake { let x, y, speed, phase, size, alpha: CGFloat }
    private static let flakes: [Flake] = {
        var rnd = Rng(s: 5)
        return (0..<26).map { _ in
            Flake(x: (rnd.next() * 2 - 1) * eyeRadius * 0.92, y: rnd.next() * 2 * eyeRadius, speed: 7 + rnd.next() * 9,
                  phase: rnd.next() * 6.28, size: 0.9 + rnd.next() * 1.4, alpha: 0.3 + rnd.next() * 0.4)
        }
    }()

    /// Leise rieselnder Schnee hinter der Schrift und eine kleine Schneewehe am Boden der Kugel.
    static func drawSnowGlobe(_ ctx: CGContext, time: Double, motion: Bool) {
        let R = eyeRadius
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: -R, y: -R, width: 2 * R, height: 2 * R))
        ctx.clip()
        let span = 2 * R + 10
        for f in flakes {
            let y = (f.y + (motion ? CGFloat(time) * f.speed : 0)).truncatingRemainder(dividingBy: span) - R - 5
            let x = f.x + (motion ? 3 * CGFloat(sin(time * 0.9 + Double(f.phase))) : 0)
            ellipse(ctx, CGPoint(x: x, y: y), f.size, f.size, a(.white, f.alpha))
        }
        // Bleibt unter der vierten Zeile des Displays, damit Schrift nie auf Schnee steht.
        let drift = CGMutablePath()
        drift.move(to: CGPoint(x: -R, y: R * 0.95))
        drift.addCurve(to: CGPoint(x: R, y: R * 0.84), control1: CGPoint(x: -R * 0.4, y: R * 0.8), control2: CGPoint(x: R * 0.3, y: R * 0.9))
        drift.addLine(to: CGPoint(x: R, y: R + 2))
        drift.addLine(to: CGPoint(x: -R, y: R + 2))
        drift.closeSubpath()
        fillVertical(ctx, drift, a(.white, 0.92), a(c("#CFE0EA"), 0.92))
        ctx.restoreGState()
    }
}
