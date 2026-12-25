import SwiftTLA
import SwiftTLAMacros

/// A journal's history is visible in each receipt and in the read operation.
/// The leading 1 distinguishes histories with different depths; even at full
/// capacity every history has a distinct read result.
@TLAModel
struct BenchmarkProtocolJournal {
    let depth: Int
    private(set) var history = 1
    private(set) var length = 0

    @Action mutating func append(@In(0...1) symbol: Int) throws -> Int {
        try #when(length < depth)
        history = history * 2 + symbol
        length += 1
        return history
    }

    @Action mutating func read() -> Int {
        return history
    }
}

@TLAModel
struct BenchmarkProtocolWriter {
    let symbol: Int
    @Linked var journal: BenchmarkProtocolJournal
    private(set) var first = 0
    private(set) var second = 0
    private(set) var third = 0
    private(set) var observed = 0
    private(set) var finished = false

    init(symbol: Int) { self.symbol = symbol }

    @Process private mutating func write() async throws {
        first = try await journal.append(symbol: symbol)
        second = try await journal.append(symbol: symbol)
        third = try await journal.append(symbol: symbol)
        observed = try await journal.read()
        finished = true
    }
}

@TLAModel
struct BenchmarkProtocolRoot {
    let depth: Int
    @Linked(capacity: 2) var journal: BenchmarkProtocolJournal
    @Owned private(set) var left = BenchmarkProtocolWriter(symbol: 0, journal: \Self.$journal)
    @Owned private(set) var right = BenchmarkProtocolWriter(symbol: 1, journal: \Self.$journal)

    init(depth: Int) {
        self.depth = depth
        journal = BenchmarkProtocolJournal(depth: depth)
    }

    @Invariant var orderedReceipts: Bool {
        (!left.finished || (left.first < left.second && left.second < left.third && left.third <= left.observed))
            && (!right.finished || (right.first < right.second && right.second < right.third && right.third <= right.observed))
    }

    @Reachable var bothFinished: Bool { left.finished && right.finished }
    @Reachable var leftFirst: Bool { left.first == 2 }
    @Reachable var rightFirst: Bool { right.first == 3 }
}
