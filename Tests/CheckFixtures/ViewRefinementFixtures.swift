import SwiftTLA
import SwiftTLAMacros

/// `phase` alternates while `history` counts up to `limit`. `History` maps `history` onto the target's value, which
/// can step only from 0 to 1; `ScaledHistory` maps twice `history`, which no target step matches.
@TLAModel
struct RefinementViewWalk {
    let limit: Int
    let includeTerminalStart: Bool

    private(set) var phase: Int = 0
    private(set) var history: Int

    init(limit: Int, includeTerminalStart: Bool) {
        self.limit = limit
        self.includeTerminalStart = includeTerminalStart
        history = #anyOf(includeTerminalStart ? Set<Int>([0, 2]) : Set<Int>([0]))
    }

    @Action mutating func advance() throws {
        try #when(history < limit)
        phase = 1 - phase
        history += 1
    }

    @TLAName("History") @Refinement(behavior: .initialAndNext)
    var abstract: FairRefinementTarget { FairRefinementTarget(N: 1, value: history) }

    @TLAName("ScaledHistory") @Refinement(behavior: .initialAndNext)
    var scaled: FairRefinementTarget { FairRefinementTarget(N: 1, value: 2 * history) }

    @StateView var phaseOnly: Int { phase }
    @StateView var byHistory: Int { history }
}
