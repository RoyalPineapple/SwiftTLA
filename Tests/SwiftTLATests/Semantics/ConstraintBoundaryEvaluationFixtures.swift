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

@TLAModel enum DivisionAdmission {
    struct Configuration {
        @TLADomain(Set<Int>([2, 3, 4])) let stateLimit: Int
        let limitActions: Bool
        let guardDivision: Bool
    }

    struct State {
        var x: Int = 0
        var y: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case inc, divide }

    static let spec: TLASpec = #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
        Do(Action.inc) { state.x.set(state.x + 1) }
        Do(Action.divide, when: !config.guardDivision || (state.x != 3 && 10 / (3 - state.x) >= 0)) {
            state.y.set(10 / (3 - state.x))
        }
        Constraint(state.x < config.stateLimit)
        ActionConstraint(on: state.x) { _, after in !config.limitActions || after < 3 }
        Invariant("BeforeZeroDivisor") { state.x < 3 }
    }
}

@TLAModel enum TemporalSafetyAtBoundary {
    struct State { var x: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case inc }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
        let inc = Do(Action.inc) { state.x.set(state.x + 1) }
        WeakFairness(inc)
        Constraint(state.x < 3)
        Temporal("BoundedState", .always(state.x < 3))
        Temporal("BoundedStep", .alwaysStep(on: state.x) { _, after in after < 3 })
    }
}

@TLAModel enum RegisterSensitiveBoundary {
    struct Configuration { let failAtBoundary: Bool }

    struct State {
        var x: Int
        var receipt: Int
    }

    enum Action: String, CaseIterable, Sendable { case advance, divide, observe }

    static let spec: TLASpec = #spec(State.self, actions: Action.self, configuration: Configuration.self) {
        (scope: SpecificationScope, config: Configuration.Fields) in
        let state = State.initially(in: scope, x: .value(0), receipt: .value(0))
        let visits = scope.checkingRegister(as: Int.self, initial: 0)
        Do(Action.advance, when: state.x == 0 && state.receipt == 0) {
            Guard(visits.set(1))
            state.x.set(1)
        }
        Do(Action.divide, when: state.x == 1) {
            Guard(visits.set(visits + 1))
            state.receipt.set(10 / If(config.failAtBoundary, then: visits + scope.checkingLevel - 4, else: 2))
        }
        Do(Action.observe, when: state.x == 0 && state.receipt == 0) {
            state.receipt.set(visits)
        }
        Constraint(state.x == 0)
    }
}

@TLAModel enum BoundaryOverflowPrefix {
    struct State {
        var x: Int = 0
        var note: Int = 0
        var sum: Int = 0
        var limit: Int
    }

    enum Action: String, CaseIterable, Sendable { case advance, overflow }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
        let state = State.initially(in: scope, limit: .value(9_223_372_036_854_775_807))
        Do(Action.advance, when: state.x == 0) { state.x.set(1) }
        Do(Action.overflow) {
            If(state.x == 1) {
                state.note.set(7)
                state.sum.set(state.limit + 1)
                state.note.set(8)
            } else: {
                Skip()
            }
        }
        Constraint(state.x == 0)
    }
}

@TLAModel enum BoundaryProbeBeforeStop {
    struct State { var x: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case probe, step }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
        Do(Action.probe, when: state.x == 0) { state.x.set(1) }
        Do(Action.step, when: state.x == 0) { state.x.set(2) }
        Constraint(state.x != 1)
        Temporal("BoundarySafe", .always(state.x != 1))
        Invariant("NoTwo") { state.x != 2 }
    }
}
