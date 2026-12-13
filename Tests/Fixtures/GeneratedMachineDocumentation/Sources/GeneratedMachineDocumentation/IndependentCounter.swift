import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum IndependentCounter {
    struct State { var value: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case advance }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
        Do(Action.advance, when: state.value < 5) {
            state.value += 1
        }
    }
}
