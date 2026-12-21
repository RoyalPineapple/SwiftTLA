import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BenchmarkFulfillmentStock {
    let skuCount: Int
    let priorCandidates: Set<Int>
    private(set) var reserved: Set<Int>
    private(set) var lastAudit = 0

    init(skuCount: Int, priorCandidates: Set<Int>) {
        self.skuCount = skuCount
        self.priorCandidates = priorCandidates
        reserved = #anyOf(Set.all(subsetsOf: priorCandidates))
    }

    @Action mutating func reserve(@In(0...11) sku: Int) throws -> Bool {
        try #when(sku < skuCount)
        let granted = !reserved.contains(sku)
        reserved.insert(sku)
        let audit = try #oneOf(0...3)
        lastAudit = audit
        return granted
    }
}

@TLAModel
struct BenchmarkFulfillmentBuyer {
    @Linked var stock: BenchmarkFulfillmentStock
    private(set) var sku = -1
    private(set) var granted = false
    private(set) var finished = false

    @Process private mutating func buy() async throws {
        let product = try #oneOf(0...2)
        sku = product
        granted = try await stock.reserve(sku: product)
        finished = true
    }
}

@TLAModel
struct BenchmarkFulfillmentRoot {
    let skuCount: Int
    let priorCandidates: Set<Int>
    @Linked(capacity: 2) var stock: BenchmarkFulfillmentStock
    @Owned private(set) var checkout = BenchmarkFulfillmentBuyer(stock: \Self.$stock)
    @Owned private(set) var warehouse = BenchmarkFulfillmentBuyer(stock: \Self.$stock)

    init(skuCount: Int, priorCandidates: Set<Int>) {
        self.skuCount = skuCount
        self.priorCandidates = priorCandidates
        stock = BenchmarkFulfillmentStock(skuCount: skuCount, priorCandidates: priorCandidates)
    }

    @Invariant var exclusiveReservation: Bool {
        !(checkout.granted && warehouse.granted && checkout.sku == warehouse.sku)
    }

    @Reachable var allFulfilled: Bool {
        checkout.finished && warehouse.finished && checkout.granted && warehouse.granted
    }

    @Reachable var contention: Bool {
        checkout.finished && warehouse.finished && (!checkout.granted || !warehouse.granted)
    }
}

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
