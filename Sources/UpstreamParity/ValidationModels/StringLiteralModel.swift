import SwiftTLA
import SwiftTLAMacros

/// Exercises string serialization through the same complete-graph comparison as corpus models.
@TLAName("StringLiterals") @TLAModel
package struct StringLiteralModel {
    private(set) package var text: FormalString = "plain"

    @TLAName("Escape") @Action mutating func escape() throws {
        try #when(text == "plain")
        text = "quote\" slash\\ newline\n return\r tab\t form\u{c} e\u{301}"
    }

    @TLAName("Reset") @Action mutating func reset() throws {
        try #when(text != "plain")
        text = "plain"
    }

    @TLAName("KnownText") @Invariant var knownText: Bool {
        text == "plain" || text == "quote\" slash\\ newline\n return\r tab\t form\u{c} e\u{301}"
    }
}
