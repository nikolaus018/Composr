import ComposrCore
import Foundation

/// What to line up on the timeline.
public enum PlayScope: Hashable, Sendable {
    case song
    /// One section on its own; `use` applies that use's differences.
    case section(ID, use: ID?)
}
public struct CompileOptions: Sendable {
    public var scope: PlayScope, loop: ClosedRange<Double>?, slot: Int, jump: Double?
    /// Render slow clips now rather than in the background; for exports.
    public var wait: Bool
    /// Only this track, with its effects but without master processing; for stems.
    public var stem: ID?
    /// Somebody is singing or playing along: effects that need more than a few milliseconds to look ahead rest, or everything would come late.
    public var direct = false
    /// How loud everything but these tracks is while somebody records, so they hear themselves over a finished beat.
    public var beat: Float = 1, singing: Set<ID> = []
    public init(
        scope: PlayScope = .song, loop: ClosedRange<Double>? = nil, slot: Int = 0, jump: Double? = nil, wait: Bool = false, stem: ID? = nil
    ) {
        self.scope = scope
        self.loop = loop
        self.slot = slot
        self.jump = jump
        self.wait = wait
        self.stem = stem
    }
}

/// Turns songs into plans. Keeps instruments and effects alive between plans, so edits never interrupt sound.
public final class Compiler: @unchecked Sendable {
    public let store: AudioStore
    private struct Held<T> { var kind: String, node: T }
    private var keyStates: [String: KeyState] = [:]
    private var layerNodes: [String: LayerNode] = [:]
    private var instruments: [String: Held<Instrument>] = [:], strips: [String: Held<Strip>] = [:], effects: [String: Held<Effect>] = [:],
        aligns: [String: Align] = [:]
    public init(store: AudioStore) { self.store = store }

    /// `limit` is how much of the section plays; less than all of it when a block is cut short.
    /// `skip` is how much is left out at its front.
    struct Placement {
        var section: Section, start: Double, transpose: Int, limit = Double.infinity, skip = 0.0
        /// How far notes may ring when the region goes on in the next one, as it does after a split.
        var ring: Double?
        var from: Double { start + skip }
    }
    static func placements(_ song: Song, _ scope: PlayScope) -> [Placement] {
        switch scope {
        case .section(let id, let use):
            if let u = song.arrangement.first(where: { $0.id == use }), let s = song.effective(u) {
                return [Placement(section: s, start: 0, transpose: u.variation.transpose)]
            }
            return song.section(id).map { [Placement(section: $0, start: 0, transpose: 0)] } ?? []
        case .song:
            let all = song.placed.filter { $0.use.muted != true }
            // Only regions of the same content can be halves of one. Asking all of them for each made big songs slow to change.
            let same = song.isTracked ? Dictionary(grouping: all, by: \.use.section) : [:]
            /// Where a region that was split ends as a whole.
            func rings(_ p: Song.Placed) -> Double? {
                guard let l = same[p.use.section], l.count > 1 else { return nil }
                var end = p.end
                while let q = l.first(where: { abs($0.start - end) < 1e-6 && $0.end > end && abs($0.origin - p.origin) < 1e-6 }) {
                    end = q.end
                }
                return end > p.end ? end - p.origin : nil
            }
            return all.flatMap { p -> [Placement] in
                guard var s = song.effective(p.use), p.natural > 0 else { return [] }
                if song.isTracked {
                    // Chords and tempo belong to the song.
                    if song.tempoTrack != nil { s.tempo = song.bpm(at: p.start) }
                    if p.length <= p.natural + 0.001, s.chords.isEmpty, song.harmony != nil {
                        s.chords = Compiler.shifted(song.chords(from: p.origin, to: p.end), -p.use.variation.transpose)
                    }
                }
                let ringing = rings(p)
                // A stretched block plays its pattern again and again, and stops where it ends.
                return stride(from: 0, to: p.end - p.origin - 0.001, by: p.natural).map { k in
                    let at = p.origin + k
                    let left = p.end - at
                    var s = s
                    if song.isTracked, p.length > p.natural + 0.001, s.chords.isEmpty, song.harmony != nil {
                        s.chords = Compiler.shifted(song.chords(from: at, to: at + p.natural), -p.use.variation.transpose)
                    }
                    return Placement(
                        section: s, start: at, transpose: p.use.variation.transpose, limit: left < p.natural - 0.001 ? left : .infinity,
                        skip: max(0, p.start - at), ring: p.length <= p.natural + 0.001 ? ringing : nil)
                }
            }
        }
    }
    private static func shifted(_ c: [ChordEvent], _ n: Int) -> [ChordEvent] {
        n == 0 ? c : c.map { ChordEvent(beat: $0.beat, chord: $0.chord.transposed(n)) }
    }
    public static func tempoMap(_ song: Song, _ scope: PlayScope) -> TempoMap { tempoMap(song, placements(song, scope)) }
    /// The song's tempo, except where a block has its own. When blocks overlap, the one that started first decides.
    static func tempoMap(_ song: Song, _ places: [Placement]) -> TempoMap {
        if song.isTracked {
            guard let t = song.tempoTrack, let first = t.first else { return TempoMap([(0, song.tempo)]) }
            var m: [(Double, Double)] = first.beat > 1e-6 ? [(0, song.tempo)] : []
            for (i, c) in t.enumerated() {
                guard c.glide == true, i + 1 < t.count, t[i + 1].beat > c.beat else {
                    m.append((c.beat, c.bpm))
                    continue
                }
                // An even change, in steps too small to hear.
                let long = t[i + 1].beat - c.beat
                let n = max(1, min(512, Int((long * 8).rounded(.up))))
                for k in 0..<n {
                    m.append((c.beat + long * Double(k) / Double(n), song.bpm(at: c.beat + long * (Double(k) + 0.5) / Double(n))))
                }
            }
            return TempoMap(m)
        }
        guard places.contains(where: { $0.section.tempo != nil }) else { return TempoMap([(0, song.tempo)]) }
        func end(_ p: Placement) -> Double { p.start + min(p.limit, song.length(of: p.section)) }
        return TempoMap(
            Set([0] + places.map(\.from) + places.map(end)).sorted().map { b in
                (b, places.filter { $0.from <= b + 1e-6 && end($0) > b + 1e-6 }.compactMap(\.section.tempo).first ?? song.tempo)
            })
    }
    public static func length(_ song: Song, _ scope: PlayScope) -> Double {
        if case .song = scope { return song.totalBeats }
        return placements(song, scope).last.map { $0.start + song.length(of: $0.section) } ?? 0
    }

    public func compile(_ song: Song, _ o: CompileOptions) -> Plan {
        store.begin()
        let places = Compiler.placements(song, o.scope)
        let tempo = Compiler.tempoMap(song, places)
        let order = Compiler.sorted(song)
        let index = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1.id, $0) })
        let master = order.count - 1
        let buses = song.buses.map(\.id)
        let soloing = song.tracks.contains { $0.solo }
        let prefix = "\(o.slot)/"
        var live = Set<String>()

        // Delay compensation: how late each track's signal is, and how late each bus must wait to be.
        let chains = order.map { t in
            t.effects.map { fx -> (EffectSlot, Effect)? in
                guard !fx.bypass, let k = EffectKind.find(fx.type), !(o.stem != nil && t.kind == .master) else { return nil }
                let key = prefix + t.id + "/" + fx.id
                live.insert(key)
                if effects[key]?.kind != fx.type { effects[key] = Held(kind: fx.type, node: k.make(k)) }
                // What's on the voice itself stays: whoever turned it on wants to hear it.
                if o.direct, !t.monitor, effects[key]!.node.latency > 240 { return nil }
                return (fx, effects[key]!.node)
            }.compactMap { $0 }
        }
        var arrive = [Int](repeating: 0, count: order.count)
        var leave = arrive
        func targets(_ t: Track) -> [(to: Int, gain: Int)] {
            let out = t.output.flatMap { index[$0] }.flatMap { $0 > index[t.id]! ? $0 : nil } ?? master  // two buses into each other would howl
            return [(out, -1)]
                + buses.enumerated().compactMap { k, b in t.sends[b] != nil && b != t.id && index[b]! > index[t.id]! ? (index[b]!, k) : nil
                }
        }
        for (i, t) in order.enumerated() {
            leave[i] = arrive[i] + chains[i].reduce(0) { $0 + $1.1.latency }
            if t.kind != .master { for e in targets(t) { arrive[e.to] = max(arrive[e.to], leave[i]) } }
        }
        // A solo keeps what it's made of and everything it runs through: a soloed bus still hears the tracks inside it.
        var heard = Set(order.filter(\.solo).map(\.id))
        let picked = heard
        for t in order.reversed() { if let o = t.output, heard.contains(o) { heard.insert(t.id) } }
        // What only sends to a soloed bus keeps feeding it, but isn't heard itself.
        let feeding = Set(order.filter { t in !heard.contains(t.id) && t.sends.keys.contains { picked.contains($0) } }.map(\.id))
        for t in order where heard.contains(t.id) { for e in targets(t) { heard.insert(order[e.to].id) } }

        // For one track alone, only it, the buses, and what their effects listen to have anything to do. The others keep their place, so everything stays in time.
        // The same goes for what's muted, when it isn't played live but written to a file.
        var needed = Set(order.map(\.id))
        if o.stem != nil || o.wait {
            let on = order.filter { t in
                t.kind == .bus || t.kind == .master
                    || (o.stem.map { $0 == t.id } ?? (!t.mute && (!soloing || heard.contains(t.id) || feeding.contains(t.id))))
            }
            needed = Set(on.map(\.id))
            var todo = Array(needed)
            while let x = todo.popLast() {
                for s in song.track(x)?.effects.compactMap(\.sidechain) ?? [] where needed.insert(s).inserted { todo.append(s) }
            }
        }
        let offsets = song.tuning?.offsets(tonic: song.key.tonic) ?? []
        // What plays on which track, looked up once instead of once for every track.
        var on: [ID: [Placement]] = [:]
        for p in places { for t in p.section.parts.keys { on[t, default: []].append(p) } }
        var out: [PlanTrack] = []
        for (i, t) in order.enumerated() {
            let idle = !needed.contains(t.id)
            let key = prefix + t.id
            let preset = t.sound.map { Library.preset($0.preset) }
            var ins: Instrument?
            /// The instrument for a sound, the one from last time if it's still the same kind.
            func node(_ s: Sound, _ p: Preset, _ key: String) -> Instrument {
                let kind: String
                if let sm = s.sampler {
                    kind =
                        "sampler:\(sm.file):\(sm.root):\(sm.slices)"
                        + (sm.zones ?? []).map {
                            ":\($0.file) \($0.root) \($0.low) \($0.high) \($0.soft) \($0.loud) \($0.gain ?? 0) \($0.tune ?? 0)"
                        }.joined()
                } else {
                    if case .samples(let ids) = p.engine {
                        kind = "rec:\(ids)"
                    } else {
                        kind =
                            p.isDrums
                            ? "kit:\(p.name)" + (s.pads ?? [:]).sorted { $0.key < $1.key }.map { ":\($0.key)=\($0.value)" }.joined()
                            : p.engineName
                    }
                }
                live.insert(key)
                if instruments[key]?.kind != kind {
                    let node: Instrument
                    if let sm = s.sampler {
                        let quiet = [Float](repeating: 0, count: 64)
                        node = SamplerInstrument(
                            store.data(sm.file) ?? AudioData(l: quiet, r: quiet), root: sm.root, slices: sm.slices,
                            zones: (sm.zones ?? []).compactMap { z in store.data(z.file).map { (z, $0) } })
                    } else if case .drums(let k) = p.engine, let own = s.pads, !own.isEmpty {
                        node = DrumInstrument(k, own: own.compactMapValues { store.hit($0) })
                    } else {
                        node = p.make(wait: o.wait)
                    }
                    instruments[key] = Held(kind: kind, node: node)
                }
                instruments[key]!.node.tune(offsets)
                return instruments[key]!.node
            }
            if !idle, let s = t.sound, let p = preset, t.kind == .instrument || t.kind == .drums { ins = node(s, p, key) }
            live.insert(key + "/strip")
            let sk = buses.joined()
            if strips[key]?.kind != sk { strips[key] = Held(kind: sk, node: Strip(buses: buses)) }
            let strip = strips[key]!.node

            // Some drums of the kit are soloed, so the others rest.
            let only = t.solo && t.kind == .drums && o.stem == nil ? t.soloPads.flatMap { $0.isEmpty ? nil : $0 } : nil
            var notes: [TimedNote] = []
            var regions: [Region] = []
            var wheels: [TimedControl] = []
            var keep: [AnyObject] = []
            var points: [String: [AutoPoint]] = [:]
            var noteFX = t.kind == .instrument ? NoteEffects(t.noteEffects, key: song.key) : nil
            for pl in on[t.id] ?? [] {
                // Each region is in the key the song is in by then.
                let keyed = song.isTracked && o.scope == .song ? song.key(at: pl.start + pl.skip) : song.key
                if song.keyTrack != nil, noteFX != nil { noteFX = NoteEffects(t.noteEffects, key: keyed) }
                guard !idle, let part = pl.section.parts[t.id] else { continue }
                var cx = SectionContext(song: song, section: pl.section, transpose: song.transposes(t.id) ? pl.transpose : 0)
                cx.key = keyed
                var sounding = Resolver.resolve(part, in: cx, rhythms: song.rhythms, feels: song.feels)
                if let noteFX {
                    var feel = song.feel(part.feel)
                    feel?.push += part.push
                    sounding = noteFX.apply(sounding, at: pl.start, length: cx.length, feel: feel, tempo: cx.tempo)
                }
                for n in sounding {
                    guard n.start < pl.limit - 0.001, pl.skip == 0 || n.start >= pl.skip - 0.001, only?.contains(n.pitch) != false else {
                        continue
                    }
                    let a = Int(tempo.sample(max(0, pl.start + n.start)).rounded())
                    let b = Int(tempo.sample(pl.start + min(n.end, pl.ring ?? pl.limit)).rounded())
                    notes.append(
                        TimedNote(
                            start: a, length: max(1, b - a), pitch: Int32(n.pitch), velocity: Float(n.velocity), tied: n.tied,
                            gated: n.gated))
                }
                if !part.muted, let c = part.controls {
                    for l in c {
                        for x in l.steps(from: pl.skip, to: min(pl.limit, song.length(of: pl.section))) {
                            wheels.append(
                                TimedControl(
                                    at: Int(tempo.sample(pl.start + x.beat).rounded()), kind: l.kind == .bend ? 0 : l.kind == .mod ? 1 : 2,
                                    value: Float(l.kind == .bend ? x.value * 2 - 1 : x.value)))
                        }
                    }
                }
                if !part.muted {
                    var feel = song.feel(part.feel)
                    feel?.push += part.push
                    for c in part.clips where !c.takes.isEmpty && c.start < pl.limit - 0.001 && c.start + c.length > pl.skip + 0.001 {
                        let bpm = pl.section.tempo ?? song.tempo
                        var job = AudioStore.Job(
                            clip: c, tempo: bpm, feel: feel, chords: pl.section.chords, key: keyed, startInSection: c.start)
                        job.concert = song.tuning?.shift ?? 0
                        // A tempo change in the middle of it: the recording goes along from there.
                        if c.stretch != .off { job.flow = tempo.flow(from: pl.start + c.start, c.length) }
                        if c.harmonies?.chords == true {
                            job.around = Compiler.chords(around: pl.section, in: song, at: o.scope == .song ? pl.start : nil, pl.transpose)
                        }
                        if song.isTracked {
                            // A groove moves words to the beats of the song, wherever the region lies.
                            let on = pl.start + c.start
                            let phase = on - song.barLines.down(on)
                            job.startInSection = phase
                            job.chords = job.chords.map { ChordEvent(beat: $0.beat + phase - c.start, chord: $0.chord) }
                            if let to = c.align?.to, to != t.id {
                                job.lead = places.filter { $0.start < on + c.length && $0.start + song.length(of: $0.section) > on }
                                    .flatMap { q in
                                        (q.section.parts[to]?.clips ?? []).map {
                                            var l = $0
                                            l.start = q.start + $0.start - on + phase
                                            return l
                                        }
                                    }
                            }
                        } else if let to = c.align?.to, to != t.id {
                            job.lead = (pl.section.parts[to]?.clips ?? []).filter {
                                $0.start < c.start + c.length && $0.start + $0.length > c.start
                            }
                        }
                        let own = store.direct(job)
                        guard let d = own?.data ?? store.ready(job, wait: o.wait) else { continue }
                        let source = own?.source ?? 0
                        let push = c.useFeel ? (feel?.push ?? part.push) : part.push
                        let len =
                            c.stretch == .off
                            ? Int(c.length * 60 / c.tempo * engineRate)
                            : Int((job.flow?.seconds(c.length) ?? c.length * 60 / bpm) * engineRate)
                        let room = pl.limit.isFinite ? Int(tempo.sample(pl.start + pl.limit) - tempo.sample(pl.start + c.start)) : Int.max
                        // The block's front may be cut in the middle of a recording. Then it starts further in, with a short fade against the click.
                        let cut = pl.skip > c.start ? Int(tempo.sample(pl.from) - tempo.sample(pl.start + c.start)) : 0
                        let play = min(len, own == nil ? d.count : max(0, d.count - source), room) - cut
                        guard play > 0 else { continue }
                        // A crossfade is as long as the overlap, also when the song runs at another tempo than the recording was made at.
                        func fade(_ v: Double, _ k: FadeCurve?) -> Int {
                            Int(v * (k == .cross && c.stretch != .off ? c.tempo / bpm : 1) * engineRate)
                        }
                        func code(_ k: FadeCurve?) -> UInt8 {
                            k.flatMap { FadeCurve.allCases.firstIndex(of: $0) }.map { UInt8($0 + 1) } ?? 0
                        }
                        regions.append(
                            Region(
                                start: Int(tempo.sample(pl.start + c.start).rounded()) + cut + Int(push / 1000 * engineRate), length: play,
                                source: source + cut,
                                gain: dbToGainFine(Float(c.gain + (own == nil ? 0 : c.compRegions.first?.take.gain ?? 0))),
                                fadeIn: cut > 0 ? 144 : fade(c.fadeIn, c.fadeInCurve), fadeOut: fade(c.fadeOut, c.fadeOutCurve), l: d.l,
                                r: d.r,
                                count: d.count, inCurve: cut > 0 ? 0 : code(c.fadeInCurve), outCurve: code(c.fadeOutCurve)))
                        keep.append(d)
                    }
                }
                let end = pl.start + min(cx.length, pl.limit)
                for a in part.automation where !a.points.isEmpty {
                    // Each section's curve holds to its own edges, then hands over.
                    let sorted = a.points.sorted { $0.beat < $1.beat }
                    let first =
                        pl.skip == 0 ? sorted[0].value : AutomationLane(target: "", points: sorted).value(at: pl.skip) ?? sorted[0].value
                    let ps = sorted.filter { ($0.beat <= pl.limit || $0.beat == sorted[0].beat) && $0.beat >= pl.skip }
                    func pt(_ b: Double, _ v: Double, _ c: Double, _ h: Bool) -> AutoPoint {
                        AutoPoint(at: tempo.sample(b), value: Float(v), curve: Float(c), hold: h)
                    }
                    points[a.target, default: []] +=
                        [pt(pl.from, first, 0, false)] + ps.map { pt(min(end - 0.001, pl.start + $0.beat), $0.value, $0.curve, $0.hold) }
                        + [pt(end - 0.0005, ps.last?.value ?? first, 0, true)]
                }
            }
            for a in song.isTracked && o.scope == .song ? t.automation ?? [] : [] where !a.points.isEmpty {
                let q = a.points.sorted { $0.beat < $1.beat }
                let still = Compiler.setting(a.target, t, preset)
                for (n, p) in q.enumerated() {
                    guard p.off == true else {
                        points[a.target, default: []].append(
                            AutoPoint(at: tempo.sample(p.beat), value: Float(p.value), curve: Float(p.curve), hold: p.hold))
                        continue
                    }
                    guard let still else { continue }
                    points[a.target, default: []].append(AutoPoint(at: tempo.sample(p.beat), value: still, curve: 0, hold: true))
                    if n + 1 < q.count {
                        points[a.target]!.append(AutoPoint(at: tempo.sample(q[n + 1].beat - 0.0005), value: still, curve: 0, hold: true))
                    }
                }
            }
            // Where a control isn't automated, its own setting counts again. Otherwise an intro's fade would hold for the rest of the song.
            for target in song.isTracked ? [] : points.keys.sorted() {
                guard let still = Compiler.setting(target, t, preset) else { continue }
                let busy = places.filter {
                    $0.section.parts[t.id]?.automation.contains { $0.target == target && !$0.points.isEmpty } == true
                }.map { ($0.from, $0.start + min($0.limit, song.length(of: $0.section))) }.sorted { $0.0 < $1.0 }
                var free = 0.0
                var gaps: [(Double, Double)] = []
                for (x, y) in busy {
                    if x > free + 0.001 { gaps.append((free, x)) }
                    free = max(free, y)
                }
                let last = Compiler.length(song, o.scope)
                if last > free + 0.001 { gaps.append((free, last)) }
                for (x, y) in gaps {
                    points[target]! += [
                        AutoPoint(at: tempo.sample(x), value: still, curve: 0, hold: true),
                        AutoPoint(at: tempo.sample(y - 0.0005), value: still, curve: 0, hold: true),
                    ]
                }
                points[target]!.sort { $0.at < $1.at }
            }
            notes.sort { $0.start < $1.start }
            wheels.sort { $0.at < $1.at }
            regions.sort { $0.start < $1.start }

            // Automation, including macros fanned out to the parameters they move.
            var autos: [AutoLane] = []
            var driven: [ObjectIdentifier: Set<String>] = [:]
            func drive(_ b: ParamBlock, _ id: String, _ ps: [AutoPoint]) {
                guard let k = b.index[id] else { return }
                let spec = b.specs[k]
                let bl = Block(ps)
                keep.append(bl)
                driven[ObjectIdentifier(b), default: []].insert(id)
                autos.append(
                    AutoLane(
                        target: b.target + k, min: spec.min, max: spec.max, log: spec.kind == .log,
                        stepped: !(spec.kind == .log || spec.kind == .linear), points: bl.p, count: ps.count))
            }
            for (target, ps) in points.sorted(by: { $0.key < $1.key }) {
                let parts = target.split(separator: ".", maxSplits: 2).map(String.init)
                switch parts[0] {
                case "volume", "pan", "send": drive(strip.params, target, ps)
                case "inst" where parts.count > 1: if let ins { drive(ins.params, parts.dropFirst().joined(separator: "."), ps) }
                case "fx" where parts.count > 2:
                    if let e = chains[i].first(where: { $0.0.id == parts[1] }) { drive(e.1.params, parts[2], ps) }
                case "macro" where parts.count > 1:
                    guard let ins, let p = preset, let s = t.sound, let m = Int(parts[1]), m < p.macros.count else { break }
                    let def = p.macroDefault(m, s)
                    for tg in p.macros[m].targets {
                        if let sp = p.specs.first(where: { $0.id == tg.param }) {
                            let b = p.base(tg.param, s, sp)
                            drive(
                                ins.params, tg.param,
                                ps.map {
                                    var q = $0
                                    q.value = b + ($0.value - def) * tg.amount
                                    return q
                                })
                        }
                    }
                default: break
                }
            }
            if let ins, let s = t.sound {
                let p = s.sampler != nil ? Presets.sampler : preset!
                ins.params.apply(p.resolve(s), skip: driven[ObjectIdentifier(ins.params)] ?? [])
            }
            // Everything that plays along, each on its own keys.
            var playing = ins
            if let ins, t.kind == .instrument, t.layers?.isEmpty == false || t.low != nil || t.high != nil {
                let all = (t.layers ?? []).map { l -> (node: LayerNode, layer: Layer) in
                    let k = key + "/layer/" + l.id
                    let p = Library.preset(l.sound.preset)
                    let n = node(l.sound, p, k)
                    n.params.apply((l.sound.sampler != nil ? Presets.sampler : p).resolve(l.sound))
                    if layerNodes[k]?.instrument !== n { layerNodes[k] = LayerNode(n) }
                    return (layerNodes[k]!, l)
                }
                playing = InstrumentStack(ins, low: t.low ?? 0, high: t.high ?? 127, layers: all)
            }
            var mix: [String: Float] = ["volume": o.stem != nil && t.kind == .master ? 0 : Float(t.volume), "pan": Float(t.pan)]
            for (b, v) in t.sends { mix["send." + b] = Float(v) }
            strip.params.apply(mix, skip: driven[ObjectIdentifier(strip.params)] ?? [])
            for (slot, fx) in chains[i] {
                fx.params.apply(slot.params.mapValues { Float($0) }, skip: driven[ObjectIdentifier(fx.params)] ?? [])
                fx.ready()
            }

            let edges: [Edge] =
                t.kind == .master
                ? []
                : targets(t).filter { e in
                    !soloing || o.stem != nil || !feeding.contains(t.id) || heard.contains(order[e.to].id) && e.gain >= 0
                }.map { e in
                    let pre = e.gain >= 0 && t.preSends?.contains(order[e.to].id) == true
                    let wait = arrive[e.to] - leave[i]
                    guard wait > 0 else { return Edge(to: e.to, gain: e.gain, align: nil, pre: pre) }
                    let ak = key + "/\(order[e.to].id)/\(e.gain)"
                    live.insert(ak)
                    if aligns[ak]?.n != wait { aligns[ak] = Align(wait) }
                    return Edge(to: e.to, gain: e.gain, align: aligns[ak], pre: pre)
                }
            var audible = !t.mute && (!soloing || heard.contains(t.id) || feeding.contains(t.id) || t.kind == .master)
            if let stem = o.stem { audible = t.id == stem || t.kind == .bus || t.kind == .master }
            let side = chains[i].map { $0.0.sidechain.flatMap { index[$0] }.flatMap { $0 == i ? nil : $0 } ?? -1 }
            if idle { autos = [] }
            var held: KeyEffects?
            if ins != nil, t.kind == .instrument {
                if keyStates[key] == nil { keyStates[key] = KeyState() }
                held = KeyEffects(noteFX, keyStates[key]!)
            }
            out.append(
                PlanTrack(
                    id: t.id, kind: t.kind, instrument: playing, strip: strip, effects: idle ? [] : chains[i].map(\.1),
                    slots: idle ? [] : chains[i].map(\.0.id),
                    side: idle ? [] : side,
                    sidePads: idle ? [] : chains[i].map { Int32($0.0.sidechain != nil ? $0.0.sidechainPad ?? -1 : -1) }, notes: notes,
                    controls: wheels, keys: held,
                    regions: regions, autos: autos, edges: edges,
                    audible: audible, input: t.input, stereoInput: t.stereoInput, monitor: t.monitor && t.kind == .audio,
                    whole: t.panWhole == true,
                    // The melody to sing along to stays as loud as it is.
                    lower: t.kind == .bus || t.kind == .master || t.guide == true || o.singing.contains(t.id) ? 1 : o.beat,
                    away: t.midiOut != nil && ins != nil,
                    rests: t.midiOut != nil && t.midiOut?.along != true && o.scope == .song && !o.wait, keep: keep))
        }
        // Forget nodes no plan of this version uses any more. Plans still playing hold their own references.
        for k in instruments.keys where k.hasPrefix(prefix) && !live.contains(k) { instruments[k] = nil }
        for k in layerNodes.keys where k.hasPrefix(prefix) && !live.contains(k) { layerNodes[k] = nil }
        for k in keyStates.keys where k.hasPrefix(prefix) && !live.contains(k) { keyStates[k] = nil }
        for k in strips.keys where k.hasPrefix(prefix) && !live.contains(k + "/strip") { strips[k] = nil }
        for k in effects.keys where k.hasPrefix(prefix) && !live.contains(k) { effects[k] = nil }
        for k in aligns.keys where k.hasPrefix(prefix) && !live.contains(k) { aligns[k] = nil }
        return Plan(
            tracks: out, tempo: tempo, bars: o.scope == .song ? song.barLines : BarLines(top: song.meterTop, bottom: song.meterBottom),
            lengthBeats: Compiler.length(song, o.scope), loop: o.loop,
            slot: o.slot, jump: o.jump, latency: leave[master], chords: Compiler.chords(song, places, tempo),
            scales: ([KeyChange(beat: 0, key: song.key)] + (o.scope == .song ? song.keyTrack ?? [] : [])).map { k in
                ChordMark(at: tempo.sample(k.beat), notes: Compiler.bits(k.key.scale.steps.map { $0 + k.key.tonic }))
            })
    }

    private static func bits(_ pcs: [Int], _ up: Int = 0) -> UInt16 { pcs.reduce(0) { $0 | 1 << UInt16(mod($1 + up, 12)) } }
    /// The chords as they come in the song. Where nobody wrote any, the key's own first chord.
    static func chords(_ song: Song, _ places: [Placement], _ tempo: TempoMap) -> [ChordMark] {
        if song.isTracked, let h = song.harmony, !h.isEmpty {
            return h.map { ChordMark(at: tempo.sample($0.beat), notes: bits($0.chord.pitchClasses)) }
        }
        let home = ChordMark(
            at: 0,
            notes: bits(
                [0, 2, 4].compactMap {
                    let s = song.key.scale.steps
                    return s.indices.contains($0) ? s[$0] + song.key.tonic : nil
                }))
        let m = places.flatMap { p in
            p.section.chords.filter { $0.beat < p.limit - 0.001 }.sorted { $0.beat < $1.beat }.map {
                ChordMark(at: tempo.sample(max(p.from, p.start + $0.beat)), notes: bits($0.chord.pitchClasses, p.transpose))
            }
        }
        return m.isEmpty ? [home] : m.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
    }
    /// The chords that sound around a recording, counted from the pattern it's in. A voice usually has a pattern of its own without chords, and sings over those of the beat.
    static func chords(around s: Section, in song: Song, at start: Double?, _ transpose: Int) -> [ChordEvent] {
        guard s.chords.isEmpty else { return s.chords }
        guard let from = start ?? song.placed.first(where: { $0.use.section == s.id && $0.use.muted != true })?.origin else { return [] }
        let end = from + song.length(of: s)
        var out: [ChordEvent] = []
        for p in placements(song, .song) where p.start < end && p.section.id != s.id {
            let stop = p.start + min(p.limit, song.length(of: p.section))
            guard stop > from else { continue }
            for c in p.section.chords where p.start + c.beat < stop {
                out.append(ChordEvent(beat: max(p.from, p.start + c.beat) - from, chord: c.chord.transposed(p.transpose - transpose)))
            }
        }
        return out.sorted { $0.beat < $1.beat }
    }

    /// What a control is set to when nothing automates it, from 0 to 1 like automation itself.
    static func setting(_ target: String, _ t: Track, _ preset: Preset?) -> Float? {
        let q = target.split(separator: ".", maxSplits: 2).map(String.init)
        switch q[0] {
        case "volume": return Float((t.volume + 60) / 72)
        case "pan": return Float((t.pan + 1) / 2)
        case "send" where q.count > 1: return Float(((t.sends[q[1]] ?? -60) + 60) / 66)
        case "macro" where q.count > 1:
            guard let p = preset, let s = t.sound, let m = Int(q[1]), m < p.macros.count else { return nil }
            return s.macros[m].map { Float($0) } ?? p.macroDefault(m, s)
        case "inst" where q.count > 1:
            let id = q.dropFirst().joined(separator: ".")
            guard let p = preset, let s = t.sound, let k = p.specs.first(where: { $0.id == id }) else { return nil }
            return k.normalized(p.resolve(s)[id] ?? k.def)
        case "fx" where q.count > 2:
            guard let e = t.effects.first(where: { $0.id == q[1] }), let k = EffectKind.find(e.type)?.specs.first(where: { $0.id == q[2] })
            else { return nil }
            return k.normalized(Float(e.params[q[2]] ?? Double(k.def)))
        default: return nil
        }
    }
    /// Sources first, then buses in feeding order, master last. Tracks that key a compressor come before the track they duck.
    static func sorted(_ song: Song) -> [Track] {
        var out: [Track] = []
        var state: [ID: Int] = [:]
        let rest = song.tracks.filter { $0.kind != .master }
        func visit(_ t: Track) {
            guard state[t.id] == nil else { return }
            state[t.id] = 1
            for k in t.effects.compactMap(\.sidechain) { if let s = rest.first(where: { $0.id == k }) { visit(s) } }
            if t.kind == .bus { for s in rest where s.id != t.id && (s.output == t.id || s.sends[t.id] != nil) { visit(s) } }
            state[t.id] = 2
            out.append(t)
        }
        rest.filter { $0.kind != .bus }.forEach(visit)
        rest.filter { $0.kind == .bus }.forEach(visit)
        return out + [song.master ?? Track(id: Song.masterID, name: "Master", kind: .master)]
    }
}
