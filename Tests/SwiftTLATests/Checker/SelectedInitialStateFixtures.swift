import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SelectedInitialStateModel {
    @_FixtureState struct State {
        var value: Int
        var copy: Int
        var neighbor: Int
    }
    enum Action: String, CaseIterable, Sendable { case advance, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SelectedInitialState") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                value: .oneOf(IntRange(0, through: 100_000)),
                copy: .value(State.initial(\.value) + 1),
                neighbor: .oneOf(IntRange(State.initial(\.value), through: State.initial(\.value) + 1)))
            Algorithm("selectedInitialState", label: "SelectedInitialState") {
                Invariant("NeighborWithinCopy") { state.neighbor <= state.copy }
                Do(Action.advance) { state.value += 1 }
            }
        }
    }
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
