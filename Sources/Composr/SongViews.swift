import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI
import UniformTypeIdentifiers

/// One channel strip per track, the full height of the window.
struct MixView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let song = app.song
        let list = song.tracks.filter { $0.kind != .master && app.mixFilter.shows($0, app.track) }
        let buses = song.buses
        let groups = song.groups
        let plan = app.engine.currentPlan()
        VStack(spacing: 0) {
            MixBar().background(Look.desk)
            Divider()
            GeometryReader { g in
                HStack(spacing: 0) {
                    ScrollViewReader { sv in
                        ScrollView(.horizontal) {
                            // Only the channels in view are there at all, so a big song opens as quickly as a small one.
                            LazyHStack(spacing: 0) {
                                ForEach(list) { t in
                                    HStack(spacing: 0) {
                                        strip(t, song, buses, groups, plan)
                                        Divider()
                                    }
                                }
                            }.frame(height: g.size.height)
                        }
                        // The chosen track is in view, wherever it was chosen.
                        .onAppear { if let t = app.trackID { sv.scrollTo(t) } }
                        .onChange(of: app.trackID) {
                            if let t = app.trackID { withAnimation(Look.still ? nil : .default) { sv.scrollTo(t) } }
                        }
                    }
                    if let m = app.song.master {
                        Divider()
                        strip(m, song, buses, groups, plan)
                    }
                }
            }.background(Look.desk)
        }
    }
    private func strip(_ t: Track, _ song: Song, _ buses: [Track], _ groups: [String], _ plan: Plan?) -> some View {
        ChannelStrip(
            track: t, on: t.id == app.trackID,
            buses: t.kind == .master
                ? [] : buses.filter { $0.id != t.id }.map { .init(id: $0.id, name: $0.name, open: song.canSend(t.id, to: $0.id)) },
            room: min(3, buses.count), groups: groups, voice: song.isVoice(t), strip: plan?.strip(t.id), claude: app.usesClaude,
            copied: !app.effectsCopied.isEmpty, balancing: app.balancing
        ).equatable()
    }
}
/// Drawn again only when something on this channel changed. It gets everything it shows handed in and never looks at the song while it draws:
/// one look, and every fader move would redraw every channel.
struct ChannelStrip: View, @MainActor Equatable {
    struct Bus: Equatable, Identifiable { var id: ID, name: String, open: Bool }
    @Environment(AppModel.self) private var app
    @State private var naming = false
    var track: Track, on: Bool
    /// Where it can send to, and whether it may: a bus never feeds itself.
    var buses: [Bus]
    /// How many sends there's room for, the same for every channel.
    var room: Int
    var groups: [String], voice: Bool, strip: Strip?, claude: Bool, copied: Bool, balancing: Bool
    static func == (a: ChannelStrip, b: ChannelStrip) -> Bool {
        a.on == b.on && a.strip === b.strip && a.buses == b.buses && a.room == b.room && a.groups == b.groups && a.voice == b.voice
            && a.claude == b.claude
            && a.copied == b.copied && a.balancing == b.balancing && a.track == b.track
    }
    private var outputs: [Bus] { buses.filter { $0.open || $0.id == track.output } }
    private func automated(_ t: String) -> Bool { track.automation?.contains { $0.target == t && !$0.points.isEmpty } == true }
    var body: some View {
        let tint = track.kind == .master ? Color.secondary : Look.hue(track.color)
        VStack(spacing: 10) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(track.effects) { e in
                        Button {
                            open(e.id)
                        } label: {
                            Text(EffectKind.find(e.type)?.name(of: e, on: track) ?? "").font(.caption).lineLimit(1).frame(maxWidth: .infinity)
                        }.buttonStyle(.bordered).controlSize(.small).opacity(e.bypass ? 0.45 : 1).help(
                            "Open this effect’s controls. Drag it to another place or track"
                        )
                        .onDrag { NSItemProvider(object: "composr-effect:\(e.id)" as NSString) }
                        .onDrop(of: [.plainText], isTargeted: nil) { take($0, before: e.id) }
                        .contextMenu {
                            Button(e.bypass ? "Turn On" : "Bypass") {
                                app.editTrack(track.id, label: "Bypass Effect") { t in
                                    if let i = t.effects.firstIndex(where: { $0.id == e.id }) { t.effects[i].bypass.toggle() }
                                }
                            }
                            Button("Copy Effect") { app.effectsCopied = [e] }
                            Button("Copy All Effects") { app.effectsCopied = track.effects }
                            Button("Paste Effects") { app.pasteEffects(on: track.id, after: e.id) }.disabled(!copied)
                            Divider()
                            let i = track.effects.firstIndex { $0.id == e.id } ?? 0
                            Button("Move Up") {
                                app.edit(label: "Move Effect") { $0.move(effect: e.id, to: track.id, before: track.effects[i - 1].id) }
                            }.disabled(i == 0)
                            Button("Move Down") {
                                app.edit(label: "Move Effect") {
                                    $0.move(
                                        effect: e.id, to: track.id, before: i + 2 < track.effects.count ? track.effects[i + 2].id : nil)
                                }
                            }.disabled(i >= track.effects.count - 1)
                            Divider()
                            Button("Remove", role: .destructive) {
                                app.editTrack(track.id, label: "Remove Effect") { $0.effects.removeAll { $0.id == e.id } }
                            }
                        }
                    }
                    AddEffect(track: track, voice: voice, compact: true) { open($0) }
                }
            }.frame(minHeight: 72, maxHeight: 132)
            if room > 0 {
                // Every bus can be reached; more than three scroll.
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 5) {
                        ForEach(buses) { b in
                            let db = track.sends[b.id] ?? -60
                            HStack(spacing: 5) {
                                Text(b.name).font(.caption2.weight(.regular)).foregroundStyle(.secondary).lineLimit(1).frame(
                                    width: 36, alignment: .leading)
                                Slider(
                                    value: Binding(
                                        get: { Send.percent(db) / 100 },
                                        set: { n in
                                            app.editTrack(track.id, "send" + b.id, label: "Change Send") {
                                                $0.sends[b.id] = n < 0.015 ? nil : Send.db(n * 100)
                                            }
                                        }), in: 0...1
                                ).controlSize(.mini).labelsHidden().resets {
                                    app.editTrack(track.id, "send" + b.id, label: "Change Send") { $0.sends[b.id] = nil }
                                }.accessibilityLabel("Send to \(b.name)").disabled(
                                    track.sends[b.id] == nil && !b.open)
                            }.help(
                                track.sends[b.id] != nil || b.open
                                    ? "Send to \(b.name): \(Send.text(db))\(track.preSends?.contains(b.id) == true ? ", before the fader" : "")"
                                    : "\(b.name) already goes into \(track.name)"
                            ).opacity(track.sends[b.id] == nil && !b.open ? 0.4 : 1).contextMenu {
                                Button("Turn Off") { app.editTrack(track.id) { $0.sends[b.id] = nil } }
                                Toggle(
                                    "Before the Fader",
                                    isOn: Binding(
                                        get: { track.preSends?.contains(b.id) == true }, set: { app.preFader(track.id, b.id, $0) }))
                                Button("Automate…") { app.automate("send.\(b.id)", track.id) }
                            }
                        }
                    }
                }.scrollBounceBehavior(.basedOnSize).frame(height: CGFloat(room) * 19, alignment: .bottom)
            }  // the same height everywhere, so the faders line up
            HStack(spacing: 5) {
                Text(abs(track.pan) < 0.02 ? "Pan" : "\(Int((abs(track.pan) * 100).rounded())) \(track.pan < 0 ? "L" : "R")").font(
                    .caption2
                ).foregroundStyle(
                    .secondary
                ).monospacedDigit().frame(width: 36, alignment: .leading)
                Following(track: track.id, target: "pan", automated: automated("pan")) { n in
                    Slider(
                        value: Binding(
                            get: { n.map { $0 * 2 - 1 } ?? track.pan },
                            set: { v in app.editTrack(track.id, "pan", label: "Change Pan") { $0.pan = abs(v) < 0.04 ? 0 : v } }),
                        in: -1...1,
                        neutralValue: 0
                    ) { Text("Pan") }
                }.controlSize(.mini).labelsHidden().resets {
                    app.editTrack(track.id, "pan", label: "Change Pan") { $0.pan = 0 }
                }
            }.help("Pan").contextMenu {
                Button("Center") { app.editTrack(track.id) { $0.pan = 0 } }
                Button("Automate…") { app.automate("pan", track.id) }
            }
            HStack(spacing: 6) {
                Following(track: track.id, target: "volume", automated: automated("volume")) { n in
                    Fader(db: n.map { $0 * 72 - 60 } ?? track.volume, tint: tint) { v in
                        app.editTrack(track.id, "vol", label: "Change Volume") { $0.volume = v }
                    }
                }.frame(
                    width: 34
                ).contextMenu {
                    Button("Set to 0 dB") { app.editTrack(track.id) { $0.volume = 0 } }
                    Button("Automate…") { app.automate("volume", track.id) }
                }
                FaderScale().frame(width: 18)
                Meter(strip: strip).frame(width: 12)
            }.frame(minHeight: 110, maxHeight: .infinity)
            HStack(spacing: 4) {
                Field(
                    value: track.volume <= -59.5 ? "−∞" : String(format: "%.1f", track.volume).replacingOccurrences(of: "-", with: "−"),
                    width: 46, small: true
                ) { t in
                    guard let v = number(t.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "dB", with: "")), v <= 12
                    else { return false }
                    app.editTrack(track.id, label: "Change Volume") { $0.volume = max(-60, v) }
                    return true
                }.help("Volume in dB. Type a number, or double-click the fader for 0")
                PeakLabel(strip: strip).frame(width: 40)
            }.frame(height: 20)  // a field left to itself can come out higher the first time, and then its fader ends elsewhere than the others
            if track.kind != .master {
                HStack(spacing: 6) {
                    if track.kind == .audio { MonitorToggle(track: track) }
                    LetterToggle(letter: "M", name: "Mute", on: track.mute, tint: .cyan) {
                        app.editTrack(track.id, label: "Mute") { $0.mute.toggle() }
                    }
                    LetterToggle(letter: "S", name: "Solo", on: track.solo, tint: .yellow, about: "Solo. ⌥-click to hear only this track") {
                        NSEvent.modifierFlags.contains(.option) ? app.soloAlone(track.id) : app.solo(track.id)
                    }
                }.frame(height: 22)
            } else {
                MasterMenu().frame(height: 22)
            }
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 8, height: 8)
                if naming {
                    Field(value: track.name, small: true, first: true) { n in
                        naming = false
                        guard !n.isEmpty else { return false }
                        app.editTrack(track.id, label: "Rename Track") { $0.name = n }
                        return true
                    }
                } else {
                    Text(track.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                }
            }.frame(maxWidth: .infinity).contentShape(Rectangle()).onTapGesture(count: 2) { if track.kind != .master { naming = true } }
                .help(track.kind == .master ? "" : "Double-click to rename")
            // Where it goes, once there's more than one place. Changing it here or in the menu is the same.
            if room > 0 {
                Menu(track.output.flatMap { o in buses.first { $0.id == o }?.name } ?? (track.kind == .master ? " " : "Master")) {
                    Button("Master") { app.editTrack(track.id, label: "Change Output") { $0.output = nil } }
                    ForEach(outputs) { b in
                        Button(b.name) { app.editTrack(track.id, label: "Change Output") { $0.output = b.id } }
                    }
                }.menuStyle(.borderlessButton).controlSize(.mini).font(.caption2).frame(maxWidth: .infinity).opacity(
                    track.kind == .master ? 0 : 1
                )
                .disabled(track.kind == .master).help("Output: where this channel goes")
            }
            // The same height for every channel, so the faders line up.
            if !groups.isEmpty {
                Text(track.group.map { "Group: \($0)" } ?? " ").font(.caption2).foregroundStyle(.secondary).lineLimit(1).help(
                    "Volume, mute and solo move together. Hold ⌥ to move one alone")
            }
        }.padding(.horizontal, 10).padding(.vertical, 12).frame(width: 118).background(
            on ? AnyShapeStyle(.selection.opacity(0.22)) : AnyShapeStyle(.clear)
        ).contentShape(Rectangle()).onDrop(of: [.plainText], isTargeted: nil) { take($0) }
            .simultaneousGesture(TapGesture().onEnded { if app.trackID != track.id { app.trackID = track.id } })
            .contextMenu {
                if track.kind != .master {
                    Button("Rename…") { naming = true }
                    GroupMenu(track: track, groups: groups)
                    if room > 0 {
                        Picker(
                            "Output",
                            selection: Binding(
                                get: { track.output ?? "" }, set: { v in app.editTrack(track.id) { $0.output = v.isEmpty ? nil : v } })
                        ) {
                            Text("Master").tag("")
                            ForEach(outputs) {
                                Text($0.name).tag($0.id)
                            }
                        }
                    }
                    if track.kind != .bus {
                        Button("Move Left") { app.moveTrack(track.id, by: -1) }
                        Button("Move Right") { app.moveTrack(track.id, by: 1) }
                    }
                    Button("Duplicate") { app.duplicateTrack(track.id) }
                    if claude {
                        Button("Ask Claude About This…") {
                            app.trackID = track.id
                            app.assistant.point(at: "\(track.name) in the mix")
                        }
                    }
                }
                Divider()
                Button("Copy All Effects") { app.effectsCopied = track.effects }.disabled(track.effects.isEmpty)
                Button("Paste Effects") { app.pasteEffects(on: track.id) }.disabled(!copied)
                if track.kind != .instrument, track.kind != .drums {
                    Button("Save Channel Preset\u{2026}") { app.saveChannel(track.id) }
                }
                Divider()
                Button("Add Effects Bus") { app.addTrack(.bus) }
                Button("Balance Levels") { app.balance() }.disabled(balancing)
                if track.kind != .master {
                    Divider()
                    Button("Delete Track", role: .destructive) { app.deleteTrack(track.id) }
                }
            }
            .accessibilityElement(children: .contain).accessibilityLabel(track.name)
    }
    /// An effect dropped here moves here. With ⌥ it's a copy.
    private func take(_ l: [NSItemProvider], before: ID? = nil) -> Bool {
        guard let p = l.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        let copy = NSEvent.modifierFlags.contains(.option)
        _ = p.loadObject(ofClass: NSString.self) { x, _ in
            guard let x = x as? String, x.hasPrefix("composr-effect:") else { return }
            let e = String(x.dropFirst(15))
            Task { @MainActor in
                app.edit(label: copy ? "Copy Effect" : "Move Effect") { $0.move(effect: e, to: track.id, before: before, copy: copy) }
            }
        }
        return true
    }
    private func open(_ e: ID? = nil) {
        app.trackID = track.id
        app.effectOpen = e
        app.side = .effects
        app.inspecting = true
    }
}
/// The numbers beside a fader.
struct FaderScale: View {
    var body: some View {
        Canvas { c, s in
            for d in [12.0, 6, 0, -6, -12, -20, -30, -45] {
                let y = (1 - Fader.pos(d)) * (s.height - 24) + 12
                c.draw(
                    Text(d == 0 ? "0" : "\(Int(abs(d)))").font(.caption2.weight(d == 0 ? .bold : .regular)).foregroundStyle(
                        AnyShapeStyle(.secondary)), at: CGPoint(x: s.width / 2, y: y))
            }
        }.accessibilityHidden(true)
    }
}
/// The loudest it has been. Red when it went over; click to start again.
struct PeakLabel: View {
    var strip: Strip?
    var body: some View {
        let d = Peaks.shared.top(strip)
        Button {
            Peaks.shared.reset()
        } label: {
            Text(d < -80 ? "–" : String(format: "%.1f", d).replacingOccurrences(of: "-", with: "−")).font(.caption.monospacedDigit())
                .foregroundStyle(
                    d > -0.05 ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary)
                ).frame(maxWidth: .infinity).padding(.vertical, 2).background(
                    d > -0.05 ? AnyShapeStyle(.red) : AnyShapeStyle(.quinary), in: RoundedRectangle(cornerRadius: 4))
        }.buttonStyle(Plain()).help("Peak level. Click to reset").accessibilityLabel("Peak level").accessibilityValue(
            d < -80 ? "Silent" : String(format: "%.1f decibels", d))
    }
}
struct Fader: View {
    @Environment(\.appearsActive) private var active
    var db: Double, tint: Color, set: (Double) -> Void
    @State private var from: Double?
    /// More travel around unity, where it matters.
    static func pos(_ d: Double) -> Double { pow(max(0, (d + 60) / 72), 1.9) }
    static func db(_ p: Double) -> Double { pow(min(1, max(0, p)), 1 / 1.9) * 72 - 60 }
    var body: some View {
        GeometryReader { g in
            let H = g.size.height - 24
            let y = (1 - Fader.pos(db)) * H
            ZStack(alignment: .top) {
                Capsule().fill(.quaternary).frame(width: 4).padding(.vertical, 12)
                Capsule().fill(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary)).frame(width: 4, height: max(0, H - y)).offset(
                    y: y + 12)
                Rectangle().fill(.tertiary).frame(width: 22, height: 1).offset(y: (1 - Fader.pos(0)) * H + 12)
                RoundedRectangle(cornerRadius: 6).fill(.white).shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5).overlay {
                    Rectangle().fill(.black.opacity(0.35)).frame(width: 16, height: 1.5)
                }.frame(width: 30, height: 24).offset(y: y)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1).onChanged { d in
                        if from == nil { from = Fader.pos(db) }
                        set(Fader.db(from! - d.translation.height / H * (NSEvent.modifierFlags.contains(.shift) ? 0.2 : 1)))
                    }.onEnded { _ in from = nil }
                ).simultaneousGesture(TapGesture(count: 2).onEnded { set(0) })
        }.accessibilityElement().accessibilityLabel("Volume").accessibilityValue(String(format: "%.1f decibels", db))
            .accessibilityAdjustableAction { set(min(12, max(-60, db + ($0 == .increment ? 1 : -1)))) }
    }
}
/// Every version you've saved, what changed, and separate tries that don't touch the main one.
struct VersionsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var picked: String?
    @State private var naming: Naming?
    @State private var deleting: String?
    @State private var name = ""
    enum Naming { case version, alternate, rename }
    var body: some View {
        let h = app.history
        let clean = h.isClean(app.song)
        let names = h.branches.keys.sorted { $0 == "main" || ($1 != "main" && $0 < $1) }
        HStack(spacing: 0) {
            List(selection: $picked) {
                SwiftUI.Section("Versions") {
                    ForEach(h.log) { c in
                        VStack(alignment: .leading, spacing: 2) {
                            // Kept by itself when a song is opened again: there the day says more than the same words every time.
                            let day = c.date.formatted(date: .abbreviated, time: .shortened)
                            let own = c.message == "Where you left off"
                            Text(own ? day : c.message).lineLimit(2)
                            Text(own ? "Where you left off" : day).font(.caption).foregroundStyle(.secondary)
                        }.tag(c.id).padding(.vertical, 2)
                    }
                }
            }.listStyle(.sidebar).scrollContentBackground(.hidden).frame(width: 250)
            Divider()
            VStack(spacing: 0) {
                if let c = picked.flatMap({ h.commits[$0] }), let other = app.compare?.song {
                    let ch = SongDiff.changes(from: app.song, to: other)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(c.message).font(.title2.weight(.semibold)).lineLimit(2)
                        Text(
                            ch.isEmpty
                                ? "The same as your song now." : "\(ch.count) difference\(ch.count == 1 ? "" : "s") from your song now"
                        ).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 12)
                    List(ch) { c in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                // "Playlist" is what the arrangement is called for the AI.
                                Text(c.what == "Playlist" ? "Arrangement" : c.what)
                                Text(
                                    c.kind == .added
                                        ? "Only in this version"
                                        : c.kind == .removed
                                            ? "Not in this version" : c.detail.prefix(1).uppercased() + c.detail.dropFirst()
                                )
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Button("Bring Over") { app.bring(c) }.help("Take just this into your song")
                        }.padding(.vertical, 2)
                    }
                    Divider()
                    HStack {
                        Picker(
                            "Listen To", selection: Binding(get: { app.hearingOther }, set: { if $0 != app.hearingOther { app.flip() } })
                        ) {
                            Text("Now").tag(false)
                            Text("This Version").tag(true)
                        }.pickerStyle(.segmented).fixedSize()
                        Button(app.playing ? "Stop" : "Play", systemImage: app.playing ? "stop.fill" : "play.fill") { app.togglePlay() }
                            .labelStyle(EvenIcon())
                        Spacer()
                        Button("Go Back to This Version") {
                            app.adoptCompared()
                            dismiss()
                        }.disabled(ch.isEmpty)
                    }.padding(.horizontal, 16).padding(.vertical, 14)
                } else {
                    ContentUnavailableView(
                        "Select a Version", systemImage: "clock.arrow.circlepath",
                        description: Text("Hear it, bring some of it over, or go back to it."))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack {
                    Button("Save Version…") {
                        name = ""
                        naming = .version
                    }.disabled(clean)
                    Menu(h.head == "main" ? "Main Song" : h.head) {
                        Picker(
                            "Alternative",
                            selection: Binding(
                                get: { h.head },
                                set: { b in
                                    guard b != h.head else { return }
                                    app.switchTo(branch: b)
                                    picked = nil
                                    app.endCompare()
                                })
                        ) { ForEach(names, id: \.self) { Text($0 == "main" ? "Main Song" : $0).tag($0) } }.pickerStyle(.inline)
                            .labelsHidden()
                        Divider()
                        Button("New Alternative…") {
                            name = ""
                            naming = .alternate
                        }
                        if h.head != "main" {
                            Button("Rename \u{201C}\(h.head)\u{201D}…") {
                                name = h.head
                                naming = .rename
                            }
                            Button("Delete \u{201C}\(h.head)\u{201D}…", role: .destructive) { deleting = h.head }
                        }
                    }.fixedSize().help("Alternatives: separate versions of the same song you can switch between")
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }.padding(.horizontal, 16).padding(.vertical, 14)
            }.background(.bar)
        }
        .onChange(of: picked) {
            if let c = picked.flatMap({ h.commits[$0] }) {
                app.startCompare(c)
                app.flip()
            } else {
                app.endCompare()
            }
        }.onDisappear { if app.compare != nil { app.endCompare() } }.onExitCommand { dismiss() }
        .confirmationDialog(
            "Delete the alternative \u{201C}\(deleting ?? "")\u{201D}?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
        ) {
            Button("Delete", role: .destructive) {
                if let b = deleting {
                    app.delete(branch: b)
                    picked = nil
                }
            }
        } message: {
            Text("You go back to the main song. What the alternative was like stays in the list of versions.")
        }
        .alert(
            naming == .alternate ? "New Alternative" : naming == .rename ? "Rename Alternative" : "Save Version",
            isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })
        ) {
            TextField(naming == .version ? app.defaultVersionName() : "Name", text: $name)
            Button(naming == .alternate ? "Create" : naming == .rename ? "Rename" : "Save") {
                if naming == .rename {
                    app.rename(branch: h.head, to: name)
                } else if naming == .alternate {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { app.branch(n) }
                } else {
                    app.saveVersion(name)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                naming == .rename
                    ? ""
                    : naming == .alternate
                        ? "Your main song stays exactly as it is. You can switch between them at any time."
                        : "Your song is always saved. A version is a point you can come back to.")
        }
    }
}

struct ExportView: View {
    @Environment(AppModel.self) private var app
    enum What: Hashable { case song, section, stems, midi }
    @State private var what = What.song
    @State private var o = ExportOptions()
    @AppStorage("exportLoudness") private var loud = Loudest.asMixed
    @AppStorage("exportArtist") private var artist = ""
    @State private var progress = 0.0
    @State private var busy = false
    @State private var done: (String, URL)?
    @State private var failed: String?
    @State private var cancel = Flag()
    enum Loudest: String, CaseIterable {
        case asMixed = "As Mixed"
        case streaming = "Streaming, −14 LUFS"
        case loud = "Loud, −9 LUFS"
        case quiet = "Quiet, −18 LUFS"
        var target: Double? {
            switch self {
            case .asMixed: nil
            case .streaming: -14
            case .loud: -9
            case .quiet: -18
            }
        }
    }
    final class Flag: @unchecked Sendable { var on = false }
    var body: some View {
        VStack(spacing: 0) {
            Text("Export").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Look.edge).padding(.top, 16)
            Form {
                SwiftUI.Section {
                    Picker("What", selection: $what) {
                        Text("Whole Song").tag(What.song)
                        if let c = chosen { Text(c.name).tag(What.section) }
                        Text("Stems (One File per Track)").tag(What.stems)
                        Text("MIDI File").tag(What.midi)
                    }.onChange(of: what) { done = nil }
                    if what != .midi {
                        Picker("Format", selection: $o.format) {
                            ForEach(AudioFiles.Format.here, id: \.self) { Text($0.title).tag($0) }
                        }
                        Picker("Sample Rate", selection: $o.rate) {
                            Text("44.1 kHz").tag(44100.0)
                            Text("48 kHz").tag(48000.0)
                            if o.format.most > 48000 { Text("96 kHz").tag(96000.0) }
                        }.onChange(of: o.format) { o.rate = min(o.rate, o.format.most) }
                        Picker("Channels", selection: $o.mono) {
                            Text("Stereo").tag(false)
                            Text("Mono").tag(true)
                        }
                    }
                    if what == .stems { Toggle("With Effects", isOn: $o.stemEffects) }
                    if what == .song || what == .section {
                        Picker("Loudness", selection: $loud) { ForEach(Loudest.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    }
                } footer: {
                    if silent {
                        Text(
                            what == .section
                                ? "Nothing plays there yet."
                                : what == .midi
                                    ? "There are no notes or drum hits in the song yet."
                                    : "Nothing plays in the song yet.")
                    } else if what == .stems {
                        Text(
                            o.stemEffects
                                ? "All files start together, without the master effects, so they line up in any other program."
                                : "Only what was played and sung, for somebody else to mix. All files start together.")
                    } else if what == .midi {
                        Text("Every track exactly as it plays.")
                    }
                }
                if what != .midi, o.format != .aiff24 {
                    SwiftUI.Section {
                        TextField("Title", text: $o.tags.title, prompt: Text(app.song.name))
                        TextField("Artist", text: $artist, prompt: Text("Your name"))
                        TextField("Album", text: $o.tags.album, prompt: Text("Optional"))
                        if [.m4a, .flac, .mp3].contains(o.format) { CoverWell() }
                    } footer: {
                        Text("Written into the file, for music apps to show.")
                    }
                }
                if busy || done != nil || failed != nil {
                    SwiftUI.Section {
                        if busy { ProgressView(value: progress) }
                        if let d = done {
                            LabeledContent {
                                HStack {
                                    ShareLink(item: d.1) { Text("Share…") }.help("Send it with AirDrop, Messages or Mail")
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([d.1]) }
                                }
                            } label: {
                                Label(d.0, systemImage: "checkmark.circle.fill").foregroundStyle(.green, .primary)
                            }
                        }
                        if let f = failed { Label(f, systemImage: "exclamationmark.triangle.fill") }
                    }
                }
            }.formStyle(.grouped).scrollDisabled(true)
            HStack {
                Spacer()
                Button(done == nil ? "Cancel" : "Done") { if busy { cancel.on = true } else { app.exporting = false } }.keyboardShortcut(
                    .cancelAction)
                Button("Export…") { go() }.disabled(busy || silent).keyboardShortcut(.defaultAction)
            }.padding([.horizontal, .bottom], Look.edge).padding(.top, 8)
        }.frame(width: 440).fixedSize(horizontal: false, vertical: true)
    }
    /// There'd be nothing to hear in the file.
    private var silent: Bool { !hasSound(in: what) }
    /// The bars that are selected, or that loop.
    private var chosen: (from: Double, to: Double, name: String)? {
        guard
            let r = app.selectedTime.map({ ($0.a, $0.b) }) ?? (app.cycling ? app.cycle.map { ($0.lowerBound, $0.upperBound) } : nil)
        else { return nil }
        let s = app.song
        return (r.0, r.1, "Bars \(Int(s.bar(r.0) + 0.001))–\(max(Int(s.bar(r.0) + 0.001), Int((s.bar(r.1) - 1.01).rounded(.up))))")
    }
    private func hasSound(in w: What) -> Bool {
        let s = app.song
        func plays(_ x: SongSection) -> Bool {
            x.parts.contains { k, p in
                !p.muted && s.track(k)?.mute != true && (w == .midi || !s.isGuide(k))
                    && (w != .midi && !p.clips.isEmpty
                        || p.lanes.contains { l in
                            !l.muted && (l.source != .written || !l.steps.isEmpty && s.rhythm(l.rhythm)?.hits.isEmpty == false)
                        })
            }
        }
        return s.arrangement.contains { $0.muted != true && s.effective($0).map(plays) == true }
    }
    private func go() {
        failed = nil
        done = nil
        let p = NSSavePanel()
        p.canCreateDirectories = true
        let base = what == .section ? "\(app.song.name) \(chosen?.name ?? "")" : app.song.name
        if what != .stems, let ut = UTType(filenameExtension: what == .midi ? "mid" : o.format.ext) { p.allowedContentTypes = [ut] }
        p.nameFieldStringValue = what == .midi ? base + ".mid" : what == .stems ? base + " stems" : base + "." + o.format.ext
        guard p.runModal() == .OK, let u = p.url else { return }
        let part = what == .section ? chosen : nil
        let song = part.map { app.song.excerptForBounce($0.from, $0.to) } ?? app.song
        let st = app.engine.store
        let w = what
        let flag = Flag()
        cancel = flag
        var x = o
        x.loudness = loud.target
        x.tags.artist = artist
        if x.tags.title.isEmpty { x.tags.title = song.name }
        x.tags.cover = app.cover
        busy = true
        progress = 0
        let tick: @Sendable (Double) -> Bool = { v in
            Task { @MainActor in progress = v }
            return !flag.on
        }
        Task {
            let r: Result<(String, URL), Error> = await Task.detached { [x] in
                Result {
                    switch w {
                    case .midi:
                        try MIDIFile.data(song).write(to: u, options: .atomic)
                        return ("Saved.", u)
                    case .stems:
                        let dir = try FileManager.default.url(
                            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: u, create: true)
                        defer { try? FileManager.default.removeItem(at: dir) }
                        let t = dir.appendingPathComponent(u.lastPathComponent)
                        let f = try Exporter.stems(song, store: st, to: t, x, progress: tick)
                        if flag.on { return ("", u) }
                        if FileManager.default.fileExists(atPath: u.path) {
                            _ = try FileManager.default.replaceItemAt(u, withItemAt: t)
                        } else {
                            try FileManager.default.moveItem(at: t, to: u)
                        }
                        return ("Saved \(f.count) stems.", u)
                    default:
                        // Written next to the song's place and moved in when complete, so an older file survives a cancelled export.
                        let dir = try FileManager.default.url(
                            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: u, create: true)
                        defer { try? FileManager.default.removeItem(at: dir) }
                        let t = dir.appendingPathComponent(u.lastPathComponent)
                        let m = try Exporter.export(song, store: st, to: t, x, progress: tick)
                        if flag.on { return ("", u) }
                        if FileManager.default.fileExists(atPath: u.path) {
                            _ = try FileManager.default.replaceItemAt(u, withItemAt: t)
                        } else {
                            try FileManager.default.moveItem(at: t, to: u)
                        }
                        return (signed(String(format: "Saved. %.1f LUFS, true peak %.1f dB.", m.integrated, m.truePeak ?? m.peak)), u)
                    }
                }
            }.value
            busy = false
            Memory.giveBack()
            if flag.on { return }
            switch r {
            case .success(let d): done = d
            case .failure(let e): failed = "Export failed: \(e.localizedDescription)"
            }
        }
    }
}

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Audio", systemImage: "speaker.wave.2") { AudioSettingsView() }
            Tab("Shortcuts", systemImage: "keyboard") { ShortcutSettings() }
            Tab("AI", systemImage: "sparkles") { AssistantSettings() }
        }.frame(width: 540, height: 620)
    }
}
struct AudioSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var devices: [AudioDevice] = []
    @State private var result = ""
    @State private var tested = 0
    var body: some View {
        Form {
            SwiftUI.Section {
                Picker("Output", selection: bind(\.output)) {
                    Text("System Default").tag(String?.none)
                    ForEach(devices.filter { $0.outputs > 0 }) { Text($0.name).tag(String?.some($0.uid)) }
                }
                Picker("Input", selection: bind(\.input)) {
                    Text("System Default").tag(String?.none)
                    ForEach(devices.filter { $0.inputs > 0 }) {
                        Text("\($0.name) (\($0.inputs) channel\($0.inputs == 1 ? "" : "s"))").tag(String?.some($0.uid))
                    }
                }
                Picker("Buffer Size", selection: bind(\.buffer)) {
                    ForEach([32, 64, 128, 256, 512, 1024], id: \.self) { n in
                        Text(String(format: "%d samples, %.1f ms", n, Double(n) / 48)).tag(n)
                    }
                }
                LabeledContent("CPU Load") {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        Text(String(format: "%.0f%%", app.engine.renderer.load.value * 100)).monospacedDigit()
                    }
                }
            } header: {
                Text("Devices")
            } footer: {
                Text("A smaller buffer means less delay when you play. Choose a larger one if you hear crackles.")
            }
            SwiftUI.Section {
                LabeledContent("Recording Delay") {
                    HStack {
                        Slider(value: Binding(get: { app.trim }, set: { app.setTrim($0.rounded()) }), in: -100...100, neutralValue: 0) {
                            Text("Recording Delay")
                        }.labelsHidden().resets { app.setTrim(0) }.frame(width: 170)
                        Text(String(format: "%.1f ms", app.trim)).monospacedDigit().frame(width: 62, alignment: .trailing)
                    }
                }
                LabeledContent("Calibrate") {
                    Button(app.measuring ? "Listening…" : "Measure Delay") {
                        Task {
                            result =
                                await app.measureDelay().map { String(format: "Done. Recordings are now corrected by %.1f ms.", $0) }
                                ?? "Couldn’t hear the clicks clearly. Turn up the speakers and try again somewhere quiet."
                        }
                    }.disabled(app.measuring || app.recording != nil)
                }
                LabeledContent("Input Level") {
                    if app.engine.inputReady {
                        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                            ProgressView(
                                value: Double(min(1, app.engine.inputLevel(app.track?.kind == .audio ? app.track?.input ?? 0 : 0)))
                            ).frame(width: 170)
                        }
                    } else {
                        Button("Test") {
                            AudioEngine.requestMicrophone { ok in
                                Task { @MainActor in
                                    if ok {
                                        app.engine.openInput()
                                        tested += 1
                                    } else {
                                        result = "Microphone access is off. Turn it on in System Settings, under Privacy & Security."
                                    }
                                }
                            }
                        }
                    }
                }.id(tested)
            } header: {
                Text("Recording")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if !result.isEmpty { Text(result).foregroundStyle(.primary) }
                    Text(
                        "Measuring plays a few clicks through your speakers and listens for them. Do it once for each microphone or interface, without headphones."
                    )
                }
            }
            SwiftUI.Section("MIDI") {
                if app.midiDevices.isEmpty {
                    Text("No controllers connected. Plug one in and it works straight away.").foregroundStyle(.secondary)
                } else {
                    ForEach(app.midiDevices, id: \.self) { Label($0, systemImage: "pianokeys") }
                }
                if !app.controllers.isEmpty {
                    ForEach(app.controllers.sorted { $0.key < $1.key }, id: \.key) { c in
                        LabeledContent(
                            "Knob or Button \(c.key)",
                            value: c.value.hasPrefix("macro.") ? "Control \((Int(c.value.dropFirst(6)) ?? 0) + 1)" : c.value.capitalized)
                    }
                    Button("Forget These") {
                        app.controllers = [:]
                        UserDefaults.standard.removeObject(forKey: "controllers")
                    }
                }
                Button("Use a Pad or Button for Play…") { app.learn = "play" }
                Button("Use a Pad or Button for Record…") { app.learn = "record" }
            }
        }.formStyle(.grouped).onAppear { devices = Devices.all() }.onReceive(
            NotificationCenter.default.publisher(for: AppModel.devicesChanged)
        ) { _ in devices = Devices.all() }
    }
    private func bind<T>(_ k: WritableKeyPath<AudioSettings, T>) -> Binding<T> {
        Binding(
            get: { app.audio[keyPath: k] },
            set: {
                var a = app.audio
                a[keyPath: k] = $0
                save(a)
            })
    }
    private func save(_ a: AudioSettings) { app.use(audio: a) }
}
