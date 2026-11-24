import AppKit
import Carbon.HIToolbox

/// Übersetzt zwischen den Windows-Tastencodes in der Konfiguration und den Mac-Tastencodes.
///
/// Feste Tasten (Pfeile, F-Tasten, Esc …) liegen auf dem Mac immer am selben Code. Buchstaben, Ziffern und Satzzeichen
/// werden über das Zeichen gesucht, das sie im aktuellen Tastaturlayout erzeugen – so ist „Strg + Z“ aus einer
/// Windows-Konfiguration auch auf einer deutschen Mac-Tastatur ⌘Z, und die Taste ^ wird gefunden, wo immer sie liegt.
enum KeyMap {
    /// Mac-Tasten ohne Windows-Gegenstück: macBase + Mac-Tastencode.
    static let macBase = 0x20000

    static let fixed: [Int: Int] = [
        0x08: kVK_Delete, 0x09: kVK_Tab, 0x0D: kVK_Return, 0x1B: kVK_Escape, 0x20: kVK_Space,
        0x21: kVK_PageUp, 0x22: kVK_PageDown, 0x23: kVK_End, 0x24: kVK_Home,
        0x25: kVK_LeftArrow, 0x26: kVK_UpArrow, 0x27: kVK_RightArrow, 0x28: kVK_DownArrow,
        0x2D: kVK_Help, 0x2E: kVK_ForwardDelete, 0x14: kVK_CapsLock,
        0x70: kVK_F1, 0x71: kVK_F2, 0x72: kVK_F3, 0x73: kVK_F4, 0x74: kVK_F5, 0x75: kVK_F6, 0x76: kVK_F7, 0x77: kVK_F8,
        0x78: kVK_F9, 0x79: kVK_F10, 0x7A: kVK_F11, 0x7B: kVK_F12, 0x7C: kVK_F13, 0x7D: kVK_F14, 0x7E: kVK_F15,
        0x7F: kVK_F16, 0x80: kVK_F17, 0x81: kVK_F18, 0x82: kVK_F19, 0x83: kVK_F20,
        0x60: kVK_ANSI_Keypad0, 0x61: kVK_ANSI_Keypad1, 0x62: kVK_ANSI_Keypad2, 0x63: kVK_ANSI_Keypad3,
        0x64: kVK_ANSI_Keypad4, 0x65: kVK_ANSI_Keypad5, 0x66: kVK_ANSI_Keypad6, 0x67: kVK_ANSI_Keypad7,
        0x68: kVK_ANSI_Keypad8, 0x69: kVK_ANSI_Keypad9, 0x6A: kVK_ANSI_KeypadMultiply, 0x6B: kVK_ANSI_KeypadPlus,
        0x6D: kVK_ANSI_KeypadMinus, 0x6E: kVK_ANSI_KeypadDecimal, 0x6F: kVK_ANSI_KeypadDivide,
        0x90: kVK_ANSI_KeypadClear
    ]

    static let fixedBack: [Int: Int] = {
        var d: [Int: Int] = [:]
        for (vk, mac) in fixed where d[mac] == nil { d[mac] = vk }
        return d
    }()

    /// Zeichen der Windows-Satzzeichentasten auf der deutschen Tastatur (VK_OEM_…).
    static let oemChars: [Int: Character] = [
        0xBA: "ü", 0xBB: "+", 0xBC: ",", 0xBD: "-", 0xBE: ".", 0xBF: "#", 0xC0: "ö", 0xDB: "ß", 0xDC: "^",
        0xDD: "´", 0xDE: "ä", 0xE2: "<"
    ]

    /// Ersatz, falls das Layout ein Zeichen nicht kennt: die Lage auf einer US-Tastatur.
    static let oemPositional: [Int: Int] = [
        0xBA: kVK_ANSI_Semicolon, 0xBB: kVK_ANSI_Equal, 0xBC: kVK_ANSI_Comma, 0xBD: kVK_ANSI_Minus,
        0xBE: kVK_ANSI_Period, 0xBF: kVK_ANSI_Slash, 0xC0: kVK_ANSI_Grave, 0xDB: kVK_ANSI_LeftBracket,
        0xDC: kVK_ANSI_Backslash, 0xDD: kVK_ANSI_RightBracket, 0xDE: kVK_ANSI_Quote, 0xE2: kVK_ISO_Section
    ]

    // Zeichen ↔ Mac-Tastencode im aktuellen Layout. Nur auf dem Hauptthread aufgebaut und gelesen (die Textdienste
    // verlangen das); der Eingabe-Thread vergleicht nur fertig übersetzte Mac-Tastencodes.
    private static var charToCode: [Character: Int] = [:]
    private static var codeToChar: [Int: Character] = [:]
    private static var builtFor = ""
    private static var layoutData: Data?
    private static var reverse: [Character: (code: Int, shift: Bool, option: Bool)] = [:]

    /// Beim Start und nach jedem Wechsel des Tastaturlayouts aufrufen (Hauptthread).
    static func refreshLayout() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return }
        let id = (TISGetInputSourceProperty(src, kTISPropertyInputSourceID)).map {
            Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
        } ?? ""
        if id == builtFor && !charToCode.isEmpty { return }
        builtFor = id
        guard let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var c2k: [Character: Int] = [:], k2c: [Int: Character] = [:]
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            guard let layout = buf.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in 0..<128 {
                if fixedBack[code] != nil { continue }
                var dead: UInt32 = 0
                var len = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let err = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                         OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &len, &chars)
                guard err == noErr, len > 0 else { continue }
                let s = String(utf16CodeUnits: chars, count: len)
                guard let ch = s.lowercased().first, s.count == 1, !ch.isWhitespace, ch.unicodeScalars.first!.value >= 32 else { continue }
                k2c[code] = ch
                if c2k[ch] == nil { c2k[ch] = code }
            }
        }
        charToCode = c2k
        codeToChar = k2c
        layoutData = data
        // Umgekehrt: mit welcher Taste und welchen Zusatztasten entsteht ein Zeichen? (für „In Einzeltasten aufteilen“)
        var rev: [Character: (code: Int, shift: Bool, option: Bool)] = [:]
        for (shift, option) in [(false, false), (true, false), (false, true), (true, true)] {
            for code in 0..<128 where fixedBack[code] == nil {
                var dead: UInt32 = 0
                guard let t = translate(code, shift: shift, option: option, caps: false, dead: &dead, noDead: false), t.count == 1,
                      let ch = t.first, rev[ch] == nil, ch.unicodeScalars.first!.value >= 32 else { continue }
                rev[ch] = (code, shift, option)
            }
        }
        reverse = rev
    }

    /// Das Zeichen, das eine Taste mit diesen Zusatztasten im aktuellen Layout tippt. Eine Tottaste liefert ohne noDead
    /// nichts und setzt dead; mit noDead ihr eigenes Zeichen (^).
    static func translate(_ code: Int, shift: Bool, option: Bool, caps: Bool, dead: inout UInt32, noDead: Bool) -> String? {
        if layoutData == nil { refreshLayout() }
        guard let data = layoutData else { return nil }
        var mods: UInt32 = 0
        if shift { mods |= UInt32(shiftKey >> 8) }
        if option { mods |= UInt32(optionKey >> 8) }
        if caps { mods |= UInt32(alphaLock >> 8) }
        var len = 0
        var chars = [UniChar](repeating: 0, count: 8)
        let err: OSStatus = data.withUnsafeBytes { buf in
            guard let layout = buf.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
            return UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), mods, UInt32(LMGetKbdType()),
                                  noDead ? OptionBits(kUCKeyTranslateNoDeadKeysMask) : 0, &dead, 8, &len, &chars)
        }
        guard err == noErr, len > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: len)
    }

    /// Taste und Zusatztasten für ein Zeichen, oder nil (dann braucht es eine Tottaste oder gibt es nicht).
    static func keystroke(for ch: Character) -> (code: Int, shift: Bool, option: Bool)? {
        if reverse.isEmpty { refreshLayout() }
        return reverse[ch]
    }

    static func character(ofMac code: Int) -> Character? {
        if codeToChar.isEmpty { refreshLayout() }
        return codeToChar[code]
    }

    /// Mac-Tastencode für einen Windows-Code, oder nil.
    static func macCode(_ vk: Int) -> Int? {
        if vk >= macBase { return vk - macBase }
        if let f = fixed[vk] { return f }
        if charToCode.isEmpty { refreshLayout() }
        var ch: Character?
        if (0x41...0x5A).contains(vk) || (0x30...0x39).contains(vk) {
            ch = Character(UnicodeScalar(UInt8(vk))).lowercased().first
        } else if let c = oemChars[vk] {
            ch = c
        }
        if let c = ch, let code = charToCode[c] { return code }
        if (0x41...0x5A).contains(vk) || (0x30...0x39).contains(vk) { return ansiLetter[vk] }
        return oemPositional[vk]
    }

    /// Windows-Code für eine Mac-Taste – so wird ein auf dem Mac aufgenommener Auslöser gespeichert.
    static func vk(ofMac code: Int) -> Int {
        if let f = fixedBack[code] { return f }
        if let ch = character(ofMac: code) {
            if let a = ch.asciiValue {
                if (0x61...0x7A).contains(a) { return Int(a) - 0x20 }
                if (0x30...0x39).contains(a) { return Int(a) }
            }
            if let oem = oemChars.first(where: { $0.value == ch })?.key { return oem }
        }
        return macBase + code
    }

    static func isModifier(macCode c: Int) -> Bool {
        [kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift, kVK_Option, kVK_RightOption, kVK_Control,
         kVK_RightControl, kVK_Function, kVK_CapsLock].contains(c)
    }

    static func mouseName(_ b: Int) -> String {
        switch b {
        case 1: return "Mittlere Maustaste"
        case 2: return "Maus-Seitentaste 1"
        case 3: return "Maus-Seitentaste 2"
        default: return "Maustaste"
        }
    }

    static func name(_ vk: Int) -> String {
        switch vk {
        case 0x08: return "Rücktaste"
        case 0x09: return "Tab"
        case 0x0D: return "Eingabe"
        case 0x13: return "Pause"
        case 0x14: return "Feststelltaste"
        case 0x1B: return "Esc"
        case 0x20: return "Leertaste"
        case 0x21: return "Bild auf"
        case 0x22: return "Bild ab"
        case 0x23: return "Ende"
        case 0x24: return "Pos1"
        case 0x25: return "Pfeil links"
        case 0x26: return "Pfeil oben"
        case 0x27: return "Pfeil rechts"
        case 0x28: return "Pfeil unten"
        case 0x2C: return "Druck"
        case 0x2D: return "Einfg"
        case 0x2E: return "Entf"
        case 0x5B, 0x5C: return "Win"
        case 0x5D: return "Menütaste"
        case 0x6A: return "Num *"
        case 0x6B: return "Num +"
        case 0x6D: return "Num -"
        case 0x6E: return "Num ,"
        case 0x6F: return "Num /"
        case 0x90: return "Num"
        case 0x91: return "Rollen"
        case 0xAD: return "Ton aus"
        case 0xAE: return "Leiser"
        case 0xAF: return "Lauter"
        case 0xB0: return "Nächster Titel"
        case 0xB1: return "Vorheriger Titel"
        case 0xB2: return "Stopp"
        case 0xB3: return "Wiedergabe / Pause"
        default: break
        }
        if (0x60...0x69).contains(vk) { return "Num \(vk - 0x60)" }
        if (0x70...0x87).contains(vk) { return "F\(vk - 0x6F)" }
        if (0x41...0x5A).contains(vk) || (0x30...0x39).contains(vk) { return String(UnicodeScalar(UInt8(vk))) }
        if let c = oemChars[vk] { return String(c).uppercased() }
        if vk >= macBase, let c = character(ofMac: vk - macBase) { return String(c).uppercased() }
        return "Taste \(vk)"
    }

    static let ansiLetter: [Int: Int] = [
        0x41: kVK_ANSI_A, 0x42: kVK_ANSI_B, 0x43: kVK_ANSI_C, 0x44: kVK_ANSI_D, 0x45: kVK_ANSI_E, 0x46: kVK_ANSI_F,
        0x47: kVK_ANSI_G, 0x48: kVK_ANSI_H, 0x49: kVK_ANSI_I, 0x4A: kVK_ANSI_J, 0x4B: kVK_ANSI_K, 0x4C: kVK_ANSI_L,
        0x4D: kVK_ANSI_M, 0x4E: kVK_ANSI_N, 0x4F: kVK_ANSI_O, 0x50: kVK_ANSI_P, 0x51: kVK_ANSI_Q, 0x52: kVK_ANSI_R,
        0x53: kVK_ANSI_S, 0x54: kVK_ANSI_T, 0x55: kVK_ANSI_U, 0x56: kVK_ANSI_V, 0x57: kVK_ANSI_W, 0x58: kVK_ANSI_X,
        0x59: kVK_ANSI_Y, 0x5A: kVK_ANSI_Z, 0x30: kVK_ANSI_0, 0x31: kVK_ANSI_1, 0x32: kVK_ANSI_2, 0x33: kVK_ANSI_3,
        0x34: kVK_ANSI_4, 0x35: kVK_ANSI_5, 0x36: kVK_ANSI_6, 0x37: kVK_ANSI_7, 0x38: kVK_ANSI_8, 0x39: kVK_ANSI_9
    ]
}
