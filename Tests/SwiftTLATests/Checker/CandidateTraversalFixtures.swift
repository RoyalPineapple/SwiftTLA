import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum OrderedCandidateChoices {
    struct State {
        var first: Int = 0
        var second: Int = 0
        var previous: Int = -1
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedCandidateChoices") { state in
            Do(Action.pick) {
                With(IntRange(1, through: 2)) { selected in
                    With(IntRange(1, through: 2)) { other in
                        Guard(selected != 2 || other != 1)
                        Assign(state.previous, to: state.first)
                        Assign(state.first, to: selected)
                        Assign(state.second, to: other)
                    }
                }
            }
        }
    }
}
