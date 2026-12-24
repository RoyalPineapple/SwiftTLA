import SwiftTLA
import SwiftTLAMacros

// Attack with an owned member of the holder that also talks to the linked member, by a typed request whose answer
// is a return value. The rules keep a field read in an output, a send or a kept field, but not in a `return`: so
// `available` is dropped, although its value leaves the stock as the answer. The rules then say nothing about
// `let accepted = available` and `return accepted`: no literal application compiles.

@TLAModel
struct Stock {
    private(set) var available = true

    @Action mutating func reserve() -> Bool {
        let accepted = available
        available = false
        return accepted
    }
}

@Fair @TLAModel
struct Buyer {
    @Linked var stock: Stock
    private(set) var first = false
    private(set) var second = false
    private(set) var answered = false

    @Process private mutating func buy() async throws {
        first = try await stock.reserve()
        second = try await stock.reserve()
        answered = true
    }

    /// Holds in full: the stock has one item.
    @Invariant var notBoth: Bool { !(first && second) }
}

@TLAModel
struct Shop {
    @Linked(capacity: 2) var stock = Stock()
    @Owned private(set) var buyer = Buyer(stock: \Self.$stock)
}
