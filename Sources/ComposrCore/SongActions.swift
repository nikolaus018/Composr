import Foundation

/// Changes that touch many places at once. Shared by the app and by assistants.
extension Song {
    /// A new length. Chords repeat to fill a longer section and are cut from a shorter one.
    public mutating func setBars(_ n: Int, section id: ID) {
        guard let i = sectionIndex(id), n >= 1 else { return }
        let old = length(of: sections[i]), new = Double(n) * barLength
        func fit(_ base: [ChordEvent]) -> [ChordEvent] {
            guard !base.isEmpty else { return base }
            var c = base, k = 1.0
            while k * old < new - 0.01 { c += base.map { ChordEvent(beat: $0.beat + k * old, chord: $0.chord) }; k += 1 }
            return c.filter { $0.beat < new - 0.01 }
        }
        sections[i].bars = n; sections[i].chords = fit(sections[i].chords)
        for u in arrangement.indices where arrangement[u].section == id { if let c = arrangement[u].variation.chords { arrangement[u].variation.chords = fit(c) } }
    }
    /// Moves chords, written notes and the key together. Drums and sliced recordings stay where they are.
    public mutating func transpose(_ n: Int) {
        func lanes(_ l: inout [Lane]) {
            for i in l.indices {
                l[i].center += l[i].source == .written ? 0 : n
                for k in l[i].steps.indices { l[i].steps[k].over = l[i].steps[k].over?.transposed(n); for q in l[i].steps[k].notes.indices { l[i].steps[k].notes[q].pitch += n } }
            }
        }
        let fixed = Set(tracks.filter { $0.kind == .drums || $0.sound?.sampler?.slices.isEmpty == false }.map(\.id))
        key = Key(key.tonic + n, key.scale)
        for i in sections.indices {
            sections[i].chords = sections[i].chords.map { ChordEvent(beat: $0.beat, chord: $0.chord.transposed(n)) }
            for (t, var p) in sections[i].parts where !fixed.contains(t) { lanes(&p.lanes); sections[i].parts[t] = p }
        }
        for i in arrangement.indices {
            arrangement[i].variation.chords = arrangement[i].variation.chords?.map { ChordEvent(beat: $0.beat, chord: $0.chord.transposed(n)) }
            for (t, var p) in arrangement[i].variation.parts where !fixed.contains(t) {
                lanes(&p.added)
                for (l, var q) in p.lanes {
                    if var st = q.steps { for k in st.indices { st[k].over = st[k].over?.transposed(n); for z in st[k].notes.indices { st[k].notes[z].pitch += n } }; q.steps = st }
                    if let c = q.center { q.center = c + n }
                    p.lanes[l] = q
                }
                arrangement[i].variation.parts[t] = p
            }
        }
    }
    /// Takes a track out everywhere, including what listens or sends to it.
    public mutating func remove(track id: ID) {
        guard track(id)?.kind != .master else { return }
        tracks.removeAll { $0.id == id }
        for i in sections.indices { sections[i].parts[id] = nil }
        for i in arrangement.indices { arrangement[i].variation.parts[id] = nil }
        for i in tracks.indices {
            tracks[i].sends[id] = nil; if tracks[i].output == id { tracks[i].output = nil }
            for k in tracks[i].effects.indices where tracks[i].effects[k].sidechain == id { tracks[i].effects[k].sidechain = nil }
        }
    }
}
