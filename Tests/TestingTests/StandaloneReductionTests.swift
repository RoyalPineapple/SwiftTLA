import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

@TLAModel
struct StandaloneReplySource {
    private(set) var phase = 0

    @Action mutating func ask() throws -> Int {
        let reply = try #oneOf(1...2)
        phase = 1 - phase
        return reply
    }

    @Invariant var bounded: Bool { phase == 0 || phase == 1 }
}

@TLAModel
struct StandaloneReplyClient {
    @Linked var source: StandaloneReplySource
    private(set) var answer = 0
    private(set) var finished = false

    @Process private mutating func request() async throws {
        answer = try await source.ask()
        finished = true
    }
}

@TLAModel
struct StandaloneReplyOwner {
    @Linked var source = StandaloneReplySource()
    @Owned private(set) var client = StandaloneReplyClient(source: \Self.$source)

    @Invariant var atomicResume: Bool { client.finished || client.answer == 0 }
    @Reachable var firstReply: Bool { client.finished && client.answer == 1 }
    @Reachable var secondReply: Bool { client.finished && client.answer == 2 }
}

struct StandaloneReductionTests {
    @Test("An exhausted standalone check publishes evidence and a capped search cannot claim that receipt")
    func completeAndLimited() async throws {
        let complete = try await #check(FiniteChime.self)
        #expect(complete.outcome == .held)
        #expect(complete.claims["withinLimit"] == .held)
        #expect(complete.distinctStates == 5)
        let receipt = try #require(complete.reduction)
        let handle = try #require(receipt.handle)
        let behavior = try #require(receipt.behavior)
        #expect(!handle.isEmpty && !behavior.isEmpty)
        #expect(receipt.bytes > 0)

        // The previous run may already have published a complete table for this exact leaf.
        var capped: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            capped = try await #check(FiniteChime.self, maximumStates: 2)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("FiniteChime did not finish: the search reached its limit of 2 states") }
        }
        let incomplete = try #require(capped)
        #expect(incomplete.outcome == .stateLimitReached)
        #expect(incomplete.reduction == nil)
    }

    @Test("A parent reuses the full standalone interface and can observe either reply to the same transition")
    func sameTargetReplies() async throws {
        let leaf = try await #check(StandaloneReplySource.self)
        #expect(leaf.outcome == .held)
        #expect(leaf.claims["bounded"] == .held)
        #expect(leaf.distinctStates == 2)
        let receipt = try #require(leaf.reduction)
        #expect(receipt.operations == ["ask"])
        #expect(receipt.states == 2 && receipt.edges == 4 && receipt.classes == 1)
        let handle = try #require(receipt.handle)
        let behavior = try #require(receipt.behavior)

        let parent = try await #check(StandaloneReplyOwner.self)
        #expect(parent.outcome == .held)
        #expect(parent.claims["source.bounded"] == .held)
        #expect(parent.claims["atomicResume"] == .held)
        let role = try #require(parent.linkedRoles?.first)
        #expect(role.name == "source")
        #expect(role.operations == ["ask"])
        // From either phase, both replies go to the same next phase.
        #expect(role.states == 2 && role.edges == 4 && role.classes == 1)
        let reused = try #require(role.reduction)
        #expect(reused.handle == handle && reused.behavior == behavior)
        #expect(reused.loaded && !reused.built && !reused.partitioned)
        #expect(parent.replayedLinkedWitnesses == true)
        for (claim, value) in [("firstReply", 1), ("secondReply", 2)] {
            #expect(parent.claims[claim] == .reached)
            let steps = try #require(parent.witnesses[claim]?.steps)
            // Initial state, request, service, return delivery and a separate resume.
            let events = steps.compactMap { $0.turn?.events }
            try #require(steps.count == 5 && events.count == 5)
            let request = try #require(events[1].queued.first)
            #expect(request.sender == "client" && request.receiver == "source")
            #expect(request.address?.operation == "ask")
            #expect(events[1].pending == [request])
            #expect(events[2].delivered == [request])
            let reply = try #require(events[2].queued.first)
            #expect(reply.sender == "source" && reply.receiver == "client")
            #expect(reply.address == request.address)
            #expect(reply.arguments == [.int(value)])
            #expect(events[2].pending == [reply])
            #expect(events[3].delivered == [reply])
            #expect(events[3].pending.isEmpty)
            #expect(events[4].queued.isEmpty && events[4].delivered.isEmpty)
        }
    }
}

extension StandaloneReductionTests {
    @Test("The enclosing check reuses the fully checked relay and replays its chime's answer")
    func relayAsRootAndMember() async throws {
        let relay = try await #check(CountRelay.self)
        #expect(relay.outcome == .held)
        #expect(relay.claims["chime.withinLimit"] == .held)
        #expect(relay.claimsLeftOut.isEmpty)
        #expect(relay.exploredKeys == 7)
        let published = try #require(relay.reduction)
        #expect(published.operations == ["begin"])
        #expect(published.states == 7 && published.classes == 4)
        let handle = try #require(published.handle)
        let behavior = try #require(published.behavior)

        let parent = try await #check(ThreeLevels.self)
        let concrete = try await #check(ThreeLevels.self, maximumStates: 100)
        #expect(parent.outcome == .held)
        #expect(parent.outcome == concrete.outcome)
        #expect(parent.claims == concrete.claims)
        #expect(parent.claims["relay.chime.withinLimit"] == .held)
        #expect(parent.claims["noExtraAnswer"] == .held)
        #expect(parent.claims["replied"] == .reached)
        #expect(parent.exploredKeys == 6)
        #expect(concrete.distinctStates == 16)
        let roles = try #require(parent.linkedRoles)
        #expect(roles.map(\.name) == ["relay.chime", "relay"])
        let member = try #require(roles.first { $0.name == "relay" })
        #expect(member.operations == ["begin"])
        #expect(member.dependencies == ["relay.chime"])
        #expect(member.states == 7 && member.classes == 4)
        let reused = try #require(member.reduction)
        #expect(reused.handle == handle && reused.behavior == behavior)
        #expect(reused.loaded && !reused.built && !reused.partitioned)

        #expect(parent.replayedLinkedWitnesses == true)
        let witness = try #require(parent.witnesses["replied"])
        #expect(witness == concrete.witnesses["replied"])
        let turns = witness.steps.compactMap(\.turn)
        #expect(turns.count == 6)
        let deliveries = turns.flatMap(\.events.delivered)
        #expect(deliveries.map(\.sender) == ["self", "relay", "relay.chime", "relay"])
        #expect(deliveries.last?.arguments == [.int(1)])
        let replay = try SystemReplay<ThreeLevels._SwiftTLASystem>(
            configuration: EmptyModelConfiguration(), turns: turns, cycleStart: nil, property: .replied)
        var machine = replay.start
        try replay.run(&machine)
        let result = try machine._systemModel()
        #expect(result.answer == 1)
    }

    private func stateOnlyStore() async throws -> SwiftTLATesting.CheckReport {
        try await #check(ReducedInventoryStore.self, claims: \.noDoubleAllocation, \.successRequiresAnswer,
                         \.exactlyOneAfterBothAnswers, \.checkoutWins, \.warehouseWins)
    }

    @Test("The shared inventory root publishes state evidence while the full temporal check stays concrete")
    func stateOnlyAndTemporalStore() async throws {
        let selected = try await stateOnlyStore()
        #expect(selected.outcome == .held)
        #expect(selected.exploredKeys == 31)
        #expect(selected.replayedLinkedWitnesses == true)
        let receipt = try #require(selected.reduction)
        #expect(receipt.operations == [])
        #expect(receipt.states == 31 && receipt.edges == 44)
        #expect(receipt.handle != nil && receipt.behavior != nil)
        #expect(receipt.bytes > 0)

        let full = try await #check(ReducedInventoryStore.self)
        #expect(full.outcome == .held)
        #expect(full.distinctStates == 57)
        #expect(full.exploredKeys == nil)
        #expect(full.reduction == nil)
        #expect(full.linkedRoles?.first?.fallback == "selected evidence requires concrete states")
        #expect(full.claims["completed"] == .held)
        #expect(selected.claims["completed"] == nil)
        for claim in ["noDoubleAllocation", "successRequiresAnswer", "exactlyOneAfterBothAnswers"] {
            #expect(selected.claims[claim] == .held)
            #expect(full.claims[claim] == selected.claims[claim])
        }
        for claim in ["checkoutWins", "warehouseWins"] {
            #expect(selected.claims[claim] == .reached)
            #expect(full.claims[claim] == selected.claims[claim])
            let witness = try #require(selected.witnesses[claim])
            #expect(witness.steps.count == 9)
            #expect(witness.steps.count == full.witnesses[claim]?.steps.count)
        }
    }
}
