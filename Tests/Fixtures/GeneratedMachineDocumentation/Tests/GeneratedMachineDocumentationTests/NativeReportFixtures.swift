import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ViewedHistoryReport {
    private(set) var phase = 0
    private(set) var history = 0

    @Action("advance") mutating func advance() throws {
        try require(history < 2)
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
struct ConstraintReport {
    private(set) var value: Int = anyOf(0...1)

    @Action("stateExcluded") mutating func stateExcluded() throws {
        try require(value == 0)
        value = 2
    }

    @Action("actionExcluded") mutating func actionExcluded() throws {
        try require(value == 0)
        value = 3
    }

    @Constraint var admitted: Bool { value == 0 }
    @ActionConstraint(on: \Self.value) func allowed(_ before: Int, _ after: Int) -> Bool { after != 3 }
}

@TLAModel
struct BrokenMidnightReport {
    private(set) var hour: Int = 23
    private(set) var minute: Int = 59
    private(set) var second: Int = 59

    @Action("tick") mutating func tick() throws {
        try require(minute == 59 && second == 59)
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
