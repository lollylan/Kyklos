import AppKit
import ApplicationServices

/// Das Programm vorn – zum Prüfen, für welches Programm ein Rad gilt.
struct FrontApp {
    let names: [String]     // Anzeigename, Name des Programmpakets, der ausführbaren Datei, Bundle-ID
    let title: String       // Titel des Fensters vorn (über die Bedienungshilfen)

    func matches(_ key: String) -> Bool {
        names.contains { $0.caseInsensitiveCompare(key) == .orderedSame }
    }

    static func names(of app: NSRunningApplication) -> [String] {
        var n: [String] = []
        if let s = app.localizedName { n.append(s) }
        if let u = app.bundleURL { n.append(u.deletingPathExtension().lastPathComponent) }
        if let u = app.executableURL { n.append(u.lastPathComponent) }
        if let b = app.bundleIdentifier { n.append(b) }
        return n
    }

    static func current() -> FrontApp? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return FrontApp(names: names(of: app), title: Accessibility.focusedWindowTitle(pid: app.processIdentifier) ?? "")
    }
}

enum Accessibility {
    static var trusted: Bool { AXIsProcessTrusted() }

    /// Fragt einmal nach der Berechtigung; macOS trägt Kyklos dabei in die Liste unter „Bedienungshilfen“ ein.
    static func prompt() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(u)
        }
    }

    static func element(pid: pid_t) -> AXUIElement {
        let e = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(e, 0.25)     // ein hängendes Programm darf die Eingabe nicht aufhalten
        return e
    }

    static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    static func focusedWindowTitle(pid: pid_t) -> String? {
        let app = element(pid: pid)
        guard let w = attr(app, kAXFocusedWindowAttribute) else { return nil }
        return attr(w as! AXUIElement, kAXTitleAttribute) as? String
    }

    static func windows(pid: pid_t) -> [AXUIElement] {
        (attr(element(pid: pid), kAXWindowsAttribute) as? [AXUIElement]) ?? []
    }
}

/// „Fenster nach vorn holen“: sucht das Programm (optional ein Fenster mit Teil des Titels), holt es auch verdeckt
/// oder minimiert nach vorn und startet das Programm bei Bedarf.
enum WindowFocus {
    static func find(_ key: String) -> NSRunningApplication? {
        let k = AppScope.programKey(key)
        if k.isEmpty { return nil }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        return apps.first { a in FrontApp.names(of: a).contains { $0.caseInsensitiveCompare(k) == .orderedSame } }
    }

    /// Holt ein Programm nach vorn. Ein Programm im Hintergrund darf unter macOS kein anderes aktivieren – über die
    /// Bedienungshilfen geht es trotzdem (AXFrontmost).
    static func activate(_ app: NSRunningApplication, window: AXUIElement? = nil) {
        if app.isHidden { app.unhide() }
        if let w = window {
            AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
        }
        app.activate()
        AXUIElementSetAttributeValue(Accessibility.element(pid: app.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    static func bring(_ a: ActionDef) async -> Bool {
        let path = a.path.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        let title = a.title.trimmingCharacters(in: .whitespaces)
        if path.isEmpty && title.isEmpty { return false }

        var app = path.isEmpty ? nil : find(path)
        if app == nil && !path.isEmpty && a.launch {
            guard Launcher.open(path, args: "", quiet: true) else { return false }
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                app = find(path)
                if let x = app, x.isFinishedLaunching { break }
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }

        let candidates = app.map { [$0] } ?? NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if title.isEmpty {
            guard let x = app else { return false }
            activate(x, window: Accessibility.windows(pid: x.processIdentifier).first)
        } else {
            var hit: (NSRunningApplication, AXUIElement)?
            for c in candidates {
                for w in Accessibility.windows(pid: c.processIdentifier) {
                    if let t = Accessibility.attr(w, kAXTitleAttribute) as? String, t.range(of: title, options: .caseInsensitive) != nil {
                        hit = (c, w); break
                    }
                }
                if hit != nil { break }
            }
            guard let (x, w) = hit else { return false }
            activate(x, window: w)
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        return true
    }
}
