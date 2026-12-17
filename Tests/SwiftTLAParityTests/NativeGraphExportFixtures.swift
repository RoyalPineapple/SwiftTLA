import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "ReachabilityExport")
struct ReachabilityExportModel {
    var value = 0

    @Process("counter", label: "Counter") mutating func run() async throws {
        while true { try await advance() }
    }

    @TLAName("advance") mutating func advance() throws {
        try require(value < 2)
        value += 1
    }

    @Reachable("Positive") var positive: Bool { value > 0 }
    @Reachable("BeyondLimit") var beyondLimit: Bool { value > 2 }
    @StateView("levelKey") var levelKey: Pair<Int, Int> { Pair(first: value, second: Checking.level) }

    @Postcondition("TraceAccepted")
    func traceAccepted(_ summary: MachineValidationSummary<Machine.Property>) -> Bool { summary.maximumLevel == 3 }

    @Postcondition("TooDeep")
    func tooDeep(_ summary: MachineValidationSummary<Machine.Property>) -> Bool { summary.maximumLevel == 4 }

    static func scenarios() -> [Machine.ValidationScenario] {
        [
            .run("levelView", checking: [], deadlock: nil, view: .levelKey, postcondition: .traceAccepted),
            .run("rejectedView", checking: [], deadlock: nil, view: .levelKey, postcondition: .tooDeep, expectingPostcondition: .violated)
        ]
    }
}

@TLAModel(named: "FailingExport")
struct FailingExportModel {
    var value: Int = anyOf(0...1)

    @Action("advance") mutating func advance() throws {
        try require(value == 1)
        value = 2
    }

    @Invariant("BelowTwo") var belowTwo: Bool { value < 2 }
    @Invariant("BelowThree") var belowThree: Bool { value < 3 }
    @Temporal("ReachesThree") var reachesThree: TemporalProperty { .eventually(value == 3) }
}

@TLAModel(named: "CyclicExport")
struct CyclicExportModel {
    var value = 0

    @Action("advance") mutating func advance() { value = 1 - value }
    @Fairness var fairProgress: FairnessRule<Action> { .weak(.next) }
    @Temporal("ReachesTwo") var reachesTwo: TemporalProperty { .eventually(value == 2) }
}

struct CollidingExportSnapshot: Hashable, Sendable {
    let value: Int

    func hash(into hasher: inout Hasher) {
        hasher.combine(0)
    }
}
