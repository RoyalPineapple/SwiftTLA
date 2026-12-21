import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScenarioExpectations {
    let limit: Int

    private(set) var value: Int = 0

    @Action mutating func advance() throws {
        try #when(value < limit)
        value += 1
    }

    @TLAName("Bounded") @Invariant var bounded: Bool { value <= limit }
    @TLAName("BeyondLimit") @Reachable var beyondLimit: Bool { value > limit }
}

extension ScenarioExpectations {
    /// The goal is expected to stay unreachable, and the counter to stop at its limit.
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("expectedUnreachableGoal", label: "Expected unreachable goal", configuration: .init(limit: 2),
                 checking: [.Bounded], expectingViolations: [.BeyondLimit], deadlock: .violated)
        ]
    }
}
