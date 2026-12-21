import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct FairGroup {
    let seats: Set<Int>
    private(set) var value = 0

    @TLAName("Take") @Action
    mutating func take(@In(\Self.seats) seat: Int, active: Bool) {
        value = active ? seat : 0
    }

    @TLAName("Drop") @Action
    mutating func drop(@In(\Self.seats) seat: Int) throws {
        try #when(value == seat)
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

    @TLAName("Return") @Action mutating func giveBack(client: Client) { done[client] = true }
    @TLAName("Crash") @Action mutating func crash() {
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

@TLAModel
struct FairStep {
    private(set) var value = 0

    @Process private static func run(@In(1...2) id: Int) async throws {
        try await begin(id)
        try await end(id)
    }

    @Step private mutating func begin(_ id: Int) { value = id }
    @Step private mutating func end(_ id: Int) { value = id + 2 }

    @Fairness func progress(@In(1...2) id: Int) -> FairnessRule<Action> {
        .strong(anyOf: [.begin(process: id), .end(process: id)])
    }
}
