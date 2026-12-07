import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum BoundChoiceDepletionModel {
    struct State {
        var picked: Int = 0
        var source: Set<Int>
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                source: .value(Set<Int>([1, 2, 3])))

            Do(Action.pick) {
                With(state.source) { selected in
                    Assign(state.picked, to: selected)
                    Assign(state.source, to: state.source.removing(selected))
                }
            }
        }
    }
}
