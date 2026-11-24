import AppKit

/// KI-Teile der Einstellungen – dieselben Texte und Warnungen wie unter Windows.
extension SettingsWindow {
    static let sourceItems: [(String, AnyHashable)] = [("Markierten Text (wird mit ⌘C kopiert)", AiSources.selection), ("Inhalt der Zwischenablage", AiSources.clipboard)]
    static let outputItems: [(String, AnyHashable)] = [("In die Zwischenablage legen", AiOutputs.clipboard), ("Markierung direkt ersetzen", AiOutputs.replace)]

    static func outputHelp(_ o: String) -> String {
        o == AiOutputs.replace
            ? "Sobald die KI fertig ist, wird die Markierung ersetzt – aber nur, wenn dasselbe Feld noch aktiv ist. Sonst liegt das Ergebnis in der Zwischenablage. Bis dahin nicht im Feld weitertippen."
            : "Ist die KI fertig, meldet sich Kyklos am Mauszeiger. Dann mit ⌘V einfügen – auch in einem anderen Programm."
    }

    func effectiveDefaultId() -> String {
        let st = cfg.settings
        return (st.providers.first { $0.id == st.defaultProvider } ?? st.providers.first)?.id ?? ""
    }

    static func providerLine(_ p: AiProvider) -> String { p.displayName + (p.external ? " · extern" : " · lokal") }

    /// „Standard: …“ und alle Anbieter.
    func providerItems() -> [(String, AnyHashable)] {
        let def = cfg.settings.providers.first { $0.id == effectiveDefaultId() }
        return [(def.map { "Standard: " + SettingsWindow.providerLine($0) } ?? "Standard-Anbieter (noch keiner eingerichtet)", "")] +
            cfg.settings.providers.map { (SettingsWindow.providerLine($0), AnyHashable($0.id)) }
    }

    func selectedProvider(_ id: String) -> AnyHashable { cfg.settings.providers.contains { $0.id == id } ? id : "" }

    // ---------------------------------------------------------------- Segment mit KI-Anweisung

    func aiPanel(_ slot: Slot) {
        let a = slot.action
        let templates = CPopup(AiTemplates.all.enumerated().map { ($0.element.0, AnyHashable($0.offset)) }, selected: nil,
                               placeholder: "Vorlage einsetzen …") { [weak self] v in
            guard let self = self, let i = v as? Int else { return }
            let t = AiTemplates.all[i]
            let now = a.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !now.isEmpty && now != t.1 && !self.ask("Die bisherige Anweisung durch die Vorlage „\(t.0)“ ersetzen?", ok: "Ersetzen") { return }
            a.text = t.1
            if t.0.hasPrefix("Arztbrief") { a.localOnly = true }
            if slot.label.trimmingCharacters(in: .whitespaces).isEmpty { slot.label = t.0 }
            self.slotChanged()
        }
        add(templates, top: 10)
        add(CTextArea(a.text, placeholder: "Was soll die KI mit dem Text tun?", height: 168) { [weak self] s in a.text = s; self?.slotChanged(false) }, top: 8)
        add(UI.help("Kyklos ergänzt jede Anweisung: nur das Ergebnis ausgeben, ohne Einleitung und Markdown, nichts erfinden. Das Ergebnis immer gegenlesen."))
        add(UI.field("Text holen"), top: 14)
        add(CPopup(SettingsWindow.sourceItems, selected: a.aiSource) { [weak self] v in a.aiSource = v as! String; self?.touch() })
        add(UI.field("Ergebnis"), top: 14)
        let outHelp = UI.help(SettingsWindow.outputHelp(a.aiOutput))
        add(CPopup(SettingsWindow.outputItems, selected: a.aiOutput) { [weak self] v in
            a.aiOutput = v as! String
            outHelp.stringValue = SettingsWindow.outputHelp(a.aiOutput)
            self?.touch()
        })
        add(outHelp)
        add(UI.field("KI-Anbieter"), top: 14)
        add(CPopup(providerItems(), selected: selectedProvider(a.provider)) { [weak self] v in
            a.provider = v as! String
            self?.touch()
            self?.loadInspector()
        })
        add(CSwitch("Nur lokal ausführen",
                    help: "Für Patientendaten. Die Anweisung läuft dann nie über einen externen Anbieter, auch nicht aus Versehen.",
                    on: a.localOnly) { [weak self] on in
            a.localOnly = on
            self?.touch()
            self?.loadInspector()
        }, top: 14)

        // Hinweis: kein Anbieter, externer Anbieter, oder extern trotz „Nur lokal“.
        let p = AiRunner.resolve(a, cfg.settings)
        var title: String?, text = "", danger = false
        if p == nil {
            title = "Noch kein KI-Anbieter eingerichtet"
            text = "Richte unter Allgemein Ollama oder einen Dienst ein. Bis dahin meldet das Segment beim Auslösen nur einen Hinweis."
        } else if p!.external && a.localOnly {
            danger = true
            title = "So wird die Anweisung nicht ausgeführt"
            text = "„\(p!.displayName)“ ist ein externer Anbieter, die Anweisung ist aber auf lokal beschränkt. Wähle einen Ollama-Anbieter im eigenen Netz."
        } else if p!.external {
            danger = true
            title = "Externer Anbieter – keine Patientendaten"
            text = "Der Text geht an „\(p!.displayName)“ und verlässt die Praxis. Unter keinen Umständen Patientendaten, Befunde oder Arztbriefe damit bearbeiten."
        }
        if let t = title {
            let head = UI.wrap(t, weight: .semibold, color: danger ? .systemRed : .labelColor)
            var views: [NSView] = [head, UI.wrap(text)]
            if p == nil { views.append(CButton("KI-Anbieter einrichten …") { [weak self] in self?.showGeneral(); self?.scrollGeneralToAi() }) }
            add(NoteBox(views, color: (danger ? NSColor.systemRed : NSColor.systemOrange).withAlphaComponent(0.13)), top: 14)
        }
    }

    func aiStepEditor(_ step: ActionDef) -> NSView {
        let warn = UI.help("")
        warn.textColor = .systemRed
        let note = { [weak self] in
            guard let self = self else { return }
            let p = AiRunner.resolve(step, self.cfg.settings)
            let t = p == nil ? "Noch kein KI-Anbieter eingerichtet."
                : p!.external && step.localOnly ? "„\(p!.displayName)“ ist extern – dieser Schritt bricht ab, weil er auf lokal beschränkt ist."
                : p!.external ? "Externer Anbieter: keine Patientendaten!" : ""
            warn.stringValue = t
            warn.isHidden = t.isEmpty
        }
        note()
        return UI.vstack([
            CTextArea(step.text, placeholder: "Was soll die KI mit dem Text tun?", height: 80) { [weak self] s in step.text = s; self?.touch() },
            UI.field("Text holen"),
            CPopup(SettingsWindow.sourceItems, selected: step.aiSource) { [weak self] v in step.aiSource = v as! String; self?.touch() },
            UI.field("Ergebnis"),
            CPopup(SettingsWindow.outputItems, selected: step.aiOutput) { [weak self] v in step.aiOutput = v as! String; self?.touch() },
            UI.field("KI-Anbieter"),
            CPopup(providerItems(), selected: selectedProvider(step.provider)) { [weak self] v in step.provider = v as! String; note(); self?.touch() },
            CSwitch("Nur lokal ausführen (Patientendaten)", on: step.localOnly) { [weak self] on in step.localOnly = on; note(); self?.touch() },
            warn,
            UI.help("Im Makro wartet der nächste Schritt, bis die KI fertig ist. Nach „Text erkennen“ als Quelle die Zwischenablage wählen.")
        ], spacing: 6)
    }

    // ---------------------------------------------------------------- Anbieter unter „Allgemein“

    func providerSection() -> NSView {
        var views: [NSView] = [UI.help("Segmente mit einer KI-Anweisung schicken markierten Text an ein Sprachmodell. Ollama läuft auf diesem Mac oder auf einem Rechner im Praxisnetz – die Texte verlassen die Praxis nicht.")]
        for p in cfg.settings.providers { views.append(providerEditor(p)) }
        let addBox = CPopup(AiKinds.all.map { ($0 == AiKinds.ollama ? "Ollama – lokal oder im Praxisnetz" : AiKinds.name($0) + " – extern, über das Internet", AnyHashable($0)) },
                            selected: nil, placeholder: "Anbieter hinzufügen …") { [weak self] v in self?.addProvider(v as! String) }
        views.append(UI.hstack([addBox, UI.spacer()]))
        let s = UI.vstack(views, spacing: 14)
        s.identifier = NSUserInterfaceItemIdentifier("ki-anbieter")
        return s
    }

    private func addProvider(_ kind: String) {
        if kind != AiKinds.ollama {
            let q = AiKinds.name(kind) + " ist ein Dienst im Internet. Alles, was du damit bearbeitest, verlässt die Praxis und wird auf den Servern des Anbieters verarbeitet.\n\n" +
                "UNTER KEINEN UMSTÄNDEN DÜRFEN DAMIT PATIENTENDATEN VERARBEITET WERDEN – keine Namen, Befunde, Arztbriefe, Diagnosen oder andere " +
                "personenbezogene Gesundheitsdaten (ärztliche Schweigepflicht § 203 StGB, DSGVO Art. 9).\n\n" +
                "Nur für Texte ohne jeden Personenbezug verwenden. Anweisungen für Patientendaten lassen sich mit „Nur lokal ausführen“ gegen externe Anbieter sperren."
            let a = NSAlert()
            a.alertStyle = .critical
            a.messageText = "Externer KI-Anbieter – keine Patientendaten"
            a.informativeText = q
            a.addButton(withTitle: "Abbrechen")
            a.addButton(withTitle: "Trotzdem hinzufügen")
            guard a.runModal() == .alertSecondButtonReturn else { return }
        }
        let st = cfg.settings
        let p = AiProvider()
        p.kind = kind
        let current = st.providers.first { $0.id == effectiveDefaultId() }
        if let c = current { st.defaultProvider = c.id }
        st.providers.append(p)
        // Ein lokaler Anbieter löst einen externen als Standard ab – so geht nichts aus Versehen ins Internet.
        if current == nil || (current!.external && !p.external) { st.defaultProvider = p.id }
        touch()
        loadGeneral()
        scrollGeneralToAi()
    }

    func scrollGeneralToAi() {
        DispatchQueue.main.async { [weak self] in
            guard let g = self?.generalView, let sv = g.subviews.first as? NSScrollView,
                  let target = SettingsWindow.find(sv, "ki-anbieter") else { return }
            let y = target.convert(NSPoint.zero, to: sv.documentView).y
            sv.contentView.scroll(to: NSPoint(x: 0, y: max(0, y - 40)))
            sv.reflectScrolledClipView(sv.contentView)
        }
    }

    static func find(_ v: NSView, _ id: String) -> NSView? {
        if v.identifier?.rawValue == id { return v }
        for s in v.subviews { if let f = find(s, id) { return f } }
        return nil
    }

    private func providerEditor(_ p: AiProvider) -> NSView {
        let kindLine = UI.help("")
        let warnText = UI.wrap("")
        let warn = NoteBox([UI.wrap("Externer Anbieter – keine Patientendaten", weight: .semibold, color: .systemRed), warnText],
                           color: NSColor.systemRed.withAlphaComponent(0.13))
        let refresh = {
            let reason = p.externalReason()
            kindLine.stringValue = AiKinds.name(p.kind) + (reason == nil ? " · lokal: die Texte bleiben im eigenen Netz" : " · extern")
            warn.isHidden = reason == nil
            if let r = reason {
                warnText.stringValue = r + " Was du damit bearbeitest, verlässt die Praxis. Unter keinen Umständen Patientendaten, Befunde oder Arztbriefe verarbeiten (Schweigepflicht § 203 StGB, DSGVO Art. 9) – nur Texte ohne Personenbezug."
            }
        }

        let name = CField(p.name, placeholder: AiKinds.name(p.kind)) { [weak self] s in p.name = String(s.prefix(40)); self?.touch() }
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        let std: NSView
        if effectiveDefaultId() == p.id {
            let l = UI.label("Standard", color: .secondaryLabelColor)
            l.toolTip = "Segmente ohne eigene Anbieterwahl nutzen diesen Anbieter."
            std = l
        } else {
            let b = CButton.ghost("Als Standard") { [weak self] in self?.cfg.settings.defaultProvider = p.id; self?.touch(); self?.loadGeneral() }
            b.toolTip = "Segmente ohne eigene Anbieterwahl nutzen dann diesen Anbieter."
            std = b
        }
        var removeBtn: CButton!
        removeBtn = CButton.ghost("Entfernen") { [weak self] in
            guard let self = self else { return }
            self.confirm(removeBtn, "Wirklich entfernen?") {
                self.cfg.settings.providers.removeAll { $0 === p }
                if self.cfg.settings.defaultProvider == p.id { self.cfg.settings.defaultProvider = "" }
                ApiKeys.remove(p.id)
                self.touch()
                self.loadGeneral()
            }
        }
        var views: [NSView] = [UI.hstack([name, std, removeBtn], spacing: 10), kindLine, warn]

        if p.kind == AiKinds.ollama {
            views.append(UI.field("Adresse"))
            views.append(CField(p.url, placeholder: "localhost:11434 – dieser Mac") { [weak self] s in p.url = s; refresh(); self?.touch() })
            views.append(UI.help("Leer lassen für diesen Mac. Für einen Rechner im Praxisnetz dessen Namen oder IP-Adresse eintragen, z. B. 192.168.178.20."))
        }

        if p.needsKey {
            views.append(UI.field("API-Schlüssel"))
            let keyHost = UI.vstack([], spacing: 0)
            views.append(keyHost)
            views.append(UI.help("Wird im Schlüsselbund dieses Macs gespeichert, nie angezeigt und nie exportiert. Auf einem anderen Rechner muss er neu eingetragen werden."))
            var buildKey: ((Bool) -> Void)!
            buildKey = { [weak self] edit in
                keyHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
                if let hint = ApiKeys.hint(p.id), !edit {
                    let shown = hint.count > 1 ? "Gespeichert, endet auf " + String(hint.dropFirst()) : "Gespeichert"
                    var del: CButton!
                    del = CButton.ghost("Entfernen") { [weak self] in
                        self?.confirm(del, "Wirklich entfernen?") { ApiKeys.remove(p.id); buildKey(false) }
                    }
                    keyHost.addArrangedSubview(UI.hstack([UI.label(shown), UI.spacer(), CButton("Ersetzen") { buildKey(true) }, del]))
                    return
                }
                let pw = NSSecureTextField()
                pw.placeholderString = "API-Schlüssel einfügen"
                let store = {
                    let k = pw.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !k.isEmpty else { return }
                    do { try ApiKeys.set(p.id, k) }
                    catch { Alerts.warn("Der Schlüssel konnte nicht gespeichert werden", error.localizedDescription); return }
                    buildKey(false)
                }
                let save = CButton("Speichern") { store() }
                pw.target = save
                pw.action = #selector(NSButton.performClick(_:))
                keyHost.addArrangedSubview(UI.hstack([pw, save]))
                if edit { self?.win.makeFirstResponder(pw) }
            }
            buildKey(false)
        }

        views.append(UI.field("Modell"))
        let model = CField(p.model, placeholder: "Modellname – oder „Modelle laden“") { [weak self] s in
            p.model = s.trimmingCharacters(in: .whitespaces); refresh(); self?.touch()
        }
        let status = UI.help("")
        status.isHidden = true
        let pick = CPopup([], selected: nil, placeholder: "Modell aus der Liste wählen …")
        pick.isHidden = true
        pick.onChange = { [weak self] v in
            guard let id = v as? String else { return }
            model.stringValue = id
            p.model = id
            refresh()
            self?.touch()
        }
        func setStatus(_ t: String, bad: Bool) { status.stringValue = t; status.textColor = bad ? .systemRed : .secondaryLabelColor; status.isHidden = false }
        func explain(_ e: Error) -> String {
            if let a = e as? AiError { return a.message + (a.help.isEmpty ? "." : ". " + a.help) }
            return e.localizedDescription
        }
        func key() throws -> String? {
            guard p.needsKey else { return nil }
            guard let k = ApiKeys.get(p.id) else { throw AiError(message: "Kein API-Schlüssel", help: "Erst den Schlüssel eintragen und speichern") }
            return k
        }
        var loadBtn: CButton!
        loadBtn = CButton("Modelle laden") {
            loadBtn.isEnabled = false
            loadBtn.title = "Lädt …"
            Task { @MainActor in
                defer { loadBtn.isEnabled = true; loadBtn.title = "Modelle laden" }
                do {
                    let ids = try await AiClient.models(p, key: try key())
                    pick.setItems(ids.map { ($0, AnyHashable($0)) })
                    pick.select(value: p.model)
                    pick.isHidden = ids.isEmpty
                    if ids.isEmpty {
                        setStatus(p.kind == AiKinds.ollama ? "Ollama läuft, hat aber noch kein Modell. Auf dem Ollama-Rechner zum Beispiel „ollama pull qwen3:8b“ ausführen." : "Keine Modelle gefunden.", bad: true)
                    } else {
                        setStatus((ids.count == 1 ? "1 Modell" : "\(ids.count) Modelle") + " verfügbar." + (p.model.isEmpty ? " Wähle eines aus der Liste." : ""), bad: false)
                    }
                } catch { setStatus(explain(error), bad: true) }
            }
        }
        views.append(UI.hstack([model, loadBtn]))
        views.append(pick)
        var testBtn: CButton!
        testBtn = CButton("Verbindung testen") {
            testBtn.isEnabled = false
            testBtn.title = "Teste …"
            let start = Date()
            Task { @MainActor in
                defer { testBtn.isEnabled = true; testBtn.title = "Verbindung testen" }
                do {
                    // Nur ein fester Prüftext – nie Inhalte aus der Praxis.
                    let r = try await AiClient.complete(p, key: try key(), instruction: "Antworte nur mit dem Wort OK.", text: "Verbindungstest", timeout: 180)
                    let answer = r.text.count > 40 ? String(r.text.prefix(38)) + " …" : r.text
                    setStatus(String(format: "Verbunden. Antwort nach %.1f s: „%@“", Date().timeIntervalSince(start), answer), bad: false)
                } catch { setStatus(explain(error), bad: true) }
            }
        }
        views.append(UI.hstack([testBtn, UI.spacer()]))
        views.append(status)
        refresh()
        let col = UI.vstack(views, spacing: 6)
        let box = NSView()
        box.pin(col, NSEdgeInsets(top: 6, left: 0, bottom: 14, right: 0))
        return UI.vstack([box, UI.separator()], spacing: 0)
    }
}
