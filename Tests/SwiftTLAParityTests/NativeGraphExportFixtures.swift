import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "ReachabilityExport")
struct ReachabilityExportModel {
    private(set) var value = 0

    @Process("counter", label: "Counter") private static func run() async throws {
        while true { try await advance() }
    }

    @TLAName("advance") private mutating func advance() throws {
        try require(value < 2)
        value += 1
    }

    @TLAName("Positive") @Reachable var positive: Bool { value > 0 }
    @TLAName("BeyondLimit") @Reachable var beyondLimit: Bool { value > 2 }
    @StateView var levelKey: Pair<Int, Int> { Pair(first: value, second: Checking.level) }

    @TLAName("TraceAccepted") @Postcondition
    func traceAccepted(_ summary: MachineValidationSummary<Machine.Property>) -> Bool { summary.maximumLevel == 3 }

    @TLAName("TooDeep") @Postcondition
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
    private(set) var value: Int = anyOf(0...1)

    @Action mutating func advance() throws {
        try require(value == 1)
        value = 2
    }

    @TLAName("BelowTwo") @Invariant var belowTwo: Bool { value < 2 }
    @TLAName("BelowThree") @Invariant var belowThree: Bool { value < 3 }
    @TLAName("ReachesThree") @Temporal var reachesThree: TemporalProperty { .eventually(value == 3) }
}

@Fair
@TLAModel(named: "CyclicExport")
struct CyclicExportModel {
    private(set) var value = 0

    @Action mutating func advance() { value = 1 - value }
    @TLAName("ReachesTwo") @Temporal var reachesTwo: TemporalProperty { .eventually(value == 2) }
}

struct CollidingExportSnapshot: Hashable, Sendable {
    let value: Int

    func hash(into hasher: inout Hasher) {
        hasher.combine(0)
    }
}
