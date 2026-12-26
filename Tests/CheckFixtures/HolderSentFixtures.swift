import SwiftTLA
import SwiftTLAMacros

/// Adds up the values its holder sends, one value per turn of its own process.
///
/// `sum(values:)` has no `@In`: only its holder calls it, so inside the holder it takes the values the holder
/// computes. The member keeps them as its own state across its turns.
@TLAModel
struct HeldSummer {
    @Outputs enum Output: Hashable, Sendable {
        case summed(total: Int)
    }

    private(set) var values: [Int] = []
    private(set) var total = 0
    private(set) var next = 0
    private(set) var busy = false

    @Action mutating func sum(values: [Int]) throws {
        try #when(!busy)
        self.values = values
        total = 0
        next = 0
        busy = true
    }

    @Process private static func run() async throws {
        while true {
            while try await add() {}
        }
    }

    /// Adds the next value. False when every value is added, after it answers.
    @Step private mutating func add() throws -> Bool {
        try #when(busy)
        if next == values.count {
            busy = false
            outputs.summed(total: total)
            return false
        }
        total += values[next]
        next += 1
        return true
    }
}

/// Sends its summer an array it computes: `[1]`, then `[1, 2]`, and starts again once both answers are back.
///
/// Hand-derived: 9 states and 9 moves. ask (sent [1]); add; answer (heard [1]); ask (sent [1, 2]); add; add;
/// answer (heard [1, 3]); restart, which leaves the summer holding [1, 2]; and ask from there, which reaches the
/// state after the first ask again. While the summer is busy, `ask` is refused by its `#when`.
@TLAModel
struct SumAsker {
    @Owned private(set) var summer = HeldSummer()
    private(set) var sent: [Int] = []
    private(set) var heard: [Int] = []

    @Action mutating func ask() throws {
        try #when(sent.count < 2)
        try summer.sum(values: sent + [sent.count + 1])
        sent.append(sent.count + 1)
    }

    @Action mutating func restart() throws {
        try #when(heard.count == 2)
        sent = []
        heard = []
    }

    @Outputs(of: \Self.summer)
    private mutating func summed(_ output: HeldSummer.Output) {
        switch output {
        case .summed(let total): heard.append(total)
        }
    }

    @Invariant var answersFollowAsks: Bool { heard.count <= sent.count }
}

/// Review case F1: a model that holds a member and is itself held. The macro reads `Mid` without its members, so the
/// refusal of a check of `Mid` alone must come from the same reading that gives `put` no values.
@TLAModel
struct SentLeaf {
    private(set) var on = false

    @Action mutating func toggle() throws { on = !on }
}

@TLAModel
struct SentMid {
    @Owned private(set) var leaf = SentLeaf()
    private(set) var last = 0

    @Action mutating func put(_ value: Int) throws { last = value }

    @Action mutating func flip() throws { try leaf.toggle() }

    @Invariant var small: Bool { last < 3 }
}

/// Sends 1, 2, 3: the third breaks `mid.small` (TLC: violated after 4 states).
@TLAModel
struct SentTop {
    @Owned private(set) var mid = SentMid()
    private(set) var sent = 0

    @Action mutating func tick() throws {
        try #when(sent < 3)
        try mid.put(sent + 1)
        sent += 1
    }
}
