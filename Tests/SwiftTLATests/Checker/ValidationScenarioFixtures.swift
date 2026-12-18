import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScenarioExpectations {
    @TLADomain(IntRange(1, through: 2)) let limit: Int

    private(set) var value: Int = 0

    @Action("advance") mutating func advance() throws {
        try require(value < limit)
        value += 1
    }

    @Invariant("Bounded") var bounded: Bool { value <= limit }
    @Reachable("BeyondLimit") var beyondLimit: Bool { value > limit }

    /// The goal is expected to stay unreachable, and the counter to stop at its limit.
    static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("expectedUnreachableGoal", label: "Expected unreachable goal", configuration: try .init(limit: 2),
                 checking: [.Bounded], expectingViolations: [.BeyondLimit], deadlock: .violated)
        ]
    }
}
