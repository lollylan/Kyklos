import Foundation

// Lückentext, Abwechslung und Platzhalter – dieselbe Schreibweise wie in der Windows-Version (src/FillIn.cs,
// src/ActionRunner.cs).

func regex(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression {
    try! NSRegularExpression(pattern: p, options: o)
}

extension NSRegularExpression {
    func matches(_ s: String) -> [NSTextCheckingResult] { matches(in: s, range: NSRange(s.startIndex..., in: s)) }

    func replace(_ s: String, _ f: (NSTextCheckingResult) -> String) -> String {
        var out = "", at = s.startIndex
        for m in matches(s) {
            guard let r = Range(m.range, in: s) else { continue }
            out += s[at..<r.lowerBound]
            out += f(m)
            at = r.upperBound
        }
        out += s[at...]
        return out
    }

    func split(_ s: String) -> [String] {
        var out: [String] = [], at = s.startIndex
        for m in matches(s) {
            guard let r = Range(m.range, in: s) else { continue }
            out.append(String(s[at..<r.lowerBound]))
            at = r.upperBound
        }
        out.append(String(s[at...]))
        return out
    }
}

func group(_ m: NSTextCheckingResult, _ i: Int, _ s: String) -> String? {
    let r = m.range(at: i)
    guard r.location != NSNotFound, let rr = Range(r, in: s) else { return nil }
    return String(s[rr])
}

/// Lücken im Text, die erst beim Einfügen gefüllt werden:
///   {?Tage}                                   Eingabefeld
///   {?Symptome: Husten | Schnupfen | Fieber}  Mehrfachauswahl
///   {?FSME-Impfung: ja / nein / unbekannt}    Entweder-oder
enum Gaps {
    static let pattern = regex("\\{\\?([^{}:]*)(?::([^{}]*))?\\}")
    static let slash = regex("\\s*(?:(?<!\\d)/|/(?!\\d))\\s*")

    final class Gap {
        var key = "", name = ""
        var options: [String]?
        var single = false
        var value = ""
        var picked: [Bool] = []

        var isChoice: Bool { options != nil }

        func result() -> String {
            guard let o = options else { return value.trimmingCharacters(in: .whitespacesAndNewlines) }
            return Gaps.joinList(o.enumerated().filter { picked[$0.offset] }.map { $0.element })
        }
    }

    static func has(_ text: String) -> Bool { !pattern.matches(text).isEmpty }

    static func nameOf(_ m: NSTextCheckingResult, _ s: String) -> String {
        let n = (group(m, 1, s) ?? "").trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "Lücke" : n
    }

    static func optionsOf(_ m: NSTextCheckingResult, _ s: String) -> (opts: [String]?, single: Bool) {
        guard let raw = group(m, 2, s) else { return (nil, false) }
        var single = !raw.contains("|") && !slash.matches(raw).isEmpty
        let parts = single ? slash.split(raw) : raw.components(separatedBy: "|")
        let o = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if o.count < 2 { single = false }
        return (o.isEmpty ? nil : o, single)
    }

    static func keyOf(_ m: NSTextCheckingResult, _ s: String) -> String {
        let (o, single) = optionsOf(m, s)
        return nameOf(m, s) + "\n" + (o == nil ? "" : (single ? "/\n" : "|\n") + o!.joined(separator: "\n"))
    }

    static func parse(_ text: String) -> [Gap] {
        var list: [Gap] = []
        for m in pattern.matches(text) {
            let key = keyOf(m, text)
            if list.contains(where: { $0.key == key }) { continue }
            let (o, single) = optionsOf(m, text)
            let g = Gap()
            g.key = key; g.name = nameOf(m, text); g.options = o; g.single = single
            g.picked = Array(repeating: false, count: o?.count ?? 0)
            list.append(g)
        }
        return list
    }

    static func fill(_ text: String, _ gaps: [Gap]) -> String {
        pattern.replace(text) { m in gaps.first { $0.key == keyOf(m, text) }?.result() ?? "" }
    }

    static func outline(_ text: String) -> String {
        pattern.replace(text) { "[" + nameOf($0, text) + "]" }
    }

    /// Text in Stücke zerlegt: Literal (gap == nil) oder Lücke.
    static func pieces(_ text: String, _ gaps: [Gap]) -> [(String?, Gap?)] {
        var out: [(String?, Gap?)] = []
        var at = text.startIndex
        for m in pattern.matches(text) {
            guard let r = Range(m.range, in: text) else { continue }
            if r.lowerBound > at { out.append((String(text[at..<r.lowerBound]), nil)) }
            let key = keyOf(m, text)
            out.append((nil, gaps.first { $0.key == key }))
            at = r.upperBound
        }
        if at < text.endIndex { out.append((String(text[at...]), nil)) }
        return out
    }

    /// „A", „A und B", „A, B und C".
    static func joinList(_ items: [String]) -> String {
        if items.isEmpty { return "" }
        if items.count == 1 { return items[0] }
        return items.dropLast().joined(separator: ", ") + " und " + items.last!
    }
}

/// Abwechslung: ganze Varianten mit {oder}, einzelne Formulierungen mit {~a | b}.
enum Variants {
    static let separator = regex("\\s*\\{oder\\}\\s*", .caseInsensitive)
    static let inline = regex("\\{~([^{}]*)\\}")
    private static var last: [String: Int] = [:]

    static func of(_ text: String) -> [String] {
        if separator.matches(text).isEmpty { return [text] }
        let list = separator.split(text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return list.isEmpty ? [""] : list
    }

    /// Wählt eine Variante (nie zweimal hintereinander dieselbe) und löst die Wechselformulierungen darin auf.
    static func resolve(_ text: String) -> String {
        let list = of(text)
        var i = 0
        if list.count > 1 {
            let prev = last[text]
            let had = prev != nil && prev! < list.count
            i = Int.random(in: 0..<(had ? list.count - 1 : list.count))
            if had && i >= prev! { i += 1 }
            last[text] = i
        }
        return inline.replace(list[i]) { m in
            let o = options(m, list[i])
            return o.randomElement() ?? ""
        }
    }

    static func options(_ m: NSTextCheckingResult, _ s: String) -> [String] {
        (group(m, 1, s) ?? "").components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func outline(_ text: String) -> String {
        inline.replace(text) { options($0, text).joined(separator: " / ") }
    }
}

enum Placeholders {
    static func dates(_ text: String) -> String {
        let now = Date()
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        var s = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        f.dateFormat = "dd.MM.yyyy"; s = s.replacingOccurrences(of: "{datum}", with: f.string(from: now))
        f.dateFormat = "HH:mm"; s = s.replacingOccurrences(of: "{uhrzeit}", with: f.string(from: now))
        f.dateFormat = "EEEE"; s = s.replacingOccurrences(of: "{wochentag}", with: f.string(from: now))
        return s
    }

    /// Ersetzt die Platzhalter. {cursor} wird entfernt; back sagt, wie viele Zeichen die Schreibmarke danach nach
    /// links wandern muss.
    static func expand(_ text: String, clipboard: () -> String) -> (String, Int) {
        var s = dates(text)
        if s.contains("{zwischenablage}") {
            s = s.replacingOccurrences(of: "{zwischenablage}", with: clipboard().replacingOccurrences(of: "\r\n", with: "\n"))
        }
        var back = 0
        if let r = s.range(of: "{cursor}") {
            let before = s[..<r.lowerBound].count
            s.removeSubrange(r)
            s = s.replacingOccurrences(of: "{cursor}", with: "")
            back = s.count - before
        }
        return (s, back)
    }

    static func preview(_ text: String) -> String {
        dates(text).replacingOccurrences(of: "{zwischenablage}", with: "[Zwischenablage]").replacingOccurrences(of: "{cursor}", with: "")
    }
}
