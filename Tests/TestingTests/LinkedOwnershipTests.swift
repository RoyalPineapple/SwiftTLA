@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

struct LinkedOwnershipTests {
    @Test("An ordinary check contracts both boundaries and replays all five actions")
    func threeLevels() async throws {
        let report = try await #check(ThreeLevels.self)
        let full = try await #check(ThreeLevels.self, maximumStates: 100)
        let roles = try #require(report.linkedRoles)
        #expect(roles.map(\.name) == ["relay.chime", "relay"])
        #expect(roles.map(\.states) == [5, 7])
        #expect(roles.map(\.classes) == [3, 4])
        #expect(roles.last?.dependencies == ["relay.chime"])
        #expect(report.exploredKeys == 6)
        #expect(full.distinctStates == 16)
        #expect(report.claims == full.claims)
        #expect(report.replayedLinkedWitnesses == true)
        let witness = try #require(report.witnesses["replied"])
        #expect(witness.steps.count == 6)
        #expect(witness == full.witnesses["replied"])
        let senders: [String] = witness.steps.compactMap { $0.turn?.events.delivered.first?.sender }
        #expect(senders == ["self", "relay", "relay.chime", "relay"])
    }

    @Test("Checkout and Warehouse share exactly one FIFO and one stock position")
    func shared() async throws {
        let report = try await #check(SharedStock.self)
        let full = try await #check(SharedStock.self, maximumStates: 500)
        let roles = try #require(report.linkedRoles)
        #expect(roles.map(\.name) == ["inventory"])
        #expect(roles.first?.producers == ["checkout.fromCheckout", "warehouse.fromWarehouse"])
        #expect(roles.first?.handler == "dispatch")
        #expect(roles.first?.classes == 2)
        #expect(roles.first?.states == 3)
        #expect(_CheckedSubject<SharedStock>.capacities == [2, 2])
        #expect(report.replayedLinkedWitnesses == true)
        #expect(report.claims == full.claims)
        #expect(report.claims["oneUnit"] == .held)
        let keys = try #require(report.exploredKeys)
        let count = try #require(full.distinctStates)
        #expect(keys < count)
        for (name, first, second) in [("sold", "reserved", "removed"), ("damaged", "removed", "reserved")] {
            let witness = try #require(report.witnesses[name])
            #expect(witness == full.witnesses[name])
            #expect(witness.steps.count == 7)
            let replies = witness.steps.flatMap { $0.turn?.events.delivered ?? [] }.filter { $0.sender == "inventory" }
            #expect(replies.map(\.effect) == [first, second])
            #expect(replies.map(\.arguments) == [[.int(1)], [.int(2)]])
        }
    }

    @Test("Two declarations keep independent positions and queue pairs")
    func separate() async throws {
        let report = try await #check(SeparateStock.self)
        let full = try await #check(SeparateStock.self, maximumStates: 500)
        #expect(report.linkedRoles?.map(\.name) == ["first", "second"])
        #expect(report.linkedRoles?.map(\.classes) == [2, 2])
        #expect(_CheckedSubject<SeparateStock>.capacities == [1, 1, 1, 1])
        #expect(report.claims == full.claims)
        #expect(report.claims["both"] == .reached)
        #expect(report.replayedLinkedWitnesses == true)
        #expect(report.witnesses["both"] == full.witnesses["both"])
    }

    @Test("Two live IDs consult the same immutable table and both can grant stock")
    func addressed() async throws {
        let report = try await #check(AddressedStock.self, copies: [\.$stock: 2])
        let full = try await #check(AddressedStock.self, copies: [\.$stock: 2], maximumStates: 500)
        #expect(report.linkedRoles?.map(\.classes) == [2])
        #expect(report.copies == ["stock": 2])
        #expect(report.claims == full.claims)
        #expect(report.claims["both"] == .reached)
        #expect(report.replayedLinkedWitnesses == true)
        #expect(report.witnesses["both"] == full.witnesses["both"])
    }

}

extension LinkedOwnershipTests {
    @Test("The owner explores the retry cycle alongside an independent reduced leaf")
    func cycle() async throws {
        // The client and server retry for ever, so the built-in claim "every input leads to idle" fails; the claims
        // this test compares still hold.
        var checked: (report: SwiftTLATesting.CheckReport, full: SwiftTLATesting.CheckReport)?
        try await withKnownIssue {
            checked = (try await #check(RetryAndCount.self, claims: \.counted, \.oneRequest),
                       try await #check(RetryAndCount.self, claims: \.counted, \.oneRequest, maximumStates: 500))
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("RetryAndCount never goes idle") }
        }
        let (report, full) = try #require(checked)
        #expect(report.outcome == SwiftTLATesting.CheckReport.Outcome.neverIdle)
        #expect(report.linkedRoles?.last?.name == "counter")
        #expect(report.linkedRoles?.last?.classes == 3)
        #expect(report.claims == full.claims)
        #expect(report.witnesses["counted"] == full.witnesses["counted"])
        #expect(report.replayedLinkedWitnesses == true)
        let keys = try #require(report.exploredKeys)
        let states = try #require(full.distinctStates)
        #expect(keys < states)
    }
}

extension LinkedOwnershipTests {
    @Test("An unseen receiver input can stop the local proof without becoming a failure of the owner")
    func delayedDiscoveryFault() async throws {
        let report = try await #check(SafeReaderFamily.self, copies: [\.$readers: 1])
        let full = try await #check(SafeReaderFamily.self, copies: [\.$readers: 1], maximumStates: 4)
        #expect(report.recovery?.reason == .discoveryStopped)
        #expect(report.claims == full.claims)
        #expect(report.distinctStates == 3)
        #expect(report.distinctStates == full.distinctStates)
    }
}
