import SwiftTLA
import SwiftTLAMacros

/// One turn flips `chooseFirst`, then branches on the flipped value: the branch reads the write made earlier in the
/// same atomic step.
@TLAModel
struct ConditionalStepProofModel {
    var chooseFirst: Bool = anyOf(Set([false, true]))
    var value: Int = 0

    @Process("algorithm", label: "ConditionalStepProofModel")
    static func run() async throws {
        try await choose()
    }

    mutating func choose() {
        // Ports write the negation as an assignment; `toggle()` has no compiling example in a model.
        // swiftlint:disable:next toggle_bool
        chooseFirst = !chooseFirst
        if chooseFirst {
            value = 1
        } else {
            value = 2
        }
    }

    @Fairness var progress: FairnessRule<Action> { .weak(.next) }
}
