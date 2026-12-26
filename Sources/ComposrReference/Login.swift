import Foundation
import Security

/// The musician's own YouTube sign-in, made in a window of its own and kept in the Mac's keychain. It's only ever handed to yt-dlp, and only to fetch a song someone asked for.
/// Just YouTube's cookies are kept, never those of the Google account behind it, and never a password.
public enum Login {
    private static var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword, kSecAttrService: (Bundle.main.bundleIdentifier ?? "win.ringtwo.composr") + ".youtube",
            kSecAttrAccount: "YouTube",
        ]
    }
    /// Tests keep theirs in memory, so they never ask for the keychain.
    private static let inMemory =
        ProcessInfo.processInfo.environment["COMPOSR_HOME"] != nil || ProcessInfo.processInfo.environment["COMPOSR_TESTING"] != nil
    private static let lock = NSLock()
    nonisolated(unsafe) private static var held: String?, looked = false
    static var cookies: String? {
        lock.withLock {
            if looked || inMemory { return held }
            looked = true
            var q = item
            q[kSecReturnData] = true
            var r: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let d = r as? Data { held = String(data: d, encoding: .utf8) }
            return held
        }
    }
    public static var signedIn: Bool { cookies != nil }
    /// - Returns: whether it could be kept.
    @discardableResult public static func keep(_ text: String?) -> Bool {
        let t = text.flatMap { tidy($0) }
        return lock.withLock {
            looked = true
            held = t
            if inMemory { return true }
            guard let t else {
                SecItemDelete(item as CFDictionary)
                return true
            }
            let d = Data(t.utf8)
            if SecItemUpdate(item as CFDictionary, [kSecValueData: d] as CFDictionary) == errSecSuccess { return true }
            var q = item
            q[kSecValueData] = d
            q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemDelete(item as CFDictionary)
            return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
        }
    }
    /// In the format yt-dlp reads. A sign-in shows as one of these names; without it, they're the cookies of a visitor.
    static let proof = ["LOGIN_INFO", "SAPISID", "__Secure-3PAPISID"]
    public static func write(_ c: [HTTPCookie]) -> String? {
        tidy(
            c.map { k in
                [
                    (k.isHTTPOnly ? "#HttpOnly_" : "") + k.domain, k.domain.hasPrefix(".") ? "TRUE" : "FALSE", k.path,
                    k.isSecure ? "TRUE" : "FALSE", String(Int(k.expiresDate?.timeIntervalSince1970 ?? 0)), k.name, k.value,
                ].joined(separator: "\t")
            }.joined(separator: "\n"))
    }
    /// Only YouTube's own lines, and only when they really are a sign-in.
    static func tidy(_ t: String) -> String? {
        let l = t.split(separator: "\n").map(String.init).filter { l in
            let f = l.components(separatedBy: "\t")
            guard f.count == 7 else { return false }
            let d = f[0].replacingOccurrences(of: "#HttpOnly_", with: "").lowercased()
            return d == "youtube.com" || d.hasSuffix(".youtube.com")
        }
        guard l.contains(where: { proof.contains($0.components(separatedBy: "\t")[5]) }) else { return nil }
        return (["# Netscape HTTP Cookie File"] + l).joined(separator: "\n") + "\n"
    }
    /// Browsers yt-dlp can read a login from, if they're on this Mac. Safari keeps its cookies where other apps can't look.
    public static var browsers: [(name: String, id: String)] {
        [
            ("Google Chrome", "chrome"), ("Firefox", "firefox"), ("Brave Browser", "brave"), ("Microsoft Edge", "edge"),
            ("Vivaldi", "vivaldi"),
        ].filter { FileManager.default.fileExists(atPath: "/Applications/\($0.0).app") }
    }
    /// Takes the YouTube login out of a browser. macOS asks for permission first.
    public static func borrow(from browser: String) throws {
        guard let t = try Finder.jar(of: browser).flatMap(tidy) else { throw SignIn.missing }
        guard keep(t) else { throw SignIn.locked }
    }
    public enum SignIn: LocalizedError {
        case missing, locked
        public var errorDescription: String? {
            self == .missing
                ? "You're not signed in to YouTube in that browser. Sign in there first, or use the window here."
                : "The sign-in couldn't be saved in your keychain."
        }
    }
}
