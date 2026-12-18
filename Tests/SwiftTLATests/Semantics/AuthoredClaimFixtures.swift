import SwiftTLA
import SwiftTLAMacros

/// `bump` counts up to three. Both claims call a private helper method of the struct, so the machine checks them by
/// running the author's own code. `BelowThree` fails at three.
@TLAModel
struct AuthoredClaimCounter {
    private(set) var count = 0

    @TLAName("Bump") @Action mutating func bump() throws {
        try require(count < 3)
        count += 1
    }

    @TLAName("BelowThree") @Invariant var belowThree: Bool { isBelow(3) }

    @TLAName("ReachesTwo") @Reachable var reachesTwo: Bool { !isBelow(2) }

    private func isBelow(_ limit: Int) -> Bool { count < limit }
}

/// One process counts to two and finishes. Its claims read `position`, so the machine must load where the process
/// stands into the author's struct before it reads a claim. `NeverFinished` fails once the process finishes.
@TLAModel
struct AuthoredClaimProcess {
    private(set) var count = 0

    @Process
    private static func run() async throws {
        while try await tick() {}
    }

    @Step private mutating func tick() -> Bool {
        let more = count < 2
        if more { count += 1 }
        return more
    }

    @TLAName("NeverFinished") @Invariant var neverFinished: Bool { position != .finished }

    @TLAName("Finished") @Reachable var finished: Bool { position == .finished && count == 2 }
}
