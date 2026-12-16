import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum DecisiveCounter {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(IntRange(0, through: 3)) package let start: Int
        let unbounded: Bool
    }

    @_FixtureState struct State {
        var value: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case jump
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "DecisiveCounter") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                value: .value(config.start))

            Do(Action.advance, when: config.unbounded || state.value < 2) { Assign(state.value, to: state.value + 1) }
            Do(Action.jump, when: state.value == 0) { Assign(state.value, to: 2) }
            let belowThree = Invariant { state.value < 3 }
            Temporal("nonnegative", .always(state.value >= 0))
            Validation("infinite", label: "Infinite") {
                Bind(config.start, to: 0)
                Bind(config.unbounded, to: true)
            }
                .expect(belowThree, .violated)
            Validation("initialViolation", label: "Initial violation") {
                Bind(config.start, to: 3)
                Bind(config.unbounded, to: true)
            }
                .expect(belowThree, .violated)
            Validation("deadlock", label: "Deadlock") {
                Bind(config.start, to: 0)
                Bind(config.unbounded, to: false)
            }
                .expectDeadlock(.violated)
            Validation("exhaustive", label: "Exhaustive") {
                Bind(config.start, to: 0)
                Bind(config.unbounded, to: false)
            }
                .checkingDeadlock(false)
        }
    }
}

@TLAModel(.fixture)
enum DecisiveConstraintCounter {
    @_FixtureState struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DecisiveConstraintCounter") { state in
            Algorithm("counter", label: "Counter") {
                Do(Action.advance) {
                    Assign(state.value, to: state.value + 1)
                    Goto(Action.advance)
                }
                StateConstraint(state.value < 2)
            }
            let belowTwo = Invariant { state.value < 2 }
            Validation("boundary", label: "Boundary") {}.expect(belowTwo, .violated)
        }
    }
}
