import ComposrCore
import Foundation

extension Song {
    /// The chain of a lead for a voice behind it: without what widens or adds space, since real voices do that, and with softer S sounds. Three S at once hiss three times as loud.
    static func behind(_ e: [EffectSlot], _ k: VoiceLayer.Kind) -> [EffectSlot] {
        if k == .adLibs, let p = VocalPreset.find("Ad-Libs") { return p.fitted(nil).map { EffectSlot($0.0, $0.1) } }
        var o = e.filter { !["doubler", "chorus", "reverb", "delay", "vocoder"].contains($0.type) && !$0.bypass }
        for i in o.indices {
            o[i].id = newID()
            if o[i].type == "deess" { o[i].params["amount"] = min(1, (o[i].params["amount"] ?? 0.6) + 0.25) }
        }
        return o
    }
    /// A track for a voice on top of the lead, all set up: where it stands, how loud, whose timing it follows. Nothing is sung on it yet.
    /// - Returns: the one that's there already, if there is one.
    @discardableResult public mutating func addLayer(_ k: VoiceLayer.Kind, of lead: ID) -> ID? {
        if let t = layer(k, of: lead) { return t.id }
        guard let l = track(lead), l.kind == .audio else { return nil }
        var v = voice(like: l, named: "\(l.name) \(k.title)")
        v.sings = VoiceLayer(of: lead, kind: k)
        v.effects = Song.behind(l.effects, k)
        v.pan = k.pan
        v.color = l.color
        v.volume = max(-30, (l.automation?.first { $0.target == "volume" }?.value(at: (regions(on: lead).first?.start ?? 0) + 1).map { $0 * 72 - 60 } ?? l.volume) + k.behind)
        if k == .adLibs, let p = VocalPreset.find("Ad-Libs") {
            for (b, x) in [("reverb", p.reverb), ("echo", p.echo)] where track(b) != nil { v.sends[b] = Send.db(x) }
        }
        var s = v.takes ?? takeStyle(of: lead) ?? TakeStyle(AudioClip(name: "", start: 0, length: 1, takes: [], tempo: tempo, stretch: .voice))
        s.stretch = .voice
        s.harmonies = nil
        s.tuning.edits = []
        s.tuning.transpose = 0
        if k != .adLibs {
            // Doubles only sound like one big voice while they agree. A little of their own timing and pitch keeps them people.
            s.align = ComposrCore.Alignment(to: lead, amount: 0.85)
            s.tuning.on = true
            s.tuning.strength = max(0.8, s.tuning.strength)
            s.tuning.glide = max(20, s.tuning.glide)
        } else {
            s.align = nil
        }
        v.takes = s
        let at = (tracks.lastIndex { $0.sings?.of == lead } ?? trackIndex(lead)!) + 1
        tracks.insert(v, at: at)
        return v.id
    }
    /// Writes the melody of a harmony as a guide to sing along to, from what the lead sang there.
    /// - Returns: how many notes it has.
    @discardableResult public mutating func guideHarmony(_ k: VoiceLayer.Kind, of lead: ID, from a: Double, to b: Double, store: AudioStore) -> Int {
        guard k.steps != 0 else { return 0 }
        let m = leadMelody(of: lead, from: a, to: b, store: store)
        guard !m.isEmpty else { return 0 }
        let chords = harmony ?? []
        let new = m.map { n -> GridNote in
            var n = n
            let mid = n.time + (n.length ?? 0.25) / 2
            let c = chords.last { $0.beat <= mid }?.chord ?? chords.first?.chord
            n.pitch = Int(Tuner.harmony(to: Double(n.pitch), steps: k.steps, key: key(at: mid), chord: c))
            return n
        }
        let name = "\(k.title) Guide"
        let g = tracks.first { $0.guide == true && $0.name == name }?.id ?? addGuide(named: name)
        write([], on: g, from: a, to: b)
        write(new, on: g, from: new[0].time, to: new.last!.time + (new.last!.length ?? 0.25))
        // Only the one that's being sung is heard.
        for i in tracks.indices where tracks[i].guide == true { tracks[i].mute = tracks[i].id != g }
        return new.count
    }
}

/// Mixes every voice of a song in one go, from what's really sung: a smaller verse, a bigger hook, real doubles instead of an effect, echoes only where there's room.
public enum ProducerMix {
    public struct Result: Sendable {
        public var song: Song
        /// What was done, and what only singing can add.
        public var said: [String], missing: [String]
    }
    static let hooks = ["hook", "chorus", "refrain", "drop"]
    public static func isHook(_ n: String) -> Bool { hooks.contains { n.lowercased().contains($0) } }

    /// The voices that carry the words. What only comes in over another voice, or sings a word here and there, was set up by somebody for that.
    public static func leads(_ s: Song) -> [Track] {
        let v = s.tracks.filter { $0.kind == .audio && $0.guide != true && !$0.mute && $0.sings == nil && s.isVoice($0) }.map { t in
            (t, s.regions(on: t.id).filter { $0.use.muted != true })
        }.filter { !$0.1.isEmpty }
        func long(_ r: [Song.Placed]) -> Double { r.reduce(0) { $0 + $1.length } }
        guard let main = v.max(by: { long($0.1) < long($1.1) }) else { return [] }
        return v.filter { t, r in
            if t.id == main.0.id { return true }
            let over = r.reduce(0.0) { o, p in o + main.1.reduce(0) { $0 + max(0, min($1.end, p.end) - max($1.start, p.start)) } }
            return long(r) > long(main.1) * 0.35 && over < long(r) * 0.4
        }.map(\.0)
    }
    /// - Parameter p: in decibels. Automation itself is stored from 0 to 1.
    static func set(_ target: String, _ p: [AutomationPoint], on i: Int, in s: inout Song) {
        // What moved an effect that's gone, or a send to a bus that's gone, moves nothing any more.
        let here = s.tracks[i].effects.map { "fx.\($0.id)." } + s.buses.map { "send.\($0.id)" } + ["volume", "pan"]
        var l = (s.tracks[i].automation ?? []).filter { q in q.target != target && here.contains { q.target.hasPrefix($0) } }
        let span = target == "volume" ? 72.0 : 66
        if p.count > 1 {
            l.append(
                AutomationLane(
                    target: target,
                    points: p.map {
                        var q = $0
                        q.value = max(0, min(1, (q.value + 60) / span))
                        return q
                    }))
        }
        s.tracks[i].automation = l.isEmpty ? nil : l
    }
    /// Without what lifts everything together.
    static func bare(_ s: Song) -> Song {
        var s = s
        for k in s.tracks.indices where s.tracks[k].kind == .master {
            s.tracks[k].effects = []
            s.tracks[k].volume = 0
        }
        return s
    }
    /// How many decibels a voice lies over something else while it sings, measured the way `listen` and the released songs are. Nil where it hardly sings.
    static func over(_ v: [[Float]], _ m: [[Float]], from a: Double, to b: Double, in s: Song) -> Double? {
        let map = Compiler.tempoMap(s, Compiler.placements(s, .song))
        let w = 9600
        func power(_ x: [[Float]], _ i: Int) -> Double {
            guard i + w <= x[0].count else { return 0 }
            return x.reduce(0.0) { o, c in o + Double(c[i..<(i + w)].reduce(0) { $0 + $1 * $1 }) }
        }
        let at = Array(stride(from: max(0, Int(map.sample(a))), to: min(v[0].count, Int(map.sample(b))) - w, by: w))
        let mine = at.map { power(v, $0) }
        guard let top = mine.max(), top > 1e-6 else { return nil }
        let on = at.indices.filter { mine[$0] > top * 0.01 }
        let theirs = on.reduce(0.0) { $0 + power(m, at[$1]) }
        guard on.count >= 5, theirs > 1e-6 else { return nil }
        return 10 * log10(on.reduce(0.0) { $0 + mine[$1] } / theirs)
    }
    /// Values that hold through each part and change right before the next begins.
    static func steps(_ v: [(from: Double, to: Double, value: Double)]) -> [AutomationPoint] {
        var o: [AutomationPoint] = []
        for (i, x) in v.enumerated() {
            if i == 0 { o.append(AutomationPoint(0, x.value)) } else { o.append(AutomationPoint(x.from, x.value)) }
            o.append(AutomationPoint(i + 1 < v.count ? v[i + 1].from - 0.05 : x.to, x.value))
        }
        return o
    }
    /// - Parameter go: asked between the steps. False stops it.
    public static func run(_ song: Song, style: VocalPreset, store: AudioStore, go: () -> Bool = { true }) -> Result? {
        var s = song
        let all = leads(s)
        guard !all.isEmpty, s.isTracked else { return nil }
        var said: [String] = []
        var missing: [String] = []
        // Room for the words in whatever fills the same place.
        if let m = loudestBetween(s, store: store), !m.effects.contains(where: { $0.id == "carve-\(m.id)" }), let i = s.trackIndex(m.id) {
            var e = EffectSlot("eq", ["mid2F": 2500, "mid2G": -2.5, "mid2Q": 0.8])
            e.id = "carve-\(m.id)"
            s.tracks[i].effects.append(e)
            said.append("\(m.name): 2.5 dB less around 2.5 kHz, where the words are")
        }
        let beat = Exporter.render(Exporter.backing(s), store: store, tail: 0)
        for lead in all {
            guard go() else { return nil }
            let t = lead.id
            let i = s.trackIndex(t)!
            let regions = s.regions(on: t).filter { $0.use.muted != true }
            let end = regions.last!.end
            // The sound, fitted to how this voice was sung.
            s.apply(style, to: t, tone: VoiceTone.sung(t, in: s, store: store))
            let doubles = s.layers(of: t).filter { [.doubleLeft, .doubleRight].contains($0.sings!.kind) && !s.regions(on: $0.id).isEmpty && !$0.mute }
            if !doubles.isEmpty { s.tracks[i].effects.removeAll { $0.type == "doubler" } }
            // Compressors and drive lift every S. The de-esser comes after them, and is turned up until an S is no louder against the voice than it was sung.
            if let k = s.tracks[i].effects.firstIndex(where: { $0.type == "deess" }),
                let z = s.tracks[i].effects.lastIndex(where: { ["comp", "drive", "exciter", "leveler"].contains($0.type) }), z > k
            {
                let d = s.tracks[i].effects.remove(at: k)
                s.tracks[i].effects.insert(d, at: z)
            }
            if let k = s.tracks[i].effects.firstIndex(where: { $0.type == "deess" }), let was = Hurts.stages(t, in: s, store: store), was.count == 3 {
                var now = was[2].middle
                for a in [0.7, 0.85, 1] where now > was[0].middle + 1 && a > s.tracks[i].effects[k].params["amount"] ?? 0.6 {
                    guard go() else { return nil }
                    s.tracks[i].effects[k].params["amount"] = a
                    now = Hurts.stages(t, in: s, store: store)?[2].middle ?? now
                }
                said.append(String(format: "%@: S sounds %.1f dB against the loud notes, %.1f as they were sung", lead.name, now, was[0].middle))
            }
            var parts = (s.markers ?? []).sorted { $0.at < $1.at }.compactMap { m -> (name: String, from: Double, to: Double)? in
                regions.contains { min($0.end, m.end) - max($0.start, m.at) > 2 } ? (m.name, m.at, m.end) : nil
            }
            if parts.isEmpty { parts = [("Song", 0, end)] }
            // Small verses make a hook big: more room around the voice there.
            if s.track("reverb") != nil, let r = s.tracks[i].sends["reverb"].map(Send.percent), parts.count > 1 {
                set("send.reverb", steps(parts.map { ($0.from, $0.to, Send.db(r * (isHook($0.name) ? 1.2 : 0.7))) }), on: i, in: &s)
            }
            // The last word before a gap rings on. Between words an echo only blurs them.
            if s.track("echo") != nil {
                let base = Send.db(max(1, s.tracks[i].sends["echo"].map(Send.percent) ?? 0) * 0.6)
                let m = s.leadMelody(of: t, from: 0, to: end, store: store)
                var pts = [AutomationPoint(0, base)]
                var last = -8.0
                var n = 0
                for (k, x) in m.enumerated() {
                    let z = x.time + (x.length ?? 0.25)
                    let gap = (k + 1 < m.count ? m[k + 1].time : z + 8) - z
                    guard gap >= 1.5, x.time - last >= 6 else { continue }
                    let a = max(last + 0.2, x.time - 0.05)
                    pts += [AutomationPoint(a, base), AutomationPoint(a + 0.05, Send.db(46)), AutomationPoint(z + 0.1, Send.db(46)), AutomationPoint(z + 0.2, base)]
                    last = z + 0.2
                    n += 1
                }
                set("send.echo", pts, on: i, in: &s)
                if n > 0 { said.append("\(lead.name): an echo on the last word before \(n) gap\(n == 1 ? "" : "s")") }
            }
            // Level, part by part, against the beat that plays there. It comes last: reverb and echoes add to it.
            set("volume", [], on: i, in: &s)
            let stage = s
            let sung = Exporter.render(bare(s), store: store, stem: t, tail: 0)
            let levels = parts.map { p -> (from: Double, to: Double, value: Double)? in
                // Hooks step forward and verses back. 33 released songs lie between -7 and -2, most of them around -4.
                let goal = parts.count == 1 ? -4.0 : isHook(p.name) ? -3.5 : -4.75
                return over(sung, beat, from: p.from, to: p.to, in: stage).map { (p.from, p.to, min(6, max(-24, stage.tracks[i].volume + goal - $0))) }
            }
            let known = levels.compactMap { $0 }
            guard !known.isEmpty else { continue }
            let hook = zip(parts, levels).first { isHook($0.0.name) && $0.1 != nil }?.1?.value ?? known[0].value
            s.tracks[i].volume = hook
            if known.count > 1 { set("volume", steps(known), on: i, in: &s) }
            said.append("\(lead.name): \(style.name), level set for \(known.count == 1 ? "the song" : "\(known.count) parts") against the beat")
            // The real voices behind it.
            let layers = s.layers(of: t).filter { !s.regions(on: $0.id).filter { $0.use.muted != true }.isEmpty && !$0.mute }
            let voice = layers.isEmpty ? [] : Exporter.render(bare(s), store: store, stem: t, tail: 0)
            for l in layers {
                guard go() else { return nil }
                let k = s.trackIndex(l.id)!
                s.tracks[k].effects = Song.behind(s.tracks[i].effects, l.sings!.kind)
                set("volume", [], on: k, in: &s)
                let r = s.regions(on: l.id).filter { $0.use.muted != true }
                let mine = Exporter.render(bare(s), store: store, stem: l.id, tail: 0)
                if let d = over(mine, voice, from: r.first!.start, to: r.last!.end, in: s) {
                    s.tracks[k].volume = min(6, max(-36, s.tracks[k].volume + l.sings!.kind.behind - d))
                }
            }
            if !layers.isEmpty { said.append("\(layers.map(\.name).joined(separator: ", ")): set behind \(lead.name)") }
            let hookParts = parts.filter { isHook($0.name) }
            if !hookParts.isEmpty, doubles.isEmpty {
                missing.append("The hook is one voice. Sing it twice more as Double Left and Double Right, and mix again.")
            } else if !hookParts.isEmpty, !layers.contains(where: { $0.sings!.kind.steps != 0 }) {
                missing.append("A harmony would lift the last hook.")
            }
        }
        return Result(song: s, said: said, missing: missing)
    }
    /// Brings a mix into a song that may have been changed while it was worked out: only what belongs to the mix, and only on tracks that are still there.
    public static func bring(_ m: Song, into s: inout Song) {
        for t in m.tracks {
            guard let i = s.trackIndex(t.id), s.tracks[i] != t else { continue }
            s.tracks[i].effects = t.effects
            s.tracks[i].automation = t.automation
            s.tracks[i].sends = t.sends
            s.tracks[i].volume = t.volume
            s.tracks[i].takes = t.takes
        }
        let tuned = Dictionary(m.sections.flatMap { $0.parts.values.flatMap(\.clips) }.map { ($0.id, $0.tuning) }) { a, _ in a }
        for i in s.sections.indices {
            for k in s.sections[i].parts.keys {
                for c in s.sections[i].parts[k]!.clips.indices {
                    if let u = tuned[s.sections[i].parts[k]!.clips[c].id], u != s.sections[i].parts[k]!.clips[c].tuning { s.sections[i].parts[k]!.clips[c].tuning = u }
                }
            }
        }
    }
    /// Worked out before an assistant's change is carried out, so nothing on screen waits for it.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var waiting: [String: Result] = [:]
    public static func keep(_ r: Result) -> String {
        let k = newID()
        lock.withLock { waiting = [k: r] }
        return k
    }
    public static func kept(_ k: String) -> Result? { lock.withLock { waiting.removeValue(forKey: k) } }

    /// The instrument with the most between 1.5 and 4 kHz.
    static func loudestBetween(_ s: Song, store: AudioStore) -> Track? {
        let can = s.tracks.filter { t in
            t.kind != .drums && t.kind != .bus && t.kind != .master && t.guide != true && !t.mute && !(t.kind == .audio && s.isVoice(t)) && !s.regions(on: t.id).isEmpty
        }
        var best: (Track, Double)?
        for t in can {
            let y = Exporter.render(s, store: store, stem: t.id, tail: 0)
            var (a, b) = (SVF(), SVF())
            a.set(1500, 0.7)
            b.set(4000, 0.7)
            var e = 0.0
            for v in y[0] {
                let q = b.tick(a.tick(v).hp).lp
                e += Double(q * q)
            }
            if e > best?.1 ?? 1e-6 { best = (t, e) }
        }
        return best?.0
    }
}
