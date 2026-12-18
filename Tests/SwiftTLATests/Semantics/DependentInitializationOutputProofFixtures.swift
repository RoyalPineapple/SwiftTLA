import SwiftTLA
import SwiftTLAMacros

/// `choice` starts from a set that depends on the chosen `seed`: only 0 after seed 0, 0 or 1 after seed 1.
@TLAModel
struct DependentInitializationOutputProofModel {
    private(set) var seed: Int
    private(set) var choice: Int

    init() {
        seed = #anyOf(0...1)
        choice = #anyOf(seed == 0 ? Set<Int>([0]) : Set<Int>([0, 1]))
    }

    @Process("proof", label: "DependentInitializationOutputProofModel")
    private static func run() async throws {
        try await finish()
    }

    // The process ends after one turn that changes no variable.
    @Step private func finish() {}
}
