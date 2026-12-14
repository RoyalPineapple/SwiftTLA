import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ReachabilityExportModel {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ReachabilityExport") { state, checkingScope in
            Algorithm("counter", label: "Counter") {
                Do(Action.advance, when: state.value < 2) {
                    Assign(state.value, to: state.value + 1)
                    Goto(Action.advance)
                }
            }
            Reachable("Positive") { state.value > 0 }
            Reachable("BeyondLimit") { state.value > 2 }
            Validation("levelView") { }.viewing(Pair.literal(state.value, checkingScope.checkingLevel))
                .checking(only: [])
                .checkingDeadlock(false)
                .postcondition(checkingScope.checkingDiameter == 3, name: "TraceAccepted")
            Validation("rejectedView") { }.viewing(Pair.literal(state.value, checkingScope.checkingLevel))
                .checking(only: [])
                .checkingDeadlock(false)
                .postcondition(checkingScope.checkingDiameter == 4, name: "TooDeep", expecting: .violated)
        }
    }
}

@TLAModel
enum FailingExportModel {
    struct State {
        var value: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FailingExport") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                value: .oneOf(IntRange(0, through: 1)))

            SwiftTLA.Action("advance") { state.value == 1 && state.value.becomes(2) }
            Invariant("BelowTwo") { state.value < 2 }
            Invariant("BelowThree") { state.value < 3 }
            Eventually("ReachesThree", state.value == 3)
        }
    }
}

@TLAModel
enum CyclicExportModel {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CyclicExport") { state in
            SwiftTLA.Action("advance") { state.value.becomes(1 - state.value) }
            WeakFairnessNext()
            Eventually("ReachesTwo", state.value == 2)
        }
    }
}

struct CollidingExportSnapshot: Hashable, Sendable {
    let value: Int

    func hash(into hasher: inout Hasher) {
        hasher.combine(0)
    }
}
