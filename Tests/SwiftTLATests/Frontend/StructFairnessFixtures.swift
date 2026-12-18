import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct FairGroup {
    @TLADomain(Set<Set<Int>>([Set<Int>([1, 2])])) let seats: Set<Int>
    private(set) var value = 0

    @Action("Take")
    mutating func take(@In(\Self.seats) seat: Int, active: Bool) {
        value = active ? seat : 0
    }

    @Action("Drop")
    mutating func drop(@In(\Self.seats) seat: Int) throws {
        try require(value == seat)
        value = 0
    }

    @Fairness func progress(@In(\Self.seats) seat: Int) -> FairnessRule<Action> {
        .strong(anyOf: [.take(seat: seat), .drop(seat: seat)])
    }

    @Fairness var onlyTake: FairnessRule<Action> { .excluding([.drop]) }
    @Fairness var combined: FairnessRule<Action> { .weak(anyOf: [.take, .drop]) }
}

@TLAModel
struct FairProjection {
    enum Client: CaseIterable, Sendable { case left, right }

    private(set) var done: [Client: Bool] = [.left: false, .right: false]
    private(set) var crashed = false

    @Action("Return") mutating func giveBack(client: Client) { done[client] = true }
    @Action("Crash") mutating func crash() {
        done[.right] = true
        crashed = true
    }

    @Fairness func progress(client: Client) -> FairnessRule<Action> {
        .weak(.giveBack, on: done[client]!)
    }

    @Fairness var normalStep: FairnessRule<Action> {
        .weak(.next, on: done, preserving: crashed)
    }
}
