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

/// The rule's participant is the action's second parameter, of another type than the first, which `@In` narrows.
@TLAModel
struct FairHandOff {
    enum Client: CaseIterable, Sendable { case left, right }

    private(set) var done: [Client: Bool] = [.left: false, .right: false]

    @Action mutating func hand(@In([false]) urgent: Bool, to: Client) { done[to] = true }

    @Fairness func progress(to: Client) -> FairnessRule<Action> {
        .weak(.hand, on: done[to]!)
    }
}

/// The rule is a promise for two of the three clients only.
@TLAModel
struct FairTwoClients {
    enum Client: CaseIterable, Sendable { case left, right, middle }

    private(set) var done: [Client: Bool] = [.left: false, .right: false, .middle: false]

    @Action mutating func hand(to: Client) { done[to] = true }

    @Fairness func progress(@In([Client.left, Client.right]) to: Client) -> FairnessRule<Action> {
        .weak(.hand, on: done[to]!)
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
