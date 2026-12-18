import SwiftTLA
import SwiftTLAMacros

/// Exercises string serialization through the same complete-graph comparison as corpus models.
@TLAModel(named: "StringLiterals")
package struct StringLiteralModel {
    private(set) package var text: FormalString = "plain"

    @Action("Escape") mutating func escape() throws {
        try require(text == "plain")
        text = "quote\" slash\\ newline\n return\r tab\t form\u{c} e\u{301}"
    }

    @Action("Reset") mutating func reset() throws {
        try require(text != "plain")
        text = "plain"
    }

    @Invariant("KnownText") var knownText: Bool {
        text == "plain" || text == "quote\" slash\\ newline\n return\r tab\t form\u{c} e\u{301}"
    }
}
