import SwiftTLA
import SwiftTLAMacros

@TLAModel enum ConstrainedFairIncrement {
    struct State { var x: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case inc }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
        let inc = Do(Action.inc) { Assign(state.x, to: state.x + 1) }
        WeakFairness(inc)
        Constraint(state.x <= 2)
        Temporal("negative", .always(state.x < 0))
        Temporal("eventuallyHundred", .eventually(state.x == 100))
    }
}
