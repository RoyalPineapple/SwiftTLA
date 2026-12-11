import SwiftTLA
import SwiftTLAMacros

/// A public State with initializers: the State macro moves each default into a helper in the defining module.
@TLAModel
public enum PublicStateDefaults {
    public struct State {
        public var count: Int = 1 + 1
        public var open: Bool = !false
    }

    public enum Action: String, CaseIterable, Sendable {
        case grow
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.grow) {
                Assign(state.count, to: state.count + 1)
            }
            Constraint(state.count < 4)
        }
    }
}
