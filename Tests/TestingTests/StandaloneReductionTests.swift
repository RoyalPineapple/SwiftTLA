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
