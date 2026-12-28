@testable import DoorClient
import SwiftTLATesting
import RelayKit
import SwiftTLA
import Testing

struct SendableInboxTests {
    private struct Opaque: Sendable {
        let serial: Int
    }

    private func dispatch<M: SwiftTLA.Model>(_ model: inout M, _ input: M.Input) throws(Refusal) -> M.Reply {
        try model.step(input)
    }

    @Test func unobservedPayload() throws {
        var queue = SendableInbox<Opaque>()
        #expect(throws: Refusal(reason: "empty")) { try queue.step(.pop) }
        let reply = try dispatch(&queue, .put(payload: Opaque(serial: 8)))
        guard case .put = reply else { Issue.record("put returned another action's reply"); return }
        try queue.step(.put(payload: Opaque(serial: 3)))
        #expect(throws: Refusal(reason: "full")) { try queue.step(.put(payload: Opaque(serial: 5))) }
        #expect(queue.pending.map(\.serial) == [8, 3])
        try queue.step(.pop)
        #expect(queue.pending.map(\.serial) == [3])
    }

    @Test func anUnobservedReceiverAcceptsItsOrdinaryTypedInput() throws {
        let entry = SendableInbox<Opaque>.Input.put(payload: Opaque(serial: 8))
        var courier = Courier(receiver: SendableInbox<Opaque>(), inbox: .init(capacity: 1), outbox: .init(capacity: 1),
            offers: [entry], tickets: [nil, 0, 1])

        #expect(throws: Refusal(reason: "ticket zero is reserved for owner events")) {
            try courier.step(.post(input: entry, ticket: 0))
        }
        #expect(courier.inbox.pending.isEmpty)
        _ = try dispatch(&courier, .post(input: entry, ticket: nil))
        let request = try #require(courier.inbox.pending.first)
        #expect(request.ticket == nil)
        guard case .put(let payload) = request.input else {
            Issue.record("The queued request does not match the posted action")
            return
        }
        #expect(payload.serial == 8)
        #expect(courier.receiver.pending.isEmpty)
        #expect(courier.outbox.pending.isEmpty)
    }

    @Test func specializationAddsIdentityAndProjection() throws {
        let start = SendableInbox<Bool>()
        var queue = start
        try queue.step(.put(payload: true))
        #expect(start.structuralIdentity != queue.structuralIdentity)
        let machine = try SendableInbox<Bool>.Machine.makeMachine()
        #expect(machine.state.pending.isEmpty)
        #expect(SendableInbox<Bool>._swiftTLASentByHolder == nil)
        #expect(!SendableInbox<Bool>.Machine._sentByHolder(.put(payload: false)))
        #expect(SendableInbox<Int>._swiftTLASentByHolder?.contains("payload") == true)
        // An unrecorded value has no machine. Its typed Swift input still
        // distinguishes values a holder must supply from ordinary actions.
        #expect(!SendableInbox<Int>._swiftTLAGateRecorded)
        #expect(SendableInbox<Int>._sentByHolder(.put(payload: 1)))
        #expect(!SendableInbox<Int>._sentByHolder(.pop))
        var viaMachine = start
        let admitted = viaMachine._apply(.put(payload: true), admitted: true)
        #expect(admitted)
        #expect(viaMachine.structuralIdentity == queue.structuralIdentity)
    }
}

/// The acceptance bit distinguishes the initial state from an empty inbox
/// reached after a delivery. Every other state has that bit set.
@Test func specializedBooleanInboxRunsThePublicChecker() async throws {
    let report = try await #check(Inbox.self, maximumStates: 16)
    #expect(report.outcome == .held)
    #expect(report.distinctStates == 8)
}

@Test func concreteInputGraphIncludesEveryBooleanAndTheOriginalOrder() throws {
    let starts = try Inbox.Machine.initialMachines()
    try #require(starts.count == 1)
    var work = starts
    var reached: [String: Inbox.Machine.Snapshot] = [:]
    // '-' and '+' distinguish the two empty states. Keep the bit even on nonempty
    // queues, so a wrongly cleared acceptance bit cannot hide under the initial row.
    func key(_ accepted: Bool, _ pending: [Bool]) -> String {
        (accepted ? "+" : "-") + pending.map { $0 ? "T" : "F" }.joined()
    }
    let rows: [String: [String: String]] = [
        "-": ["put(false)": "+F", "put(true)": "+T"],
        "+": ["put(false)": "+F", "put(true)": "+T"],
        "+F": ["put(false)": "+FF", "put(true)": "+FT", "pop": "+"],
        "+T": ["put(false)": "+TF", "put(true)": "+TT", "pop": "+"],
        "+FF": ["pop": "+F"], "+FT": ["pop": "+T"],
        "+TF": ["pop": "+F"], "+TT": ["pop": "+T"]
    ]
    let attempts: [(label: String, input: Inbox.Input, refusal: Refusal)] = [
        ("put(false)", .put(payload: false), Refusal(reason: "full")),
        ("put(true)", .put(payload: true), Refusal(reason: "full")),
        ("pop", .pop, Refusal(reason: "empty"))
    ]
    let initial = try #require(starts.first)
    try #require(key(initial.state.hasAccepted, initial.state.pending) == "-")
    var direct: [String: Inbox] = ["-": Inbox()]
    var total = 0
    var declined = 0
    while let here = work.popLast() {
        let source = key(here.state.hasAccepted, here.state.pending)
        if let prior = reached[source] {
            #expect(here.snapshot == prior)
            continue
        }
        reached[source] = here.snapshot
        let expected = try #require(rows[source])
        let edges = try here.successors()
        var enabled: [String] = []
        for (input, next) in edges {
            let label: String
            switch input {
            case .put(let payload):
                label = payload ? "put(true)" : "put(false)"
                #expect(next.state.pending == here.state.pending + [payload])
            case .pop:
                label = "pop"
                #expect(!here.state.pending.isEmpty)
                #expect(next.state.pending == Array(here.state.pending.dropFirst()))
            }
            #expect(next.state.hasAccepted)
            #expect(expected[label] == key(next.state.hasAccepted, next.state.pending))
            enabled.append(label)
            work.append(next)
        }
        // Keep the labels as a list: a repeated edge is an error even on an identical target.
        #expect(enabled.sorted() == expected.keys.sorted())
        total += enabled.count

        // Dispatch all three concrete inputs on ordinary model values as well.
        // Successors omit refusals, so they cannot by themselves show rollback or reply identity.
        let root = try #require(direct[source])
        #expect(root.pending == here.state.pending)
        #expect(root.hasAccepted == here.state.hasAccepted)
        for attempt in attempts {
            var next = root
            guard let target = expected[attempt.label] else {
                #expect(throws: attempt.refusal) { try next.step(attempt.input) }
                #expect(next.structuralIdentity == root.structuralIdentity)
                declined += 1
                continue
            }
            let reply = try next.step(attempt.input)
            switch (attempt.input, reply) {
            case (.put, .put), (.pop, .pop): break
            default: Issue.record("Mismatched reply to \(attempt.label) from \(source)")
            }
            let observed = key(next.hasAccepted, next.pending)
            try #require(observed == target)
            if let prior = direct[observed] {
                #expect(next.structuralIdentity == prior.structuralIdentity)
            } else {
                direct[observed] = next
            }
        }
    }
    #expect(Set(reached.keys) == Set(rows.keys))
    #expect(Set(direct.keys) == Set(rows.keys))
    #expect(total == 14)
    #expect(declined == 10)
}
