import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BoundaryDivision {
    var x: Int = 0
    var y: Int = 0

    @Action("inc") mutating func inc() { x += 1 }
    @Action("divide") mutating func divide() { y = 10 / (3 - x) }

    @Constraint var admitted: Bool { x < 3 }
}

@TLAModel
struct DivisionAdmission {
    @TLADomain(Set<Int>([2, 3, 4])) let stateLimit: Int
    let limitActions: Bool
    let guardDivision: Bool

    var x: Int = 0
    var y: Int = 0

    @Action("inc") mutating func inc() { x += 1 }

    @Action("divide") mutating func divide() throws {
        try require(!guardDivision || (x != 3 && 10 / (3 - x) >= 0))
        y = 10 / (3 - x)
    }

    @Constraint var admitted: Bool { x < stateLimit }

    @SwiftTLAMacros.ActionConstraint(on: \Self.x)
    func admittedStep(before: Int, after: Int) -> Bool { !limitActions || after < 3 }

    @Invariant("BeforeZeroDivisor") var beforeZeroDivisor: Bool { x < 3 }
}

@TLAModel
struct TemporalSafetyAtBoundary {
    var x: Int = 0

    @Action("inc", fairness: .weak) mutating func inc() { x += 1 }

    @Constraint var admitted: Bool { x < 3 }
    @Temporal("BoundedState") var boundedState: TemporalProperty { .always(x < 3) }
    @Temporal("BoundedStep") var boundedStep: TemporalProperty {
        .alwaysStep(on: x) { before, after in after < 3 }
    }
}

@TLAModel(.fixture) enum RegisterSensitiveBoundary {
    @_FixtureConfiguration struct Configuration { let failAtBoundary: Bool }

    @_FixtureState struct State {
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

@TLAModel
struct BoundaryOverflowPrefix {
    var x: Int = 0
    var note: Int = 0
    var sum: Int = 0
    var limit: Int = 9_223_372_036_854_775_807

    @Action("advance") mutating func advance() throws {
        try require(x == 0)
        x = 1
    }

    @Action("overflow") mutating func overflow() {
        if x == 1 {
            note = 7
            sum = limit + 1
            note = 8
        }
    }

    @Constraint var admitted: Bool { x == 0 }
}

@TLAModel
struct BoundaryProbeBeforeStop {
    var x: Int = 0

    @Action("probe") mutating func probe() throws {
        try require(x == 0)
        x = 1
    }

    @Action("step") mutating func step() throws {
        try require(x == 0)
        x = 2
    }

    @Constraint var admitted: Bool { x != 1 }
    @Temporal("BoundarySafe") var boundarySafe: TemporalProperty { .always(x != 1) }
    @Invariant("NoTwo") var noTwo: Bool { x != 2 }
}
