import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ViewedHistoryReport {
    var phase = 0
    var history = 0

    @Action("advance") mutating func advance() {
        require(history < 2)
        phase = 1 - phase
        history += 1
    }

    @ActionConstraint(on: \Self.history) func boundsHistory(_ before: Int, _ after: Int) -> Bool { after <= 2 }
    @Invariant("historyBelowTwo") var historyBelowTwo: Bool { history < 2 }
    @Invariant("historyAtZero") var historyAtZero: Bool { history == 0 }
    @Reachable("historyAtOne") var historyAtOne: Bool { history == 1 }
    @Reachable("historyAtTwo") var historyAtTwo: Bool { history == 2 }
    @StateView("phaseKey") var phaseIdentity: Int { phase }
}

extension ViewedHistoryReport {
    static let byPhase = Machine.ValidationScenario.run("byPhase", checking: [.historyBelowTwo], deadlock: nil, view: .phaseKey)
    static let viewedViolation = Machine.ValidationScenario.run("viewedViolation", checking: [.historyAtZero], deadlock: nil, view: .phaseKey)
}

@TLAModel
enum ConstraintReport {
    struct State { var value: Int }
    enum Action: String, CaseIterable, Sendable { case stateExcluded, actionExcluded }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope, value: .oneOf(IntRange(0, through: 1)))
            Do(Action.stateExcluded, when: state.value == 0) { Assign(state.value, to: 2) }
            Do(Action.actionExcluded, when: state.value == 0) { Assign(state.value, to: 3) }
            Constraint(state.value == 0)
            ActionConstraint(on: state.value) { _, after in after != 3 }
        }
    }
}

@TLAModel
struct BrokenMidnightReport {
    var hour: Int = 23
    var minute: Int = 59
    var second: Int = 59

    @Action("tick") mutating func tick() {
        require(minute == 59 && second == 59)
        hour = 23
        minute = 0
        second = 0
    }

    @Invariant("validTime") var validTime: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && (0...59).contains(second)
    }
}

extension BrokenMidnightReport {
    static let midnight = Machine.ValidationScenario.run("midnight", checking: [.validTime], deadlock: nil,
        expectations: [.init("midnightRollover", sending: .tick,
            from: .init(hour: 23, minute: 59, second: 59), toProduce: .init(hour: 0, minute: 0, second: 0))])
}
