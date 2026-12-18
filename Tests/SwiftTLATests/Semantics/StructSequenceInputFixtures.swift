import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SortedSequenceInput {
    let alphabet: Set<Int>
    private(set) var row: [Int]
    private(set) var difference = 0
    private(set) var repeatedProduct = 1

    init(alphabet: Set<Int>) {
        self.alphabet = alphabet
        row = #anyOf(Array.allSorted(of: alphabet, counts: [2]))
    }

    @TLAName("Fold") @Action mutating func fold() {
        difference = row.foldRight(0) { number, suffix in number - suffix }
        repeatedProduct = Array(repeating: 2, count: row.count).foldRight(1) { factor, suffix in factor * suffix }
    }

    @TLAName("Prefix") @Invariant var oneElement: Bool { row.prefix(length: 1).count == 1 }
}

@TLAModel
struct UnboundedSequenceInput {
    let alphabet: Set<Int>
    private(set) var row: [Int]

    init(alphabet: Set<Int>) {
        self.alphabet = alphabet
        row = #anyOf(Array.all(of: alphabet))
    }

    @TLAName("Keep") @Action mutating func keep() throws { try #when(true) }
}
