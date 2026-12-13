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
