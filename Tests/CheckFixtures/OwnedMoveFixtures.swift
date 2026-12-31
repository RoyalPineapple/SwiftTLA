import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct MoveStock {
    private(set) var left = 1

    @Action mutating func take() throws(Refusal) {
        try #when(left > 0)
        left -= 1
    }
}

/// Only the child changes. Neither predicate holds on an equal pair.
@TLAModel
struct MoveRoom {
    @Owned private(set) var stock = MoveStock()

    @Action mutating func waitHere() {}
    @Action mutating func deliver() throws(Refusal) { try stock.take() }

    @TLAName("SingleItem")
    @Invariant var consumesOne: Bool { previous.stock.left == stock.left + 1 }
    @Invariant var consumesTwo: Bool { previous.stock.left == stock.left + 2 }
    private func tookOne(from before: Int) -> Bool { before == stock.left + 1 }
    @Invariant var boundPair: Bool { tookOne(from: previous.stock.left) }
    @Reachable var emptied: Bool { stock.left == 0 }
}

/// Probing this member's unrelated process at either endpoint reports a failing assertion.
@TLAModel
struct MoveReadiness {
    @Owned private(set) var stock = MoveStock()
    @Owned private(set) var other = MoveReadinessProbe()

    @Action mutating func deliver() throws(Refusal) { try stock.take() }
    @Invariant var consumesOne: Bool { previous.stock.left == stock.left + 1 }
}

@TLAModel
struct MoveReadinessProbe {
    private(set) var finished = false

    @Process private static func run() async throws {
        try await finish()
    }

    @Step private mutating func finish() {
        assert(finished)
        finished = true
    }
}

/// Posting changes only the wire. Comparing just the two visible owners would
/// skip the move and incorrectly satisfy this claim.
@TLAModel
struct MixedMoveRoom {
    @Owned private(set) var stock = MoveStock()
    @Linked var sink = SingleSlotSink()

    @Action mutating func post() throws { try $sink.send(.put) }

    private func tookOne(from before: Int) -> Bool { before == stock.left + 1 }
    @Invariant var consumed: Bool { tookOne(from: self.previous.stock.left) }
}

@TLAModel
struct ShadowedReply {
    enum Reply: Hashable, Sendable { case answer(items: [Int]), idle }

    @Owned private(set) var stock = MoveStock()
    private(set) var count = 0
    private(set) var reply = Reply.idle

    @Action mutating func answer() throws(Refusal) {
        try stock.take()
        count += 1
        reply = .answer(items: [7])
    }

    @Invariant var oneAnswer: Bool {
        if case .answer(let previous) = reply {
            return previous.count == 1 && count == self.previous.count + 1
        }
        return false
    }

    @Temporal var neverEntersTwo: TemporalProperty {
        .alwaysStep(on: [count].allSatisfy { item in
            let count = item + 1
            return count == 2
        }) { before, after in before && !after }
    }
}
