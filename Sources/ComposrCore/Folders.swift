import Foundation

/// Where Composr keeps things. The app was called Composr until Christmas 2026, and what was kept under that name moves along.
public enum Folders {
    private static func at(_ d: FileManager.SearchPathDirectory, _ n: String) -> URL { FileManager.default.urls(for: d, in: .userDomainMask)[0].appendingPathComponent(n) }
    /// The new place, or the old one as long as nothing has moved yet.
    private static func now(_ d: FileManager.SearchPathDirectory) -> URL { let new = at(d, "Composr"), old = at(d, "Composr"), fm = FileManager.default; return !fm.fileExists(atPath: new.path) && fm.fileExists(atPath: old.path) ? old : new }
    public static var support: URL { now(.applicationSupportDirectory) }
    public static var songs: URL { now(.musicDirectory) }
    /// Songs from before keep opening, wherever they are.
    public static let songTypes = ["composr", "composr"]
    public static func isSong(_ u: URL) -> Bool { songTypes.contains(u.pathExtension.lowercased()) }

    /// Moves everything to the new name. Nothing is copied, replaced or deleted: what's in the way stays where it was.
    public static func move() { move(from: at(.applicationSupportDirectory, "Composr"), to: at(.applicationSupportDirectory, "Composr")); let s = at(.musicDirectory, "Composr"); move(from: at(.musicDirectory, "Composr"), to: s); rename(in: s) }
    static func move(from old: URL, to new: URL) {
        let fm = FileManager.default; guard fm.fileExists(atPath: old.path) else { return }; if !fm.fileExists(atPath: new.path) { try? fm.moveItem(at: old, to: new); return }
        for x in (try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil)) ?? [] { let to = new.appendingPathComponent(x.lastPathComponent); if !fm.fileExists(atPath: to.path) { try? fm.moveItem(at: x, to: to) } }
        if ((try? fm.contentsOfDirectory(atPath: old.path)) ?? ["?"]).allSatisfy({ $0 == ".DS_Store" }) { try? fm.removeItem(at: old) }
    }
    static func rename(in f: URL) {
        let fm = FileManager.default; for x in (try? fm.contentsOfDirectory(at: f, includingPropertiesForKeys: nil)) ?? [] where x.pathExtension == "composr" { let to = x.deletingPathExtension().appendingPathExtension("composr"); if !fm.fileExists(atPath: to.path) { try? fm.moveItem(at: x, to: to) } }
    }
}
