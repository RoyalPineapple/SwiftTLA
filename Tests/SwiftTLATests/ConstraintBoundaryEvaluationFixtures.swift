import SwiftTLA
import SwiftTLAMacros

@TLAModel enum BoundaryDivision {
    struct State {
        var x: Int = 0
        var y: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case inc, divide }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
        Do(Action.inc) { Assign(state.x, to: state.x + 1) }
        Do(Action.divide) { Assign(state.y, to: 10 / (3 - state.x)) }
        Constraint(state.x < 3)
    }
}
