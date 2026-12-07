import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum OrderedFieldCopyModel {
    struct State {
        var x = 2
        var y = 3
        var z = 4
    }

    enum Action: String, CaseIterable, Sendable { case copy, copyThenReset, resetThenCopy, accumulate, overflow, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (_: State.Fields) in
            let copies = Algorithm {
                Do(Action.copy, in: State.self) { state in
                    state.y = state.x
                    state.x = state.z
                    state.z = state.y
                }
                Do(Action.copyThenReset, in: State.self) { state in
                    state.x = 7
                    state.y = state.x
                    state.x = 0
                }
                Do(Action.resetThenCopy, in: State.self) { state in
                    state.x = 7
                    state.x = 0
                    state.y = state.x
                }
                Do(Action.accumulate, in: State.self) { state in
                    state.y += 3
                    state.x += state.y
                }
                Do(Action.overflow, in: State.self) { state in
                    state.x = 9_223_372_036_854_775_807
                    state.x += state.y
                }
            }
            copies
        }
    }
}
