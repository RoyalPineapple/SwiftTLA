// Example ID: generated-machine-bounded-model

import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum BoundedCounter {
    struct State { var value: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case advance, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("boundedCounter") {
                Do(Action.advance, when: state.value < 1) {
                    state.value += 1
                    Stop()
                }
            }
        }
    }
}
