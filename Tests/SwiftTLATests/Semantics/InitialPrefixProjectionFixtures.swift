import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// Three places can fail: `quotient`, `remainder` and the selected invariant. Each has its own siblings.
@TLAModel(.fixture)
enum BranchingInitialPrefixModel {
    @_FixtureState struct State {
        var base: Int
        var label: Int
        var quotient: Int
        var branch: Int
        var remainder: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                base: .oneOf(SetExpr<Int>.literal(0, 1, 2)),
                label: .value(7),
                quotient: .value(6 / State.initial(\.base)),
                branch: .oneOf(SetExpr<Int>.literal(0, 1)),
                remainder: .value(10 / (State.initial(\.branch) + State.initial(\.base) - 1)))

            Algorithm("algorithm", label: "BranchingInitialPrefix") {
                Do(Action.stay) { Assign(state.label, to: state.label) }
                let allowed = Invariant { 100 / (state.remainder - 5) > 19 }
                InitialStates(satisfying: allowed)
            }
        }
    }
}
