import ComposrAssist
import ComposrCore
import SwiftUI

/// Every note of the open region as a line of numbers, for exact changes.
struct EventList: View {
    @Environment(AppModel.self) private var app
    struct Row: Identifiable {
        var id: NoteKey, note: GridNote
    }
    var body: some View {
        let bar = app.barHere
        let before = Double(app.barsBefore) * bar + app.leadIn
        let flats = app.keyHere.prefersFlats
        let rows = app.solidNotes.sorted { ($0.time, $0.pitch) < ($1.time, $1.pitch) }.map { Row(id: NoteKey($0), note: $0) }
        Table(
            rows, selection: Binding(get: { app.picked }, set: { v in if v != app.picked { DispatchQueue.main.async { app.picked = v } } })
        ) {
            TableColumn("Bar") { r in
                cell("\(Int((r.note.time + before) / bar + 1e-6) + 1)") { t in
                    guard let v = Int(t), v >= 1 else { return false }
                    let now = Int((r.note.time + before) / bar + 1e-6) + 1
                    return move(r, to: r.note.time + Double(v - now) * bar)
                }
            }.width(min: 44, ideal: 56)
            TableColumn("Beat") { r in
                let b = (r.note.time + before) - ((r.note.time + before) / bar + 1e-6).rounded(.down) * bar
                cell(Notation.short(b + 1)) { t in
                    guard let v = number(t), v >= 1, v < bar + 1 else { return false }
                    return move(r, to: r.note.time + v - 1 - b)
                }
            }.width(min: 56, ideal: 72)
            TableColumn("Note") { r in
                cell(noteName(r.note.pitch, flats: flats)) { t in
                    guard let p = Int(t) ?? Notation.pitch(t), (0...127).contains(p) else { return false }
                    return change(r) { $0.pitch = p }
                }
            }.width(min: 52, ideal: 68)
            TableColumn("Velocity") { r in
                cell("\(Int((r.note.velocity * 127).rounded()))") { t in
                    guard let v = number(t), (1...127).contains(v) else { return false }
                    return change(r) { $0.velocity = v / 127 }
                }
            }.width(min: 56, ideal: 72)
            TableColumn("Length") { r in
                cell(Notation.short(r.note.length ?? 0.25)) { t in
                    guard let v = number(t), v > 0, v <= 512 else { return false }
                    return change(r) { $0.length = min(v, max(0.02, app.sectionLength - $0.time)) }
                }
            }.width(min: 56, ideal: 72)
            TableColumn("Word") { r in
                cell(r.note.lyric ?? "") { t in
                    let w = t.trimmingCharacters(in: .whitespaces)
                    return change(r) { $0.lyric = w.isEmpty ? nil : w }
                }
            }.width(min: 56, ideal: 80)
            TableColumn("Muted") { r in
                Toggle("Muted", isOn: Binding(get: { r.note.muted }, set: { v in _ = change(r) { $0.muted = v } })).labelsHidden()
            }.width(min: 48, ideal: 56)
        }.onDeleteCommand { app.deletePicked() }.overlay {
            if rows.isEmpty {
                ContentUnavailableView("No Notes", systemImage: "list.number", description: Text("Notes of this region are listed here."))
            }
        }.clipShape(RoundedRectangle(cornerRadius: 7))
    }
    private func cell(_ v: String, _ ok: @escaping (String) -> Bool) -> some View { Field(value: v, plain: true, ok: ok).monospacedDigit() }
    private func move(_ r: Row, to t: Double) -> Bool {
        guard t >= -1e-6, t < app.sectionLength - 0.01 else { return false }
        return change(r) {
            $0.time = max(0, t)
            $0.exact = true
        }
    }
    private func change(_ r: Row, _ f: (inout GridNote) -> Void) -> Bool { app.changeListed(r.id, f) }
}
extension AppModel {
    /// One line of the event list, typed over.
    func changeListed(_ id: NoteKey, _ f: (inout GridNote) -> Void) -> Bool {
        var all = solidNotes
        guard let i = all.firstIndex(where: { NoteKey($0) == id }) else { return false }
        f(&all[i])
        asOne("Change Note") { setNotes(all, select: [all[i]]) }
        return true
    }
}
