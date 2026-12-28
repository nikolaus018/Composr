import Foundation
import Testing

@testable import ComposrAssist

struct ClaudeVersionTests {
    static func note(_ l: String) -> Data { Data("{\"other\": 1, \"additionalModelOptionsCache\": \(l)}".utf8) }
    static let old = note(
        #"[{"value":"cc-update-required-2","label":"Sonnet 5.6 (disabled)","description":"Update to 2.1.354+ to use Sonnet 5.6","disabled":true},{"value":"cc-update-required-1","label":"Opus 5.6 (disabled)","description":"Update to 2.1.354+ to use Opus 5.6","disabled":true}]"#
    )
    @Test func onlyAMissingOpusIsWorthSaying() {
        #expect(ClaudeVersion.missing(Self.old, now: "2.1.331 (Claude Code)") == ClaudeVersion(model: "Opus 5.6", needs: "2.1.354"))
        #expect(ClaudeVersion.missing(Self.old, now: "2.1.358 (Claude Code)") == nil, "updated by hand, and the note is still there")
        #expect(ClaudeVersion.missing(Self.old, now: "2.1.354") == nil)
        #expect(ClaudeVersion.missing(Self.old, now: "2.1.331", family: "Haiku") == nil)
    }
    /// It's somebody else's file. Whatever is in it, nothing goes wrong and nothing is made up.
    @Test func strangeNotesSayNothing() {
        for l in ["[]", "null", "{}", "7", #"["Opus"]"#, #"[{"label":"Opus 6","disabled":true}]"#, #"[{"label":"Opus 6","description":"Soon","disabled":true}]"#, #"[{"label":"Opus 6","description":"Update to 9.9.9+","disabled":false}]"#] {
            #expect(ClaudeVersion.missing(Self.note(l), now: "2.1.331") == nil, "\(l)")
        }
        #expect(ClaudeVersion.missing(Data("not json".utf8), now: "2.1.331") == nil && ClaudeVersion.missing(Self.old, now: "") == nil)
    }
    @Test func versionsCompareAsNumbers() {
        #expect(ClaudeVersion.older("2.1.99", than: "2.1.354") && !ClaudeVersion.older("2.2.0", than: "2.1.354") && !ClaudeVersion.older("2.1.354", than: "2.1.354"))
        #expect(ClaudeVersion.version("Update to 2.1.354+ to use Opus 5.6") == "2.1.354")
    }
}
