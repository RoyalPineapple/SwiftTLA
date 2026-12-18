import SwiftTLA
import SwiftTLAMacros

/// Exercises string serialization through the same complete-graph comparison as corpus models.
@TLAModel(named: "StringLiterals")
package struct StringLiteralModel {
    private(set) package var text: FormalString = "plain"

    @TLAName("Escape") @Action mutating func escape() throws {
        try require(text == "plain")
        text = "quote\" slash\\ newline\n return\r tab\t form\u{c} e\u{301}"
    }

    @TLAName("Reset") @Action mutating func reset() throws {
        try require(text != "plain")
        text = "plain"
    }

    @TLAName("KnownText") @Invariant var knownText: Bool {
        text == "plain" || text == "quote\" slash\\ newline\n return\r tab\t form\u{c} e\u{301}"
    }
}
