import SwiftTLA
import SwiftTLAMacros

/// A 150 by 150 grid walked right and up: 22,500 states, more than the seen-state table holds
/// before it grows, with every interior state reached along two edges.
@TLAModel
enum SeenStateGrid {
    struct State {
        var x: Int = 0
        var y: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case right, up
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SeenStateGrid") { state in
            Do(Action.right) {
                Guard(state.x < 149)
                Assign(state.x, to: state.x + 1)
            }
            Do(Action.up) {
                Guard(state.y < 149)
                Assign(state.y, to: state.y + 1)
            }
        }
    }
}
