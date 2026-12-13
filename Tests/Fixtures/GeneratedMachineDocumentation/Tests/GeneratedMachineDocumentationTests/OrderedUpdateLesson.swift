import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum OrderedUpdateLesson {
    struct State {
        var left = 1
        var right = 2
    }

    enum Action: String, CaseIterable, Sendable {
        case copy, swapWithNamedCapture, swapWithInlineCapture, alternatives, priority, refused
    }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
        Do(Action.copy) {
            state.left.set(state.right)
            state.right.set(state.left)
        }
        Do(Action.swapWithNamedCapture) {
            let originalLeft = state.left
            state.left.set(state.right)
            state.right.set(originalLeft)
        }
        Do(Action.swapWithInlineCapture) {
            Let(state.left) { originalLeft in
                state.left.set(state.right)
                state.right.set(originalLeft)
            }
        }
        Do(Action.alternatives) {
            Either {
                When(state.left < state.right) { state.left.set(3) }
                When(state.right > 0) { state.left.set(4) }
            }
        }
        Do(Action.priority) {
            If(state.left < state.right) { state.left.set(3) }
                .ElseIf(state.right > 0) { state.left.set(4) }
        }
        Do(Action.refused) {
            state.left.set(3)
            Guard(state.left < state.right)
        }
    }
}
