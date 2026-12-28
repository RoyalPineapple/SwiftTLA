import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LinkedKeywordService {
    private(set) var consumed = 0

    @TLAName("RecordSample")
    @Action mutating func `switch`(@In(1...2) _ `amount`: Int, @In(3...4) by renamed: Int) -> Int {
        consumed += `amount` + renamed
        return consumed
    }
}

@TLAModel
struct LinkedKeywordCaller {
    @Linked var endpoint = LinkedKeywordService()
    private(set) var recorded = 0
    private(set) var answered = false

    @Process private mutating func read() async throws {
        recorded = try await endpoint.`switch`(2, by: 4)
        answered = true
    }

    @Invariant var consistent: Bool { answered ? recorded == 6 : recorded == 0 }
}

@TLAModel
struct GuardedReplyService {
    private(set) var left = 1

    @Action mutating func reserve() -> Bool {
        let had = left > 0
        if had { left -= 1 }
        return had
    }
}

/// The macro cannot see that `reserve` answers a `Bool`. The guard alone says so.
@TLAModel
struct GuardedReplyCaller {
    @Linked var inventory = GuardedReplyService()
    private(set) var orders = 0

    @Process private mutating func buy() async throws {
        while true {
            let reserved = try await inventory.reserve()
            guard reserved else { return }
            try await finish()
        }
    }

    @Step private mutating func finish() { orders += 1 }

    @Invariant var ordersWhatWasReserved: Bool { orders <= 1 }
    @Reachable var ordered: Bool { orders == 1 }
}
