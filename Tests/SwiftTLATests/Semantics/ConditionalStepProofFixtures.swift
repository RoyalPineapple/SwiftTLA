import SwiftTLA
import SwiftTLAMacros

/// One turn flips `chooseFirst`, then branches on the flipped value: the branch reads the write made earlier in the
/// same atomic step.
@Fair
@TLAModel
struct ConditionalStepProofModel {
    private(set) var chooseFirst: Bool = #anyOf(Set([false, true]))
    private(set) var value: Int = 0

    @Process("algorithm", label: "ConditionalStepProofModel")
    private static func run() async throws {
        try await choose()
    }

    @Step private mutating func choose() {
        // Ports write the negation as an assignment; `toggle()` has no compiling example in a model.
        // swiftlint:disable:next toggle_bool
        chooseFirst = !chooseFirst
        if chooseFirst {
            value = 1
        } else {
            value = 2
        }
    }
}
