import Carbon.HIToolbox
import Foundation

/// What's printed on the keys of this Mac's keyboard.
enum Keyboard {
    static let changed = NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
    /// The letter on a key in the keyboard layout that's chosen in macOS.
    static func name(_ code: UInt16) -> String {
        let us: [UInt16: String] = [
            0: "A", 13: "W", 1: "S", 14: "E", 2: "D", 3: "F", 17: "T", 5: "G", 16: "Y", 4: "H", 32: "U", 38: "J", 40: "K", 31: "O", 37: "L",
            35: "P", 41: ";", 39: "'", 6: "Z", 7: "X",
        ]
        let plain = us[code] ?? ""
        guard let s = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let p = TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData)
        else { return plain }
        let d = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var n = 0
        var c = [UniChar](repeating: 0, count: 4)
        let e = d.withUnsafeBytes {
            UCKeyTranslate(
                $0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &c)
        }
        let t = String(utf16CodeUnits: c, count: n).trimmingCharacters(in: .whitespacesAndNewlines)
        return e == noErr && !t.isEmpty ? t == "ß" ? t : t.uppercased() : plain
    }
}
