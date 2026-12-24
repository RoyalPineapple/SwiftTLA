import SwiftTLA
import SwiftTLAMacros

/// Two callers address one service. The inbox holds two requests and the outbox holds one result.
/// Each positive address names one caller and its site. Removing caller 1 changes its outstanding
/// address to -1. Zero is an empty address. The result is a separate Boolean at the receiving slot.
@TLAModel
struct CallRouting {
    @Owned private(set) var first = CallSlot()
    @Owned private(set) var second = CallSlot()
    private(set) var inbox: [Int] = []
    private(set) var reply = 0
    private(set) var winner = 0
    private(set) var replaced = false

    @Action mutating func askFirst() throws {
        try #when(AdmissionRules.admitsBatch(before: inbox.count, after: inbox.count + 1, capacity: 2))
        try first.begin(at: 1)
        inbox.append(1)
    }

    @Action mutating func askSecond() throws {
        try #when(AdmissionRules.admitsBatch(before: inbox.count, after: inbox.count + 1, capacity: 2))
        try second.begin(at: 2)
        inbox.append(2)
    }

    @Action mutating func serve() throws {
        try #when(!inbox.isEmpty)
        let depth = reply == 0 ? 0 : 1
        try #when(AdmissionRules.admitsBatch(before: depth, after: depth + 1, capacity: 1))
        let caller = inbox[0]
        if winner == 0 { winner = caller }
        reply = caller
        inbox = (1..<inbox.count).map { position in inbox[position] }
    }

    @Action mutating func replace() throws {
        try #when(!replaced)
        try first.remove()
        replaced = true
        inbox = inbox.map { caller in AdmissionRules.retiresCaller(sameRole: caller == 1, sameCopy: true) ? -1 : caller }
        reply = AdmissionRules.retiresCaller(sameRole: reply == 1, sameCopy: true) ? -1 : reply
        winner = winner == 1 ? -1 : winner
    }

    @Action mutating func deliver() throws {
        try #when(reply != 0)
        if reply == 1 {
            try first.receive(from: 1, recipient: 1, value: winner == 1)
        } else if reply == 2 {
            try second.receive(from: 1, recipient: 2, value: winner == 2)
        }
        reply = 0
    }

    @Invariant var firstWaitsForItsCall: Bool { (first.site == 1) == (inbox.contains(1) || reply == 1) }
    @Invariant var secondWaitsForItsCall: Bool { (second.site == 2) == (inbox.contains(2) || reply == 2) }
    @Invariant var firstGetsItsResult: Bool { !first.answered || first.won == (winner == 1) }
    @Invariant var secondGetsItsResult: Bool { !second.answered || second.won == (winner == 2) }
    @Invariant var onlyOneWinner: Bool { !first.won || !second.won }
    @Invariant var bounded: Bool { inbox.count <= 2 }
    @Reachable var retiredInFlight: Bool { replaced && reply == -1 && first.site == 1 }
}
