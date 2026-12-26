import Foundation

/// Where Composr keeps things.
public enum Folders {
    private static func at(_ d: FileManager.SearchPathDirectory) -> URL {
        FileManager.default.urls(for: d, in: .userDomainMask)[0].appendingPathComponent("Composr")
    }
    public static var support: URL { at(.applicationSupportDirectory) }
    public static var songs: URL { at(.musicDirectory) }
    public static let songType = "composr"
    public static func isSong(_ u: URL) -> Bool { u.pathExtension.lowercased() == songType }
}
