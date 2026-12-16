import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum InvariantInitialStatesModel: Sendable {
    @_FixtureState struct State {
        var value: Int
    }

    enum Action: Hashable, Sendable {
        case idle(process: Int)
        case active(process: Int)
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InvariantInitialStates") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                value: .oneOf(IntRange(0, through: 1)))

            Algorithm("invariantInitialStates", label: "InvariantInitialStates") {
                Each(Set<Int>([1, 2]), scoped: { _, process in
                    let choice = process.localVar(in: Set<Int>([0, 1]))
                    Do(Action.Label.idle) { Assign(choice, to: choice) }
                    Do(Action.Label.active) { Assign(choice, to: choice) }
                })
                let AllowedInitial = Invariant { state.value == 1 && At(Action.Label.active, Expr<Int>(1)) }
                InitialStates(satisfying: AllowedInitial)
            }

        }
    }
}
