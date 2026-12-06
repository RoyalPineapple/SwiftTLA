import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SequentialCounter {
    struct State { var value: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case advance, Terminating }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
        Algorithm("counter") {
            Do(Action.advance, when: state.value < 5) {
                state.value += 1
                Stop()
            }
        }
    }
}
