import SwiftTLA
import SwiftTLAMacros

/// `init` divides by the divisor the model starts from. `#anyOf([0, 1])` lists 0 first, so the start with divisor 0 fails
/// in `init`, and the start with divisor 1 is a good state. A step and a claim from that state must not run `init` again:
/// with every choice at its first value, `init` would divide by zero.
@TLAModel
struct DividingStartModel {
    private(set) var divisor: Int = #anyOf([0, 1])
    private(set) var quotient: Int
    private(set) var steps = 0

    init() { quotient = 1 / divisor }

    @Action mutating func step() throws {
        try #when(steps < 1)
        steps += 1
    }

    @Invariant var quotientIsOne: Bool { quotient == 1 }
}

/// The same start in a process with a field its steps write: the machine loads the field and where the process
/// stands, and runs nothing of `init`.
@TLAModel
struct DividingStartProcessModel {
    private(set) var divisor: Int = #anyOf([0, 1])
    private(set) var quotient: Int
    private(set) var visits: Int

    init() {
        quotient = 1 / divisor
        visits = 0
    }

    @Process private static func run() async throws {
        try await arrive()
        try await depart()
    }

    @Step private mutating func arrive() { visits += 1 }

    @Step private mutating func depart() { visits += 1 }

    @Invariant var quotientIsOne: Bool { quotient == 1 }

    @Invariant var visitsFollowPosition: Bool { visits == 2 || position != .finished }
}

@TLAModel
struct ChosenStartRecord {
    struct Entry: Hashable, Sendable {
        let key: Int
    }

    let keys: Set<Int>
    private(set) var order: Int
    private(set) var entry: Entry

    init(keys: Set<Int>) {
        self.keys = keys
        order = #anyOf([2, 1])
        entry = Entry(key: #choose(from: keys) { $0 > 1 })
    }

    @Action mutating func clear() { order = 0 }
}

@TLAModel
struct CheckedOfferStart {
    let order: [Int]
    private(set) var prefix: Int
    private(set) var value: Int

    init(order: [Int]) {
        self.order = order
        prefix = #anyOf(order)
        value = #anyOf([prefix + 9_223_372_036_854_775_807])
    }

    @Action mutating func clear() throws {
        try #when(value > 0)
        value = 0
    }
}

@TLAModel
struct DependentEmptyStart {
    private(set) var bound: Int
    private(set) var value: Int

    init() {
        bound = #anyOf([0, 2, 1])
        value = #anyOf(0..<bound)
    }

    @Action mutating func clear() throws {
        try #when(value > 0)
        value = 0
    }
}

/// One declaration default and one explicit assignment, both of which would
/// evaluate the same trapping leaf if a load ran even part of the initializer.
@TLAModel
struct MissingStartPair {
    @TLAModel
    struct MissingStartElement {
        private var value: Int = [13][1]
        func storedValue() -> Int { value }
        @Action mutating func clear() { value = 0 }
        @Invariant var nonnegative: Bool { value >= 0 }
    }

    @Owned private(set) var first = MissingStartElement()
    @Owned private(set) var second: MissingStartElement

    init() { second = MissingStartElement() }
}
