import SwiftTLA
import SwiftTLAMacros

/// `phase` alternates while `history` counts the steps. The views are declared in this order so that `quotient`
/// is `__SwiftTLAView0` in the export.
@TLAModel
struct ViewIdentityCounter {
    private(set) var phase: Int = 0
    private(set) var history: Int = 0

    @Action("advance") mutating func advance() throws {
        try require(history < 2)
        phase = phase == 0 ? 1 : 0
        history += 1
    }

    @StateView("quotient") var quotient: Int { phase }
    @StateView("levelSensitive") var levelSensitive: Pair<Int, Int> { Pair(first: phase, second: Checking.level) }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("quotient", checking: [], view: .quotient),
            .run("levelSensitive", checking: [], view: .levelSensitive)
        ]
    }
}
