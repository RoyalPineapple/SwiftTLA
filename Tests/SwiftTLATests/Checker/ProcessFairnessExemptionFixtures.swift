import SwiftTLA
import SwiftTLAMacros

/// One process alternates between `ncs` and `cs`. Its weak fairness leaves out `ncs`, so it may stay there forever.
@TLAName("ProcessFairnessExemption") @TLAModel
struct ProcessFairnessExemptionModel {
    private(set) var entered = false

    @Fair @TLAName("processFairnessExemption") @Process
    private static func run(@In(Set<Int>([0])) member: Int) async throws {
        while true {
            try await ncs(member)
            try await cs(member)
        }
    }

    @Unfair @Step private func ncs(_ member: Int) {}

    @Step private mutating func cs(_ member: Int) {
        entered = member == 0
    }

    @TLAName("Entered") @Temporal var eventuallyEntered: TemporalProperty { .eventually(entered) }
}

/// One weakly fair process with two turns that count up forever: one obligation covers both turns.
@TLAName("ProcessFairnessGroup") @TLAModel
struct ProcessFairnessGroupModel {
    private(set) var count: Int = 0

    @Fair @TLAName("processFairnessGroup") @Process
    private static func run(@In(Set<Int>([0])) member: Int) async throws {
        while true {
            try await first(member)
            try await second(member)
        }
    }

    @Step private mutating func first(_ member: Int) {
        count += 1
    }

    @Step private mutating func second(_ member: Int) {
        count += 1
    }
}

/// One weakly fair process alternates between `ncs` and `cs`. The scenarios choose a profile that leaves out `ncs`,
/// or both turns, without changing a step.
@TLAName("ScenarioFairnessSelection") @TLAModel
struct ScenarioFairnessSelectionModel {
    private(set) var entered: Bool = false

    @Fair @TLAName("algorithm") @Process
    private static func run(@In(Set<Int>([0])) member: Int) async throws {
        while true {
            try await ncs(member)
            try await cs(member)
        }
    }

    @Step private func ncs(_ member: Int) {}

    @Step private mutating func cs(_ member: Int) {
        entered = true
    }

    @TLAName("Entered") @Temporal var eventuallyEntered: TemporalProperty { .eventually(entered) }

    @Fairness var mayWait: FairnessRule<Action> { .excluding([.ncs]) }
    @Fairness var noTurns: FairnessRule<Action> { .excluding([.ncs, .cs]) }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("strict", checking: [.Entered], deadlock: nil),
            .run("relaxed", checking: [.Entered], expectingViolations: [.Entered], deadlock: nil, fairness: .mayWait),
            .run("noFairness", checking: [.Entered], expectingViolations: [.Entered], deadlock: nil, fairness: .noTurns)
        ]
    }
}

/// A client waits for its grant. Only weak fairness on `grantBob` makes the grant happen.
@TLAModel
struct WaitingLockModel {
    private(set) var bobOwns: Bool = false

    @Fair @TLAName("serveWaitingClient") @Process
    private static func run(@In(Set<Int>([0])) member: Int) async throws {
        while true {
            try await grantBob(member)
        }
    }

    @Step private mutating func grantBob(_ member: Int) throws {
        try #when(!bobOwns)
        bobOwns = true
    }

    @Temporal var eventuallyOwns: TemporalProperty { .eventually(bobOwns) }

    @Fairness var noGrantAssumption: FairnessRule<Action> { .excluding([.grantBob]) }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("weakGrant", checking: [.eventuallyOwns], deadlock: nil),
            .run("noFairness", checking: [.eventuallyOwns], deadlock: nil, fairness: .noGrantAssumption)
        ]
    }
}
