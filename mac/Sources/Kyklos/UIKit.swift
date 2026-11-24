import AppKit

// Kleine Bausteine für die Einstellungen: Bedienelemente mit Rückruf statt Ziel und Aktion, Beschriftungen in den
// Stilen der Windows-Version (Feldname, Hilfetext, Gruppenüberschrift).

enum UI {
    static func label(_ s: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    static func wrap(_ s: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.isSelectable = false
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    /// Hilfetext unter einem Feld.
    static func help(_ s: String) -> NSTextField { wrap(s, size: 11.5, color: .secondaryLabelColor) }

    /// Feldname über einem Eingabefeld.
    static func field(_ s: String) -> NSTextField { label(s, size: 12, weight: .medium, color: .secondaryLabelColor) }

    /// Kleine Überschrift in Großbuchstaben-Anmutung (Seitenleiste, Abschnitte).
    static func group(_ s: String) -> NSTextField { label(s, size: 11, weight: .semibold, color: .tertiaryLabelColor) }

    static func vstack(_ views: [NSView], spacing: CGFloat = 8, fill: Bool = true) -> NSStackView {
        let s = fill ? FillStack() : NSStackView()
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        s.setHuggingPriority(.defaultHigh, for: .vertical)
        for v in views { s.addArrangedSubview(v) }
        return s
    }

    static func hstack(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = spacing
        return s
    }

    static func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return v
    }

    static func separator() -> NSBox {
        let b = NSBox()
        b.boxType = .separator
        return b
    }

    static func symbol(_ name: String, size: CGFloat = 13) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .regular))
    }

    /// Ein Symbol aus Kyklos (Liniensymbol, SF Symbol oder eigenes Bild) als NSImage.
    static func iconImage(_ icon: String, image: NSImage?, size: CGFloat, color: NSColor = .labelColor) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            Icons.draw(ctx, icon: icon, image: image, box: r, color: color.usingColorSpace(.sRGB) ?? color)
            return true
        }
    }
}

final class CButton: NSButton {
    var onClick: (() -> Void)?

    convenience init(_ title: String, symbol: String? = nil, style: NSButton.BezelStyle = .rounded, _ action: (() -> Void)? = nil) {
        self.init(frame: .zero)
        self.title = title
        bezelStyle = style
        if let s = symbol, let img = UI.symbol(s) {
            image = img
            imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            imageHugsTitle = true
        }
        onClick = action
        target = self
        self.action = #selector(fire)
        setButtonType(.momentaryPushIn)
    }

    /// Randloser Knopf wie „BtnGhost“ unter Windows.
    static func ghost(_ title: String, symbol: String? = nil, _ action: (() -> Void)? = nil) -> CButton {
        let b = CButton(title, symbol: symbol, style: .inline, action)
        b.isBordered = false
        b.contentTintColor = .labelColor
        b.font = .systemFont(ofSize: 13)
        return b
    }

    static func icon(_ symbol: String, tip: String, _ action: (() -> Void)? = nil) -> CButton {
        let b = CButton("", symbol: symbol, style: .inline, action)
        b.isBordered = false
        b.toolTip = tip
        b.contentTintColor = .secondaryLabelColor
        b.widthAnchor.constraint(equalToConstant: 24).isActive = true
        return b
    }

    @objc private func fire() { onClick?() }
}

final class CField: NSTextField, NSTextFieldDelegate {
    var onChange: ((String) -> Void)?
    var onEnd: (() -> Void)?

    convenience init(_ text: String, placeholder: String = "", _ change: ((String) -> Void)? = nil) {
        self.init(frame: .zero)
        stringValue = text
        placeholderString = placeholder
        onChange = change
        delegate = self
        lineBreakMode = .byTruncatingTail
        usesSingleLineMode = true
        cell?.isScrollable = true
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    func controlTextDidChange(_ n: Notification) { onChange?(stringValue) }
    func controlTextDidEndEditing(_ n: Notification) { onEnd?() }

    static func number(_ v: Int, width: CGFloat = 72, _ change: @escaping (Int) -> Void) -> CField {
        let f = CField("\(v)") { s in if let n = Int(s.trimmingCharacters(in: .whitespaces)) { change(n) } }
        f.alignment = .right
        f.widthAnchor.constraint(equalToConstant: width).isActive = true
        return f
    }
}

/// Knopf, der beim Anklicken eine frisch erstellte Liste öffnet. Gewählt wird erst mit einem eigenen Klick auf einen
/// Eintrag – anders als bei einer Auswahlliste, die beim Loslassen der Maustaste schon übernehmen kann.
final class MenuButton: NSButton {
    var entries: (() -> [(String, NSImage?, () -> Void)])?
    private var actions: [() -> Void] = []

    convenience init(_ title: String, _ entries: @escaping () -> [(String, NSImage?, () -> Void)]) {
        self.init(frame: .zero)
        self.title = title + "  ▾"
        bezelStyle = .rounded
        self.entries = entries
        target = self
        action = #selector(open)
    }

    @objc private func open() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        actions = []
        let list = entries?() ?? []
        if list.isEmpty {
            let i = menu.addItem(withTitle: "Keine passenden Einträge", action: nil, keyEquivalent: "")
            i.isEnabled = false
        }
        for (n, e) in list.enumerated() {
            let i = menu.addItem(withTitle: e.0, action: #selector(pick(_:)), keyEquivalent: "")
            i.target = self
            i.tag = n
            i.image = e.1
            actions.append(e.2)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 4), in: self)
    }

    @objc private func pick(_ item: NSMenuItem) {
        guard item.tag < actions.count else { return }
        actions[item.tag]()
    }
}

/// Mehrzeiliges Textfeld mit Rückruf.
final class CTextArea: NSScrollView, NSTextViewDelegate {
    let text = NSTextView()
    var onChange: ((String) -> Void)?
    private let placeholder: String

    init(_ s: String, placeholder: String = "", height: CGFloat, _ change: ((String) -> Void)? = nil) {
        self.placeholder = placeholder
        super.init(frame: .zero)
        onChange = change
        hasVerticalScroller = true
        borderType = .bezelBorder
        autohidesScrollers = true
        text.isRichText = false
        text.allowsUndo = true
        text.font = .systemFont(ofSize: 13)
        text.textContainerInset = NSSize(width: 4, height: 6)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.string = s
        text.delegate = self
        text.drawsBackground = true
        text.backgroundColor = .textBackgroundColor
        documentView = text
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    var string: String {
        get { text.string }
        set { text.string = newValue }
    }

    func textDidChange(_ n: Notification) { onChange?(text.string) }

    /// Ersetzt die Auswahl und meldet die Änderung.
    func replaceSelection(_ s: String, select: NSRange? = nil) {
        let r = text.selectedRange()
        if text.shouldChangeText(in: r, replacementString: s) {
            text.replaceCharacters(in: r, with: s)
            text.didChangeText()
        }
        window?.makeFirstResponder(text)
        if let sel = select { text.setSelectedRange(sel) }
    }

    var selectedText: String {
        let r = text.selectedRange()
        return (text.string as NSString).substring(with: r)
    }
}

/// Auswahlliste mit Werten statt Indizes.
final class CPopup: NSPopUpButton {
    private var values: [AnyHashable] = []
    var onChange: ((AnyHashable) -> Void)?
    private var placeholder: String?

    convenience init(_ items: [(String, AnyHashable)], selected: AnyHashable?, placeholder: String? = nil, _ change: ((AnyHashable) -> Void)? = nil) {
        self.init(frame: .zero, pullsDown: placeholder != nil)
        self.placeholder = placeholder
        target = self
        action = #selector(changed)
        onChange = change
        setItems(items)
        if let s = selected { select(value: s) }
    }

    func setItems(_ items: [(String, AnyHashable)]) {
        removeAllItems()
        values = []
        if let p = placeholder { addItem(withTitle: p) }
        for (t, v) in items {
            addItem(withTitle: t)
            lastItem?.title = t     // gleiche Titel dürfen mehrfach vorkommen
            values.append(v)
        }
    }

    func setItems(_ items: [(String, AnyHashable, NSImage?)]) {
        setItems(items.map { ($0.0, $0.1) })
        for (i, it) in items.enumerated() {
            if let img = it.2 { item(at: i + (placeholder == nil ? 0 : 1))?.image = img }
        }
    }

    func select(value: AnyHashable) {
        if let i = values.firstIndex(of: value) { selectItem(at: i + (placeholder == nil ? 0 : 1)) }
    }

    var value: AnyHashable? {
        let i = indexOfSelectedItem - (placeholder == nil ? 0 : 1)
        return i >= 0 && i < values.count ? values[i] : nil
    }

    @objc private func changed() {
        guard let v = value else { return }
        onChange?(v)
    }
}

/// Schalter mit Text und Hilfetext daneben – wie die Schalter der Windows-Version.
final class CSwitch: NSStackView {
    let toggle = NSSwitch()
    var onChange: ((Bool) -> Void)?

    init(_ title: String, help: String? = nil, on: Bool, _ change: ((Bool) -> Void)? = nil) {
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .top
        spacing = 12
        toggle.state = on ? .on : .off
        toggle.target = self
        toggle.action = #selector(flip)
        toggle.controlSize = .small
        onChange = change
        var texts: [NSView] = [UI.wrap(title)]
        if let h = help { texts.append(UI.help(h)) }
        let col = UI.vstack(texts, spacing: 3)
        addArrangedSubview(col)
        addArrangedSubview(UI.spacer())
        addArrangedSubview(toggle)
    }

    required init?(coder: NSCoder) { fatalError() }

    var isOn: Bool {
        get { toggle.state == .on }
        set { toggle.state = newValue ? .on : .off }
    }

    @objc private func flip() { onChange?(isOn) }
}

/// Senkrechter Stapel, dessen Einträge die volle Breite nutzen (links bündig, Text bricht um).
final class FillStack: NSStackView {
    override func addArrangedSubview(_ v: NSView) {
        super.addArrangedSubview(v)
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalTo: widthAnchor, constant: -(edgeInsets.left + edgeInsets.right)).isActive = true
    }
}

/// Fläche in der Fensterfarbe – folgt hellem und dunklem Modus.
final class BackgroundView: NSView {
    var color: NSColor = .windowBackgroundColor
    override init(frame: NSRect) { super.init(frame: frame); clipsToBounds = true }
    required init?(coder: NSCoder) { fatalError() }
    // Seit macOS 14 kann das Zeichengebiet über den eigenen Rand hinausreichen – nur die eigene Fläche füllen,
    // sonst übermalt die Fläche ihre Nachbarn.
    override func draw(_ r: NSRect) { color.setFill(); bounds.intersection(r).fill() }
}

/// Ansicht mit y nach unten – als Inhalt von Rollbereichen, damit sie oben beginnen.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Rollbereich, in dem ein Stapel oben beginnt und die ganze Breite nutzt.
func scrolling(_ stack: NSStackView, insets: NSEdgeInsets) -> NSScrollView {
    let sv = NSScrollView()
    sv.hasVerticalScroller = true
    sv.autohidesScrollers = true
    sv.drawsBackground = false
    let doc = FlippedView()
    doc.translatesAutoresizingMaskIntoConstraints = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    doc.addSubview(stack)
    sv.documentView = doc
    NSLayoutConstraint.activate([
        doc.leadingAnchor.constraint(equalTo: sv.contentView.leadingAnchor),
        doc.trailingAnchor.constraint(equalTo: sv.contentView.trailingAnchor),
        doc.topAnchor.constraint(equalTo: sv.contentView.topAnchor),
        stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: insets.left),
        stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -insets.right),
        stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: insets.top),
        doc.bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: insets.bottom)
    ])
    return sv
}

extension NSView {
    func pin(_ child: NSView, _ insets: NSEdgeInsets = NSEdgeInsets()) {
        child.translatesAutoresizingMaskIntoConstraints = false
        addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            child.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom)
        ])
    }
}
