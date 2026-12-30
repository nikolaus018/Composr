import Foundation

/// Numbers no song has, put right one by one. A song that was damaged, or written by something else, opens with what's still good in it, and nothing after that has to ask whether a pitch is a pitch.
/// The ranges are wider than anything Composr writes, so its own songs pass unchanged.
extension Double {
    fileprivate func or(_ d: Double, in r: ClosedRange<Double>) -> Double { r.contains(self) ? self : d }
}
extension Int {
    fileprivate func or(_ d: Int, in r: ClosedRange<Int>) -> Int { r.contains(self) ? self : d }
}
extension Dictionary where Value == Double {
    /// What isn't a number a control could have is left out, so the control's own default counts.
    fileprivate var sane: Self { filter { $0.value.isFinite && abs($0.value) < 1e7 } }
}
private let long = 1e6
private let beats = 0.0...1e6
private let either = -1e6...1e6

extension Key { fileprivate var sane: Key { (0..<12).contains(tonic) ? self : Key(mod(tonic, 12), scale) } }
extension Chord {
    fileprivate var sane: Chord {
        var c = self
        if !(0..<12).contains(root) { c.root = mod(root, 12) }
        if let b = bass, !(0..<12).contains(b) { c.bass = mod(b, 12) }
        return c
    }
}
extension Array where Element == ChordEvent {
    fileprivate var sane: Self {
        filter { beats.contains($0.beat) }.map {
            var c = $0
            c.chord = c.chord.sane
            return c
        }
    }
}
extension Array where Element == AutomationPoint {
    fileprivate var sane: Self {
        filter { beats.contains($0.beat) && $0.value.isFinite }.map {
            var p = $0
            p.value = p.value.or(p.value < 0 ? 0 : 1, in: -0.01...1.01)
            p.curve = p.curve.or(0, in: -1.01...1.01)
            return p
        }
    }
}
extension Array where Element == AutomationLane {
    fileprivate var sane: Self {
        compactMap {
            var l = $0
            // "send" of nothing, or no target at all: everything that reads it counts on its parts being there.
            let p = l.target.split(separator: ".", maxSplits: 2)
            guard let kind = p.first, p.count >= (["send": 2, "macro": 2, "inst": 2, "fx": 3][String(kind)] ?? 1) else { return nil }
            l.points = l.points.sane
            return l
        }
    }
}
extension Sound {
    fileprivate mutating func mend() {
        params = params.sane
        macros = macros.filter { (0..<64).contains($0.key) && $0.value.isFinite && abs($0.value) < 1000 }
        guard var s = sampler else { return }
        s.root = s.root.or(60, in: 0...127)
        s.slices = s.slices.filter { (0...long).contains($0) }
        s.zones = s.zones?.map {
            var z = $0
            z.root = z.root.or(60, in: 0...127)
            z.low = z.low.or(0, in: 0...127)
            z.high = z.high.or(127, in: 0...127)
            z.soft = z.soft.or(0, in: 0...127)
            z.loud = z.loud.or(127, in: 0...127)
            z.gain = z.gain.flatMap { (-120...120).contains($0) ? $0 : nil }
            z.tune = z.tune.flatMap { (-10000...10000).contains($0) ? $0 : nil }
            return z
        }
        sampler = s
    }
}
extension NoteStep {
    fileprivate mutating func mend() {
        over = over?.sane
        for i in notes.indices {
            // Blocks can move a pattern up or down before it's heard, so there's room on both sides.
            notes[i].pitch = notes[i].pitch.or(60, in: -127...254)
            notes[i].offset = notes[i].offset.or(0, in: either)
            notes[i].velocity = notes[i].velocity.or(0.8, in: 0...4)
            notes[i].length = notes[i].length.flatMap { (0...long).contains($0) ? $0 : nil }
        }
    }
}
extension Lane {
    fileprivate mutating func mend() {
        for i in steps.indices { steps[i].mend() }
        center = center.or(60, in: 0...127)
        velocity = velocity.or(1, in: 0...10)
        articulation.amount = articulation.amount.or(0.4, in: 0...10)
        tweaks = tweaks.filter { $0.key >= 0 }.mapValues {
            var t = $0
            t.shift = t.shift.or(0, in: either)
            t.length = t.length.flatMap { (0...long).contains($0) ? $0 : nil }
            t.pitch = t.pitch.or(0, in: -127...127)
            t.velocity = t.velocity.flatMap { (0...4).contains($0) ? $0 : nil }
            return t
        }
    }
}
extension AudioClip {
    /// - Returns: false when nothing is left that could be heard.
    fileprivate mutating func mend() -> Bool {
        takes = takes.filter { either.contains($0.offset) }.map {
            var t = $0
            t.gain = t.gain.flatMap { (-120...120).contains($0) ? $0 : nil }
            t.tone = t.tone?.map { $0.or(0, in: -60...60) }
            if let s = t.sung, !(either.contains(s.from) && either.contains(s.to) && s.to >= s.from) { t.sung = nil }
            return t
        }
        guard !takes.isEmpty, (0.001...long).contains(length) else { return false }
        start = start.or(0, in: either)
        tempo = tempo.or(120, in: 5...2000)
        gain = gain.or(0, in: -120...120)
        fadeIn = fadeIn.or(0.005, in: 0...long)
        fadeOut = fadeOut.or(0.01, in: 0...long)
        let there = Set(takes.map(\.id))
        comp = comp.filter { either.contains($0.start) && there.contains($0.take) }.sorted { $0.start < $1.start }
        if comp.isEmpty { comp = [CompSpan(start: 0, take: takes.last!.id)] }
        denoise = denoise.flatMap { (0...1.01).contains($0) ? $0 : nil }
        timing = timing?.filter { either.contains($0.at) && either.contains($0.to) }
        levels = levels?.filter { either.contains($0.from) && either.contains($0.to) && $0.to > $0.from && (-200...200).contains($0.gain) }
            .map {
                var e = $0
                e.soften = e.soften.map { $0.or(6000, in: 20...20000) }
                return e
            }
        tuning.strength = tuning.strength.or(0.8, in: 0...1.01)
        tuning.glide = tuning.glide.or(60, in: 0...10000)
        tuning.vibrato = tuning.vibrato.or(1, in: 0...10)
        tuning.transpose = tuning.transpose.or(0, in: -60...60)
        tuning.formant = tuning.formant.or(0, in: -60...60)
        tuning.edits = tuning.edits.filter {
            either.contains($0.time) && (-200...200).contains($0.pitch) && $0.until.map(either.contains) != false
        }
        if let a = align, !(0...1.01).contains(a.amount) { align!.amount = 1 }
        if let l = harmonies?.only { harmonies!.only = l.filter { either.contains($0.from) && either.contains($0.to) && $0.to > $0.from } }
        if harmonies?.voices.contains(where: {
            !(-60...60).contains($0.steps) || !(-200...200).contains($0.level) || !(-2...2).contains($0.pan)
        }) == true {
            harmonies = nil
        }
        if let r = repair, ![r.isolate, r.room, r.breaths, r.pops, r.sibilance].allSatisfy({ (0...1.01).contains($0) }) { repair = nil }
        return true
    }
}
extension Part {
    fileprivate mutating func mend() {
        for i in lanes.indices { lanes[i].mend() }
        push = push.or(0, in: -10000...10000)
        automation = automation.sane
        controls = controls?.map {
            var c = $0
            c.points = c.points.sane
            return c
        }
        clips = clips.compactMap {
            var c = $0
            return c.mend() ? c : nil
        }
    }
}
extension Track {
    fileprivate mutating func mend() {
        volume = volume.or(0, in: -120...24)
        pan = pan.or(0, in: -1.01...1.01)
        sends = sends.mapValues { $0.or(-60, in: -120...24) }
        color = color.or(0, in: 0...1000)
        input = input.or(0, in: 0...255)
        low = low?.or(0, in: 0...127)
        high = high?.or(127, in: 0...127)
        sound?.mend()
        for i in effects.indices { effects[i].params = effects[i].params.sane }
        for i in (noteEffects ?? []).indices { noteEffects![i].params = noteEffects![i].params.sane }
        for i in (layers ?? []).indices {
            layers![i].sound.mend()
            layers![i].volume = layers![i].volume.or(0, in: -120...24)
            layers![i].low = layers![i].low.or(0, in: 0...127)
            layers![i].high = layers![i].high.or(127, in: 0...127)
            layers![i].transpose = layers![i].transpose.or(0, in: -127...127)
        }
        if let m = midiOut, !(1...16).contains(m.channel) { midiOut!.channel = 1 }
        automation = automation?.sane
    }
}
extension Song {
    mutating func mendNumbers() {
        func only<T>(_ l: inout [T], _ id: (T) -> ID) {
            var seen = Set<ID>()
            l.removeAll { !seen.insert(id($0)).inserted }
        }
        only(&sections) { $0.id }
        only(&rhythms) { $0.id }
        only(&feels) { $0.id }
        only(&files) { $0.id }
        key = key.sane
        keyTrack = keyTrack?.filter { beats.contains($0.beat) }.map { KeyChange(beat: $0.beat, key: $0.key.sane) }
        tempoTrack = tempoTrack?.filter { beats.contains($0.beat) && (5...2000).contains($0.bpm) }.sorted { $0.beat < $1.beat }
        if tempoTrack?.isEmpty == true { tempoTrack = nil }
        meterTrack = meterTrack?.filter {
            beats.contains($0.beat) && (1...64).contains($0.top) && [1, 2, 4, 8, 16, 32, 64].contains($0.bottom)
        }.sorted { $0.beat < $1.beat }
        if meterTrack?.isEmpty == true { meterTrack = nil }
        markers = markers?.filter { beats.contains($0.at) && (0...long).contains($0.length) }
        harmony = harmony?.sane
        end = end.flatMap { beats.contains($0) ? $0 : nil }
        if let t = tuning, !(200...900).contains(t.a4) { tuning = nil }
        if let m = movie, !either.contains(m.offset) { movie!.offset = 0 }
        // The mix ends in one master, and it's the last channel.
        let master = tracks.first { $0.kind == .master } ?? Track(id: Song.masterID, name: "Master", kind: .master)
        if tracks.last?.kind != .master || tracks.filter({ $0.kind == .master }).count != 1 {
            tracks.removeAll { $0.kind == .master || $0.id == master.id }
            tracks.append(master)
        }
        for i in tracks.indices { tracks[i].mend() }
        for i in files.indices {
            files[i].seconds = files[i].seconds.or(0, in: 0...long)
            files[i].channels = files[i].channels.or(1, in: 1...64)
        }
        for i in rhythms.indices {
            rhythms[i].hits = rhythms[i].hits.filter { beats.contains($0.time) }.map {
                var h = $0
                h.velocity = h.velocity.or(0.8, in: 0...4)
                h.chance = h.chance.or(1, in: 0...1.01)
                h.roll = h.roll.or(1, in: 1...64)
                h.length = h.length.flatMap { (0...long).contains($0) ? $0 : nil }
                return h
            }
            // Repeated over a long region, something shorter than this would never come to an end.
            if rhythms[i].length > 0, rhythms[i].length < 0.01 { rhythms[i].length = 4 }
        }
        for i in feels.indices {
            feels[i].tighten = feels[i].tighten.or(1, in: 0...1.01)
            feels[i].grid = feels[i].grid.or(0.25, in: 0.01...64)
            feels[i].swing = feels[i].swing.or(50, in: 0...100)
            feels[i].swingGrid = feels[i].swingGrid.or(0.5, in: 0.01...64)
            feels[i].push = feels[i].push.or(0, in: -10000...10000)
            feels[i].human = feels[i].human.or(0, in: 0...1000)
            feels[i].humanVelocity = feels[i].humanVelocity.or(0, in: 0...10)
            feels[i].groove = feels[i].groove.map { $0.or(0, in: -10000...10000) }
            feels[i].accents = feels[i].accents.map { $0.or(0, in: -100...100) }
        }
        func mend(_ x: inout Section) {
            x.beats = x.beats.flatMap { (0.001...long).contains($0) ? $0 : nil }
            x.color = x.color.or(0, in: 0...1000)
            x.chords = x.chords.sane
            for k in x.parts.keys { x.parts[k]!.mend() }
        }
        for i in sections.indices { mend(&sections[i]) }
        for i in tracks.indices {
            for k in (tracks[i].alternatives ?? []).indices {
                for x in tracks[i].alternatives![k].sections.indices { mend(&tracks[i].alternatives![k].sections[x]) }
                tracks[i].alternatives![k].automation = tracks[i].alternatives![k].automation?.sane
            }
        }
        for i in arrangement.indices {
            arrangement[i].row = arrangement[i].row.flatMap { (0...10000).contains($0) ? $0 : nil }
            arrangement[i].span = arrangement[i].span.flatMap { $0 > 0.001 ? $0 : nil }
            arrangement[i].variation.transpose = arrangement[i].variation.transpose.or(0, in: -127...127)
            arrangement[i].variation.chords = arrangement[i].variation.chords?.sane
            for k in arrangement[i].variation.parts.keys {
                for l in arrangement[i].variation.parts[k]!.added.indices { arrangement[i].variation.parts[k]!.added[l].mend() }
                for l in arrangement[i].variation.parts[k]!.lanes.keys {
                    for n in (arrangement[i].variation.parts[k]!.lanes[l]!.steps ?? []).indices {
                        arrangement[i].variation.parts[k]!.lanes[l]!.steps![n].mend()
                    }
                    arrangement[i].variation.parts[k]!.lanes[l]!.velocity = arrangement[i].variation.parts[k]!.lanes[l]!.velocity.map {
                        $0.or(1, in: 0...10)
                    }
                }
                arrangement[i].variation.parts[k]!.automation = arrangement[i].variation.parts[k]!.automation?.sane
                arrangement[i].variation.parts[k]!.push = arrangement[i].variation.parts[k]!.push.map { $0.or(0, in: -10000...10000) }
                arrangement[i].variation.parts[k]!.clips = arrangement[i].variation.parts[k]!.clips.compactMap {
                    var c = $0
                    return c.mend() ? c : nil
                }
            }
        }
    }
}
