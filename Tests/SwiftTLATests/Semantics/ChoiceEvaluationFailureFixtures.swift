import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum CandidateChoiceFailureModel: Sendable {
    @_FixtureState struct State {
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CandidateChoiceFailureModel") { state in
            Do(Action.pick) {
                Choose(0...1) { candidate in
                    Assign(state.result, to: Select(from: Set<Int>([1])) { selected in
                        selected.expr == candidate
                    })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum BoundBodyChoiceFailureModel: Sendable {
    @_FixtureState struct State {
        var source: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BoundBodyChoiceFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                source: .oneOf(IntRange(0, through: 1)))

            Do(Action.pick) {
                Let(state.source) { bound in
                    Assign(state.result, to: Select(from: Set<Int>([1])) { selected in
                        selected.expr == bound.expr
                    })
                }
            }
        }
    }
}
