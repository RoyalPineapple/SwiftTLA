import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ConstraintReachabilityCounter {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ConstraintReachabilityCounter") { state in
            let counter = Algorithm(label: "Counter") {
                Do(Action.advance) {
                    Assign(state.count, to: state.count + 1)
                    Goto(Action.advance)
                }
                StateConstraint(state.count < 2)
                Reachable("excluded") { state.count == 2 }
            }
            counter
        }
    }
}

@TLAModel
enum ConstraintBoundaryCounter {
    struct Configuration {
        @TLADomain(IntRange(2, through: 3)) let safetyLimit: Int
    }

    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ConstraintBoundaryCounter") { state, config in
            let counter = Algorithm(label: "Counter") {
                Do(Action.advance) {
                    Assign(state.count, to: state.count + 1)
                    Goto(Action.advance)
                }
                StateConstraint(state.count < 2)
            }
            counter
            Invariant("Bounded") { state.count < config.safetyLimit }
        }
    }
}

@TLAModel
enum ConstraintInitialCounter {
    struct State {
        var count: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ConstraintInitialCounter") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                count: .oneOf(IntRange(0, through: 2)))

            let counter = Algorithm(label: "Counter") {
                Do(Action.stay) {
                    Skip()
                    Goto(Action.stay)
                }
                StateConstraint(state.count < 2)
            }
            counter
            Invariant("Bounded") { state.count < 2 }
        }
    }
}
