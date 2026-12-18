import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// `copy` and `neighbor` start from the chosen `value`.
@TLAModel(named: "SelectedInitialState")
struct SelectedInitialStateModel {
    private(set) var value: Int
    private(set) var copy: Int
    private(set) var neighbor: Int

    init() {
        value = #anyOf(0...100_000)
        copy = value + 1
        neighbor = #anyOf(value...value + 1)
    }

    @Process("selectedInitialState", label: "SelectedInitialState")
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        value += 1
    }

    @TLAName("NeighborWithinCopy") @Invariant var neighborWithinCopy: Bool { neighbor <= copy }
}

@TLAModel(.fixture)
enum FiniteSetInitialStateModel {
    @_FixtureState struct State { var value: Int }
    enum Action: Hashable, Sendable {}

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope, value: .oneOf(Set<Int>([1, 2, 3])))
            Invariant("TypeOK") { state.value >= 1 && state.value <= 3 }
        }
    }
}
