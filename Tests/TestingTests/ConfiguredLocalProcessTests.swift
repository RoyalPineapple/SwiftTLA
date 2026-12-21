@testable import SwiftTLA
import SwiftTLAMacros
import Testing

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

struct ConfiguredLocalProcessTests {
    @Test("A configured process resumes twice through its own journal", arguments: [0, 1])
    func localJournal(symbol: Int) throws {
        let starts = try ConfiguredLocalWriter.Machine.initialMachines(configuration: .init(depth: 2, symbol: symbol))
        try #require(starts.count == 1)
        var current = try #require(starts.first)
        // The journal starts with a leading one. Appending 01 yields 10 then 101,
        // and appending 10 yields 11 then 110. A return only fills a waiting slot.
        let receipts = symbol == 0 ? [2, 5] : [3, 6]
        for turn in 0...7 {
            let loaded = try current._systemModel()
            #expect(loaded.depth == 2 && loaded.symbol == symbol)
            #expect(loaded.first == (turn < 4 ? 0 : receipts[0]))
            #expect(loaded.second == (turn < 7 ? 0 : receipts[1]))
            #expect(loaded.receiptsMatch && loaded.atomicFinish)
            #expect(loaded.completed == (turn == 7))
            let moves = try current.successors()
            if turn == 7 {
                #expect(moves.isEmpty)
            } else {
                try #require(moves.count == 1)
                current = moves[0].machine
            }
        }
    }
}
