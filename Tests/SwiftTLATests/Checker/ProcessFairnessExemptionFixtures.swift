import SwiftTLA
import SwiftTLAMacros

/// One process alternates between `ncs` and `cs`. Its weak fairness leaves out `ncs`, so it may stay there forever.
@TLAModel(named: "ProcessFairnessExemption")
struct ProcessFairnessExemptionModel {
    var entered = false

    @Process("processFairnessExemption", label: "ProcessFairnessExemption", fairness: .weak(excluding: [Position.ncs]))
    static func run(@In(Set<Int>([0])) member: Int) async throws {
        while true {
            try await ncs(member)
            try await cs(member)
        }
    }

    func ncs(_ member: Int) {}

    mutating func cs(_ member: Int) {
        entered = member == 0
    }

    @Temporal("Entered") var eventuallyEntered: TemporalProperty { .eventually(entered) }
}

/// One weakly fair process with two turns that count up forever: one obligation covers both turns.
@TLAModel(named: "ProcessFairnessGroup")
struct ProcessFairnessGroupModel {
    var count: Int = 0

    @Process("processFairnessGroup", label: "ProcessFairnessGroup", fairness: .weak)
    static func run(@In(Set<Int>([0])) member: Int) async throws {
        while true {
            try await first(member)
            try await second(member)
        }
    }

    mutating func first(_ member: Int) {
        count += 1
    }

    mutating func second(_ member: Int) {
        count += 1
    }
}

/// One weakly fair process alternates between `ncs` and `cs`. The scenarios choose a profile that leaves out `ncs`,
/// or both turns, without changing a step.
@TLAModel(named: "ScenarioFairnessSelection")
struct ScenarioFairnessSelectionModel {
    var entered: Bool = false

    @Process("algorithm", label: "ScenarioFairnessSelection", fairness: .weak)
    static func run(@In(Set<Int>([0])) member: Int) async throws {
        while true {
            try await ncs(member)
            try await cs(member)
        }
    }

    func ncs(_ member: Int) {}

    mutating func cs(_ member: Int) {
        entered = true
    }

    @Temporal("Entered") var eventuallyEntered: TemporalProperty { .eventually(entered) }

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
    var bobOwns: Bool = false

    @Process("serveWaitingClient", fairness: .weak)
    static func run(@In(Set<Int>([0])) member: Int) async throws {
        while true {
            try await grantBob(member)
        }
    }

    mutating func grantBob(_ member: Int) throws {
        try require(!bobOwns)
        bobOwns = true
    }

    @Temporal("eventuallyOwns") var eventuallyOwns: TemporalProperty { .eventually(bobOwns) }

    @Fairness var noGrantAssumption: FairnessRule<Action> { .excluding([.grantBob]) }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("weakGrant", checking: [.eventuallyOwns], deadlock: nil),
            .run("noFairness", checking: [.eventuallyOwns], deadlock: nil, fairness: .noGrantAssumption)
        ]
    }
}
