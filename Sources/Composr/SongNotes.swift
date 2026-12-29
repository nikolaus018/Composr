import ComposrCore
import SwiftUI

/// A page for the song: what's left to do, who sang what, settings to remember. It's saved with the song, and Claude can read it.
struct SongNotes: View {
    @Environment(AppModel.self) private var app
    @State private var text = ""
    @FocusState private var focus: Bool
    var body: some View {
        VStack(spacing: 0) {
            Text("Notes About \u{201C}\(app.song.name)\u{201D}").font(.headline).lineLimit(1).frame(
                maxWidth: .infinity, alignment: .leading
            ).padding(
                .horizontal, Look.edge
            ).padding(.vertical, 14)
            Divider()
            TextEditor(text: $text).font(.body).focused($focus).scrollContentBackground(.hidden).padding(.horizontal, Look.edge - 5)
                .padding(
                    .vertical, 10
                ).overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Ideas, things to do, settings to remember").foregroundStyle(.tertiary).padding(.horizontal, Look.edge)
                            .padding(
                                .vertical, 10
                            ).allowsHitTesting(false)
                    }
                }.background(Color(nsColor: .textBackgroundColor))
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { app.jotting = false }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    keep()
                    app.jotting = false
                }.keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
            }.padding(.horizontal, Look.edge).padding(.vertical, 14)
        }.frame(width: 480, height: 380).onAppear {
            text = app.song.notes
            focus = true
        }
    }
    private func keep() {
        let t = text
        if t != app.song.notes { app.edit(label: "Edit Song Notes") { $0.notes = t } }
    }
}
