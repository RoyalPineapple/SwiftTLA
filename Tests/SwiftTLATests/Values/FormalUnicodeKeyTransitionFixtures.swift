import SwiftTLA
import SwiftTLAMacros

/// Strings are Unicode NFC, so a composed "é" and a decomposed "e\u{301}" are one dictionary key.
@TLAModel
struct FormalUnicodeKeyTransition {
    private(set) var values: [String: Int]
    private(set) var updated: Bool = false

    // The two spellings are one member of the set, so the dictionary has one entry, the composed key's 10.
    init() {
        values = Dictionary(uniqueKeysWithValues: Set(["é", "e\u{301}"]).map { key in (key, key == "é" ? 10 : 20) })
    }

    @Action("update") mutating func update() throws {
        try require(!updated)
        values["e\u{301}"] = 21
        updated = true
    }

    @Invariant("ReadsOneKey") var readsOneKey: Bool {
        values["é"]! == (updated ? 21 : 10)
    }
}
