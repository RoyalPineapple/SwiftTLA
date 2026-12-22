import SwiftTLA
import SwiftTLAMacros

/// Adopts the configured input with 3 appended, removes the first element, and drops every 2.
@TLAModel
struct ArrayValueMachine {
    enum Choice: CaseIterable {
        case one, two
    }

    package let input: [Int]

    private(set) var row: [Int] = []
    private(set) var choices: [Choice] = [.one, .two, .one]

    @Action mutating func adopt() { row = input + [3] }

    @Action mutating func remove() throws {
        try #when(row.count > 0)
        row.remove(at: 0)
    }

    @Action mutating func select() { row = row.filter { element in element != 2 } }

    @TLAName("Shape") @Invariant var shape: Bool { row.count <= 4 && choices.count == 3 && choices[0] == .one }
}

extension ArrayValueMachine {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("empty", label: "Empty", configuration: .init(input: []), checking: [.Shape]),
            .init("repeated", label: "Repeated", configuration: .init(input: [2, 1, 2]), checking: [.Shape])
        ]
    }
}

/// `pop` reads the element that `push` appended.
@TLAModel
struct ArrayAppendReadMachine {
    private(set) var sequence: [Int] = []
    private(set) var result = 0

    @Action mutating func push() throws {
        try #when(sequence.count == 0)
        sequence.append(42)
    }

    @Action mutating func pop() throws {
        try #when(sequence.count > 0)
        result = sequence[0]
    }
}

/// `read` reads the first element of an empty array.
@TLAModel
struct ArrayReadOutsideDomainMachine {
    private(set) var sequence: [Int] = []
    private(set) var result = 0

    @Action mutating func read() { result = sequence[0] }
}

/// Removes at `position` and keeps `position + 1` elements. Position 2 is past the end of `[4, 5]`.
@TLAModel
struct SequenceEditBoundsMachine {
    private(set) var row: [Int] = [4, 5]
    private(set) var position: Int = #anyOf(1...2)

    @Action mutating func remove() { row.remove(at: position) }

    @Action mutating func prefix() { row = row.prefix(length: position + 1) }
}

/// `readHead` reads the first element of an empty array.
@TLAModel
struct EmptySequenceReadMachine {
    private(set) var sequence: [Int] = []
    private(set) var head = 0

    @Action mutating func readHead() { head = sequence[0] }
}

/// Filters, maps and searches the configured input with `1 % element`, which divides by a zero element.
@TLAModel
struct ArrayPredicateSearchMachine {
    package let input: [Int]

    private(set) var values: [Int]
    private(set) var found = false
    private(set) var kept: [Int] = []
    private(set) var matches: [Bool] = []

    init(input: [Int]) {
        self.input = input
        values = input
    }

    @Action mutating func filter() { kept = values.filter { divisor in 1 % divisor == 0 } }

    @Action mutating func map() {
        matches = values.filter { value in value != 2 }.map { value in 1 % value == 0 }
    }

    @Action mutating func search() { found = values.contains { divisor in 1 % divisor == 0 } }
}

/// Folds `values` from the left with `reduce` and from the right with `foldRight`.
@TLAModel
struct SequenceDirectionMachine {
    private(set) var values: [Int] = [1, 2, 3]
    private(set) var result = 0

    @Action mutating func subtractLeft() { result = values.reduce(10) { accumulated, item in accumulated - item } }

    @Action mutating func subtractRight() { result = values.foldRight(10) { item, accumulated in item - accumulated } }

    @Action mutating func prepareOverflow() { values = [Int.max, 1, -1] }

    @Action mutating func prepareReversedOverflow() { values = [-1, 1, Int.max] }

    @Action mutating func sumLeft() { result = values.reduce(0) { sum, item in sum + item } }

    @Action mutating func sumRight() { result = values.foldRight(0) { item, sum in item + sum } }
}

/// A remainder fold reaches a zero accumulator in one direction only.
@TLAModel
struct SequenceModuloDirectionMachine {
    private(set) var values: [Int] = [1, 2, 3]
    private(set) var result = -1

    @Action mutating func prepareForward() { values = [2, 3, 4] }

    @Action mutating func prepareBackward() { values = [4, 3, 2] }

    @Action mutating func foldLeft() { result = values.reduce(3) { accumulated, item in item % accumulated } }

    @Action mutating func foldRight() { result = values.foldRight(3) { item, accumulated in item % accumulated } }
}

/// The two traversals of `[true, false]` give different results.
@TLAModel
struct FlagFoldMachine {
    private(set) var flags: [Bool] = [true, false]
    private(set) var forward = false
    private(set) var backward = false
    private(set) var finished = false

    @Action mutating func scan() throws {
        try #when(!finished)
        forward = flags.reduce(false) { seen, flag in !seen && flag }
        backward = flags.foldRight(false) { flag, seen in !seen && flag }
        finished = true
    }

    @TLAName("Directions") @Invariant var directions: Bool { !finished || (!forward && backward) }
}

/// A remainder fold over the configured input, once direct and once through a local.
@TLAModel
struct CheckedSequenceFoldMachine {
    let input: [Int]

    private(set) var values: [Int]
    private(set) var result = 0

    init(input: [Int]) {
        self.input = input
        values = input
    }

    @Action mutating func direct() throws {
        try #when(result == 0)
        result = values.foldRight(3) { item, accumulated in item % accumulated }
    }

    @Action mutating func captured() throws {
        try #when(result == 0)
        let folded = values.foldRight(3) { item, accumulated in item % accumulated }
        result = folded
    }

    @TLAName("CorrectFold") @Invariant var correctFold: Bool { result == 0 || result == 1 }
}
