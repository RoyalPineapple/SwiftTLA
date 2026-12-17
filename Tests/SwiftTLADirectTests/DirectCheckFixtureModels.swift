import SwiftTLADirect

/// One action with two choices in its body. Four runs lead to two different states.
struct TwoCoinDirectModel: DirectModel {
    var heads: Int?

    mutating func toss() throws {
        try require(heads == nil)
        let first = try oneOf([0, 1])
        let second = try oneOf([0, 1])
        heads = max(first, second)
    }

    static let actions = [DirectAction("toss")]
    static let invariants: [DirectInvariant<Self>] = []

    mutating func step(_ index: Int) throws -> String {
        try toss()
        return ".toss"
    }
}

/// An action that writes and then fails once the count reaches its limit.
struct LimitedCounterDirectModel: DirectModel {
    struct LimitReached: Error {}

    var count = 0
    var log: [Int] = []

    mutating func advance() throws {
        log.append(count)
        if count == 2 { throw LimitReached() }
        count += 1
    }

    static let actions = [DirectAction("advance")]
    static let invariants: [DirectInvariant<Self>] = []

    mutating func step(_ index: Int) throws -> String {
        try advance()
        return ".advance"
    }
}

/// Three messages delivered in any order, then marked once as urgent or not.
@DirectlyChecked
struct MailboxDirectModel {
    var pending: Set<Int> = [1, 2, 3]
    var delivered: [Int] = []
    var urgent: Bool?

    @Action
    mutating func deliver(@In(\Self.pending) message: Int) {
        pending.remove(message)
        delivered.append(message)
    }

    @Action
    mutating func mark(urgent: Bool) throws {
        try require(pending.isEmpty && self.urgent == nil)
        self.urgent = urgent
    }

    @Invariant var nothingIsLost: Bool { pending.count + delivered.count == 3 }
}
