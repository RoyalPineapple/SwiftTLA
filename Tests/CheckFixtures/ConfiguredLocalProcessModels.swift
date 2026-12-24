import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ConfiguredLocalWriter {
    let depth: Int
    let symbol: Int
    @Linked var journal: BenchmarkProtocolJournal
    private(set) var first = 0
    private(set) var second = 0
    private(set) var finished = false

    init(depth: Int, symbol: Int) {
        self.depth = depth
        self.symbol = symbol
        journal = BenchmarkProtocolJournal(depth: depth)
    }

    @Process private mutating func write() async throws {
        first = try await journal.append(symbol: symbol)
        second = try await journal.append(symbol: 1 - symbol)
        finished = true
    }

    @Invariant var receiptsMatch: Bool {
        (first == 0 || first == 2 + symbol) && (second == 0 || second == 5 + symbol)
    }

    @Invariant var atomicFinish: Bool { finished == (second != 0) }
    @Reachable var completed: Bool { finished && first == 2 + symbol && second == 5 + symbol }
}
