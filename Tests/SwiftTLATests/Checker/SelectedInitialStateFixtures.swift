import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// `copy` and `neighbor` start from the chosen `value`.
@TLAName("SelectedInitialState") @TLAModel
struct SelectedInitialStateModel {
    private(set) var value: Int
    private(set) var copy: Int
    private(set) var neighbor: Int

    init() {
        value = #anyOf(0...100_000)
        copy = value + 1
        neighbor = #anyOf(value...value + 1)
    }

    @TLAName("selectedInitialState") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        value += 1
    }

    @TLAName("NeighborWithinCopy") @Invariant var neighborWithinCopy: Bool { neighbor <= copy }
}

/// A model with state and no steps: its states are its three starts.
@TLAModel
struct FiniteSetInitialStateModel {
    private(set) var value: Int = #anyOf(Set<Int>([1, 2, 3]))

    @TLAName("TypeOK") @Invariant var typeOK: Bool { value >= 1 && value <= 3 }
}
