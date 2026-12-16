import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum CheckedMultiplicationOverflow {
    @_FixtureState struct State {
        var count: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedMultiplicationOverflow") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                count: .oneOf(Set<Int>([
                    3, 9_223_372_036_854_775_807, -9_223_372_036_854_775_807
                ])))
            Algorithm("algorithm", label: "CheckedMultiplicationOverflow") {
                Do(Action.advance) { Assign(state.count, to: state.count * 2) }
            }
        }
    }
}
