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
