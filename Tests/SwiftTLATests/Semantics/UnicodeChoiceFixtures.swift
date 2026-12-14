import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum UnicodeChoice {
    struct State {
        var candidates: Set<FormalString>
        var selected: FormalString = ""
    }

    enum Action: String, CaseIterable, Sendable { case pick }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                candidates: .value(Set<FormalString>(["é", "z"])))
            Do(Action.pick) {
                Guard(state.selected == Expr<FormalString>(""))
                state.selected.set(Select(from: state.candidates) { _ in true })
            }
            Invariant("SelectsZ") {
                state.selected == Expr<FormalString>("") || state.selected == Expr<FormalString>("z")
            }
        }
    }
}
