import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AuthoredStringModel {
    typealias Text = Swift.String

    @TLADomain(Set<String>(["é"])) let needle: Text

    // The initial label is the decomposed spelling; the guard compares it with the composed one.
    private(set) var label: Text = "e\u{301}"
    private(set) var advanced: Bool = false

    @Action("advance") mutating func advance() throws {
        try require(label == needle && label == "é" && !advanced)
        advanced = true
    }
}

// Use the Equatable witness so the file-local overload still challenges generated expressions
// without interfering with the compiler's synthesized comparisons for these two structs.
private func equalThroughConformance<T: Equatable>(_ lhs: T, _ rhs: T) -> Bool { lhs == rhs }

extension AuthoredStringModel.Configuration: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        equalThroughConformance(lhs.needle, rhs.needle)
    }
}

extension AuthoredStringModel.State: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        equalThroughConformance(lhs.label, rhs.label) && lhs.advanced == rhs.advanced
    }
}
