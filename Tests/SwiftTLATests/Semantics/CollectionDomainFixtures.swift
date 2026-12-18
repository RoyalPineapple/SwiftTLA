import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CollectionDomainModel {
    let alphabet: Set<Int>
    let lengths: Set<Int>

    private(set) var row: [Int]
    private(set) var chosen: Set<Int> = []

    init(alphabet: Set<Int>, lengths: Set<Int>) {
        self.alphabet = alphabet
        self.lengths = lengths
        row = anyOf(Array.all(of: alphabet, counts: lengths))
    }

    @Action("Choose") mutating func choose() throws {
        let selection = try oneOf(Set.all(subsetsOf: row))
        chosen = selection
    }

    @Action("Corrupt") mutating func corrupt() {
        row = [9]
    }

    @Invariant("Members") var members: Bool {
        Array.all(of: alphabet).contains(row) && Set.all(subsetsOf: alphabet).contains(chosen)
    }
}
