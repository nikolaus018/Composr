import Testing

@testable import ComposrCore

@Suite struct LyricsTests {
    @Test func countsSyllables() {
        for (l, n) in [
            ("I walk alone at night", 6), ("moved away", 3), ("you made it", 3), ("the table", 3), ("wanted roses", 4),
            ("Ich liebe dich", 4), ("Straße bei Nacht", 4), ("[Chorus]", 0), ("", 0), ("change my time", 3), ("over and over", 5),
        ] { #expect(Lyrics.syllables(l) == n, "\(l): \(Lyrics.syllables(l))") }
    }
    @Test func hearsRhymes() {
        let r = Lyrics.rhymes([
            "walking through the night", "everything's alright", "I can't sleep", "in too deep", "nothing else", "", "a new night",
        ])
        #expect(r[0] != nil && r[0] == r[1])
        #expect(r[2] != nil && r[2] == r[3] && r[2] != r[0])
        #expect(r[4] == nil && r[6] == nil)
        let g = Lyrics.rhymes(["durch die Nacht", "hab gelacht", "nur ein Haus", "ich will raus"])
        #expect(g[0] == g[1] && g[2] == g[3] && g[0] != g[2] && g[0] != nil)
    }
}
