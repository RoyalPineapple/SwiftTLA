import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RetiringReceiver {
    @Outputs enum Output: Hashable, Sendable { case audit }

    let number: Int
    private(set) var calls = 0

    @Action mutating func identify() -> Int {
        calls += 1
        return number
    }
}

typealias RetiringDriver = Driver<RetiringReceiver>

/// RefRetire at the atomic delivery boundary. The single service name moves from
/// the retiring driver to its standby. The new occupant must answer the reused
/// ticket itself, even when the previous occupant answered that ticket too.
@TLAModel
struct RetiringDesk {
    @Owned private(set) var original = RetiringDriver(receiver: RetiringReceiver(number: 1),
        inbox: .init(capacity: 2), outbox: .init(capacity: 2), offers: [.identify], tickets: [1, 2])
    @Owned private(set) var standby = RetiringDriver(receiver: RetiringReceiver(number: 2),
        inbox: .init(capacity: 2), outbox: .init(capacity: 2), offers: [.identify], tickets: [1, 2])
    private(set) var sent = 0
    private(set) var received = 0
    private(set) var replaced = false
    private(set) var reused = false
    private(set) var answer = 0

    @Process private static func arrivals() async throws {
        while true { try await sendRequest() }
    }

    @Step private mutating func sendRequest() throws(Refusal) {
        if replaced {
            try #when(!reused)
            try standby.post(.identify, ticket: 1)
            reused = true
        } else {
            // With room left during retirement, only Driver.close refuses the request.
            try #when(sent < 2)
            try original.post(.identify, ticket: sent + 1)
            sent += 1
        }
    }

    @Process private static func retirement() async throws {
        while true { try await retire() }
    }

    @Step private mutating func retire() throws(Refusal) {
        try #when(!original.closed)
        original.close()
    }

    @Process private static func replacements() async throws {
        while true { try await replace() }
    }

    @Step private mutating func replace() throws(Refusal) {
        try #when(!replaced && original.closed && received == sent)
        replaced = true
    }

    @Process private static func publications() async throws {
        while true { try await consume() }
    }

    @Step private mutating func consume() throws(Refusal) {
        if replaced {
            let item = try standby.drain()
            switch item {
            case .reply(let ticket, .identify(let value)):
                assert(ticket == 1 && value == 2)
                answer = value
            case .event: assert(false)
            }
        } else {
            let item = try original.drain()
            switch item {
            case .reply(let ticket, .identify(let value)):
                assert(ticket == received + 1 && value == 1)
                received += 1
            case .event: assert(false)
            }
        }
    }

    // RefRetire.Stop becomes enabled only after the new occupant has replied.
    @Action mutating func stop() throws(Refusal) {
        try #when(answer == 2)
    }

    @Invariant var accounted: Bool {
        sent == received + original.inbox.pending.count + original.outbox.pending.count
            && original.receiver.calls == received + original.outbox.pending.count
    }

    @Invariant var noOverlap: Bool {
        !replaced || (original.closed && received == sent)
    }

    @Temporal var servedByReplacement: TemporalProperty {
        .eventually(answer == 2)
    }
}
