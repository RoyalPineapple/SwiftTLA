import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "SelectedChecks")
struct SelectedChecksModel {
    private(set) var value: Int = anyOf(Set([0, 1]))

    @Process("Advance") private static func loop() async throws {
        while true { try await advance() }
    }

    @TLAName("advance") @Step private mutating func advance() throws {
        try require(value == 0)
        value = 1
    }

    @TLAName("Safe") @Invariant var safe: Bool { value >= 0 }
    @TLAName("InitiallyZero") @Invariant var initiallyZero: Bool { value == 0 }
    @TLAName("Reached") @Reachable var reached: Bool { value == 1 }
    @TLAName("StaysZero") @Temporal var staysZero: TemporalProperty { .always(value == 0) }

    static func scenarios() -> [Machine.ValidationScenario] {
        [
            .run("All", checking: Set(Machine.Property.allCases), expectingViolations: [.InitiallyZero, .StaysZero], deadlock: .violated),
            .run("Selected", checking: [.Safe, .Reached], deadlock: nil, expectations: [
                .init("advancesFromZero", sending: .advance, from: .init(value: 0), toProduce: .init(value: 1)),
                .init("rejectsAfterAdvance", sending: .advance, from: .init(value: 1), toFailWith: .noMatchingSuccessor)
            ]),
            .run("graphOnly", label: "Graph only", checking: [], deadlock: nil)
        ]
    }
}

@TLAModel(named: "UnselectedPredicate")
struct UnselectedPredicateModel {
    enum Location: String, CaseIterable { case wait; case done = "Done" }

    private(set) var divisor = 0
    @Control private(set) var pc: Location = .wait

    @Action mutating func wait() throws {
        try require(pc == .wait && divisor < 0)
    }

    @TLAName("Terminating") @Action mutating func terminating() throws {
        try require(pc == .done)
    }

    @TLAName("UndefinedInvariant") @Invariant var undefinedInvariant: Bool { 1 / divisor == 0 }
    @TLAName("UndefinedGoal") @Reachable var undefinedGoal: Bool { 1 / divisor == 0 }
    @TLAName("UndefinedTemporal") @Temporal var undefinedTemporal: TemporalProperty { .always(1 / divisor == 0) }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("graphOnly", label: "Graph only", checking: [], deadlock: nil)]
    }
}
