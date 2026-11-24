import AppKit
import ServiceManagement

/// Das Rad in klein für die Auswahl des Aussehens: vier Tasten, die obere leuchtet.
final class SkinChip: NSView {
    let skin: Skin
    var selected = false { didSet { needsDisplay = true } }
    var onPick: (() -> Void)?

    init(_ skin: Skin) {
        self.skin = skin
        super.init(frame: .zero)
        let name = UI.label(skin.name, size: 12)
        name.alignment = .center
        name.translatesAutoresizingMaskIntoConstraints = false
        addSubview(name)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 96), heightAnchor.constraint(equalToConstant: 112),
            name.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            name.centerXAnchor.constraint(equalTo: centerXAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ r: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if selected {
            NSColor.controlAccentColor.withAlphaComponent(0.15).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10).fill()
            NSColor.controlAccentColor.setStroke()
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
            p.lineWidth = 1.5
            p.stroke()
        }
        let outer: CGFloat = 124, hub: CGFloat = 46
        let s: CGFloat = 76 / (2 * (outer + 12))
        ctx.saveGState()
        ctx.translateBy(x: bounds.midX, y: 8 + 38)
        ctx.scaleBy(x: s, y: s)
        if skin.decor == .frost {
            // Etwas Farbe hinter dem Glas – sonst wäre Milchglas auf Weiß unsichtbar.
            for (c, p) in [("#FF8A3D", CGPoint(x: -70, y: -60)), ("#62ABFF", CGPoint(x: 80, y: -10)), ("#5DD28B", CGPoint(x: -20, y: 85))] {
                ctx.setFillColor(hexColor(c)!.withAlphaComponent(0.55).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - 70, y: p.y - 70, width: 140, height: 140))
            }
        }
        ctx.setFillColor(skin.chassis.cgColor)
        ctx.setStrokeColor(skin.rim.cgColor)
        ctx.setLineWidth(1 / s)
        let disc = CGRect(x: -outer, y: -outer, width: 2 * outer, height: 2 * outer)
        ctx.fillEllipse(in: disc)
        ctx.strokeEllipse(in: disc)
        for i in 0..<4 {
            let mid = -CGFloat.pi / 2 + CGFloat(i) * .pi / 2
            let k = WheelView.buildKey(rIn: hub + 7, rOut: outer - 9, a0: mid - .pi / 4, a1: mid + .pi / 4, gap: 11, corner: 10)
            ctx.addPath(k)
            ctx.setFillColor((i == 0 ? Palette.parse(Palette.defaultColor) : skin.key).cgColor)
            ctx.fillPath()
        }
        ctx.saveGState()
        let h = hub / WheelView.hubRadius
        ctx.scaleBy(x: h, y: h)
        if skin.decor == .eye {
            SkinDecor.drawEye(ctx, skin, gaze: CGPoint(x: 40, y: 18), closure: 0, dilate: 0.2)
        } else {
            let R = WheelView.hubRadius
            ctx.setFillColor((skin.decor == .xmas ? hexColor("#B98A35")! : skin.bezel).cgColor)
            ctx.fillEllipse(in: CGRect(x: -R, y: -R, width: 2 * R, height: 2 * R))
            ctx.setFillColor(skin.hub.cgColor)
            ctx.fillEllipse(in: CGRect(x: -R + 6, y: -R + 6, width: 2 * R - 12, height: 2 * R - 12))
            if skin.decor == .xmas { SkinDecor.drawSnowGlobe(ctx, time: 0, motion: false) }
        }
        ctx.restoreGState()
        if skin.decor == .xmas { SkinDecor.drawXmas(ctx, outer: outer, time: 0, motion: false) }
        ctx.restoreGState()
    }

    override func mouseDown(with e: NSEvent) { onPick?() }
}

extension SettingsWindow {
    func buildGeneral() -> NSView {
        let st = cfg.settings
        let stack = UI.vstack([], spacing: 0)
        func section(_ t: String) {
            if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(26, after: last) }
            let l = UI.label(t, size: 15, weight: .semibold)
            stack.addArrangedSubview(l)
            stack.setCustomSpacing(6, after: l)
        }
        func row(_ v: NSView) {
            let box = NSView()
            box.pin(v, NSEdgeInsets(top: 12, left: 0, bottom: 12, right: 0))
            stack.addArrangedSubview(box)
            stack.addArrangedSubview(UI.separator())
        }

        let title = UI.label("Allgemein", size: 22, weight: .semibold)
        stack.addArrangedSubview(title)

        section("Aussehen")
        var chips: [SkinChip] = []
        let skinHelp = UI.help(Skin.get(st.skin).note)
        let frostGrant = CButton("Freigabe einrichten …") { ScreenShot.requestAccess() }
        let frostNote = NoteBox([UI.wrap("Für echtes Milchglas braucht Kyklos die Freigabe „Aufnahme von Bildschirm & Systemaudio“ – dieselbe wie für „Text erkennen“. Damit schimmert der Bildschirm weichgezeichnet durch das Rad. Ohne sie zeigt Kyklos ein helleres Ersatzglas. Nach dem Einschalten Kyklos einmal neu starten."), frostGrant],
                                color: NSColor.systemOrange.withAlphaComponent(0.13))
        let showFrostNote = { (id: String) in frostNote.isHidden = !(Skin.get(id).decor == .frost && !CGPreflightScreenCaptureAccess()) }
        showFrostNote(st.skin)
        for sk in Skin.all {
            let c = SkinChip(sk)
            c.selected = sk.id == st.skin
            c.onPick = { [weak self] in
                guard let self = self else { return }
                for x in chips { x.selected = x === c }
                self.cfg.settings.skin = sk.id
                skinHelp.stringValue = sk.note
                showFrostNote(sk.id)
                self.preview.skin = sk
                self.updateTicker()
                self.touch()
            }
            chips.append(c)
        }
        row(UI.vstack([UI.hstack([UI.hstack(chips, spacing: 6), UI.spacer()]), skinHelp, frostNote], spacing: 10))

        section("Bedienung")
        row(CSwitch("Kurzes Antippen hält das Rad offen",
                    help: "Dann wählst du per Mausklick. Esc, ein Rechtsklick oder ein Klick in die Mitte schließt das Rad.",
                    on: st.tapSticky) { [weak self] on in self?.cfg.settings.tapSticky = on; self?.touch() })
        row(CSwitch("Mauszeiger nach der Auswahl zurücksetzen",
                    help: "Der Zeiger springt dorthin zurück, wo er vor dem Öffnen des Rads stand.",
                    on: st.restoreCursor) { [weak self] on in self?.cfg.settings.restoreCursor = on; self?.touch() })
        let scaleText = UI.label("\(Int((st.scale * 100).rounded())) %")
        scaleText.alignment = .right
        scaleText.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let slider = NSSlider(value: (st.scale * 20).rounded() * 5, minValue: 70, maxValue: 140, target: nil, action: nil)
        slider.numberOfTickMarks = 15
        slider.allowsTickMarkValuesOnly = true
        slider.widthAnchor.constraint(equalToConstant: 200).isActive = true
        let sliderTarget = SliderTarget { [weak self] v in
            scaleText.stringValue = "\(Int(v)) %"
            self?.cfg.settings.scale = v / 100
            self?.touch()
        }
        slider.target = sliderTarget
        slider.action = #selector(SliderTarget.changed(_:))
        objc_setAssociatedObject(slider, &SliderTarget.key, sliderTarget, .OBJC_ASSOCIATION_RETAIN)
        row(UI.hstack([UI.label("Größe des Rads"), UI.spacer(), slider, scaleText]))

        section("Text einfügen")
        let delay = CField.number(st.pasteDelayMs) { [weak self] v in self?.cfg.settings.pasteDelayMs = max(50, min(3000, v)); self?.touch() }
        delay.isEnabled = st.restoreClipboard
        row(CSwitch("Zwischenablage wiederherstellen",
                    help: "Nach dem Einfügen liegt wieder das in der Zwischenablage, was vorher darin war.",
                    on: st.restoreClipboard) { [weak self] on in
            self?.cfg.settings.restoreClipboard = on
            delay.isEnabled = on
            self?.touch()
        })
        let delayText = UI.vstack([UI.wrap("Wartezeit vor dem Wiederherstellen"),
                                   UI.help("Erhöhen, wenn ein Programm statt des Bausteins den alten Inhalt der Zwischenablage einfügt.")], spacing: 3)
        row(UI.hstack([delayText, delay, UI.label("ms", color: .secondaryLabelColor)], spacing: 8))

        section("KI-Anbieter")
        stack.addArrangedSubview(providerSection())

        section("System")
        row(CSwitch("Beim Anmelden starten",
                    help: "Kyklos startet mit deinem Benutzerkonto und sitzt dann in der Menüleiste.",
                    on: SMAppService.mainApp.status == .enabled) { [weak self] on in self?.host.setLoginItem(on) })
        let path = UI.help(ConfigStore.path.path)
        path.isSelectable = true
        let buttons = UI.hstack([
            CButton("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([ConfigStore.path]) },
            CButton("Exportieren …") { [weak self] in self?.exportAll() },
            CButton("Importieren …") { [weak self] in self?.importAll() }
        ])
        row(UI.vstack([UI.wrap("Konfigurationsdatei"), path, UI.hstack([buttons, UI.spacer()]),
                       UI.help("Dieselbe Datei wie unter Windows (Kyklos.json neben Kyklos.exe): Importieren übernimmt die Räder vom Windows-PC, Exportieren gibt sie dorthin zurück. Strg in Windows-Kombinationen gilt auf dem Mac als ⌘.")],
                      spacing: 6))

        let version = UI.label("Kyklos \(Version.string) für macOS · MIT-Lizenz", color: .secondaryLabelColor)
        let link = CButton.ghost("Erstellt von Dr. Florian Rasche · www.asklaion.de") {
            if let u = URL(string: "https://www.asklaion.de") { NSWorkspace.shared.open(u) }
        }
        link.contentTintColor = .secondaryLabelColor
        let quit = CButton("Kyklos beenden") { [weak self] in self?.host.quit() }
        let foot = NSView()
        foot.pin(UI.hstack([UI.vstack([version, link], spacing: 3, fill: false), UI.spacer(), quit]), NSEdgeInsets(top: 14, left: 0, bottom: 0, right: 0))
        stack.addArrangedSubview(foot)

        let sv = scrolling(stack, insets: NSEdgeInsets(top: 28, left: 40, bottom: 40, right: 40))
        stack.widthAnchor.constraint(lessThanOrEqualToConstant: 620).isActive = true
        let bg = BackgroundView()
        bg.pin(sv)
        return bg
    }

    func loadGeneral() {
        guard let g = generalView else { return }
        let keep = (g.subviews.first as? NSScrollView)?.contentView.bounds.origin
        g.removeFromSuperview()
        let n = buildGeneral()
        right.pin(n)
        generalView = n
        if let k = keep, let sv = n.subviews.first as? NSScrollView {
            n.layoutSubtreeIfNeeded()
            sv.contentView.scroll(to: k)
            sv.reflectScrolledClipView(sv.contentView)
        }
    }

    private func exportAll() {
        let p = NSSavePanel()
        p.title = "Konfiguration exportieren"
        p.nameFieldStringValue = "Kyklos.json"
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try J.write(cfg.toJson()).write(to: url, options: .atomic) }
        catch { Alerts.warn("Der Export ist fehlgeschlagen", error.localizedDescription) }
    }

    /// Ersetzt alle Räder durch die aus einer Datei – etwa die Kyklos.json vom Windows-PC.
    private func importAll() {
        cancelRecord()
        guard let url = openJson("Konfiguration importieren") else { return }
        do {
            let (c, d) = try SettingsWindow.readWheels(url)
            // Ein Einzelrad-Export bringt keine Einstellungen mit – dann bleiben die bisherigen.
            if d["settings"] == nil { c.settings = cfg.settings }
            guard ask("Alle \(cfg.wheels.count) vorhandenen Räder durch die \(c.wheels.count) Räder aus der Datei ersetzen?", ok: "Ersetzen",
                      info: "Die bisherige Konfiguration wird vorher daneben gesichert.") else { return }
            host.replaceConfig(c, backup: true)
        } catch {
            Alerts.warn("Die Datei ist keine gültige Kyklos-Konfiguration", error.localizedDescription)
        }
    }
}

final class SliderTarget: NSObject {
    static var key = 0
    let f: (Double) -> Void
    init(_ f: @escaping (Double) -> Void) { self.f = f }
    @objc func changed(_ s: NSSlider) { f((s.doubleValue / 5).rounded() * 5) }
}
