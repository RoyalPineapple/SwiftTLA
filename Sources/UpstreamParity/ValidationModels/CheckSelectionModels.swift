import SwiftTLA
import SwiftTLAMacros

@TLAName("SelectedChecks") @TLAModel
package struct SelectedChecksModel {
    private(set) package var value: Int = #anyOf(Set([0, 1]))

    @TLAName("Advance") @Process private static func loop() async throws {
        while true { try await advance() }
    }

    @TLAName("advance") @Step private mutating func advance() throws {
        try #when(value == 0)
        value = 1
    }

    @TLAName("Safe") @Invariant var safe: Bool { value >= 0 }
    @TLAName("InitiallyZero") @Invariant var initiallyZero: Bool { value == 0 }
    @TLAName("Reached") @Reachable var reached: Bool { value == 1 }
    @TLAName("StaysZero") @Temporal var staysZero: TemporalProperty { .always(value == 0) }
}

extension SelectedChecksModel {
    package static func scenarios() -> [CheckRequest<Machine>] {
        [
            .init("All", checking: Set(Machine.Property.allCases), expectingViolations: [.InitiallyZero, .StaysZero], deadlock: .violated),
            .init("Selected", checking: [.Safe, .Reached], deadlock: nil, interactions: .init([
                .init("advancesFromZero", sending: .advance, from: .init(value: 0), toProduce: .init(value: 1)),
                .init("rejectsAfterAdvance", sending: .advance, from: .init(value: 1),
                      toFailWith: .noMatchingSuccessor(reason: "advance is a step inside the model, not an input"))
            ])),
            .init("graphOnly", label: "Graph only", checking: [], deadlock: nil)
        ]
    }
}

@TLAName("UnselectedPredicate") @TLAModel
package struct UnselectedPredicateModel {
    package enum Location: String, CaseIterable { case wait; case done = "Done" }

    private(set) package var divisor = 0
    private(set) package var pc: Location = .wait

    @Action mutating func wait() throws {
        try #when(pc == .wait && divisor < 0)
    }

    @TLAName("Terminating") @Action mutating func terminating() throws {
        try #when(pc == .done)
    }

    @TLAName("UndefinedInvariant") @Invariant var undefinedInvariant: Bool { 1 / divisor == 0 }
    @TLAName("UndefinedGoal") @Reachable var undefinedGoal: Bool { 1 / divisor == 0 }
    @TLAName("UndefinedTemporal") @Temporal var undefinedTemporal: TemporalProperty { .always(1 / divisor == 0) }
}

extension UnselectedPredicateModel {
    package static func scenarios() -> [CheckRequest<Machine>] {
        [.init("graphOnly", label: "Graph only", checking: [], deadlock: nil)]
    }
}
