import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AssumptionOnlyFixture: Sendable {
    @TLADomain(IntRange(0, through: 3)) let limit: Int

    @Assumption var even: Bool { limit % 2 == 0 }

    static func scenarios() throws -> [ValidationScenario] {
        [
            .init(name: "even", displayName: "Even value", configuration: try .init(limit: 2)),
            .init(name: "odd", displayName: "Odd value", configuration: try .init(limit: 3))
        ]
    }
}

/// Each configuration takes one branch of the assumption, so each run prints only that branch's value.
@TLAModel
struct PrintedAssumptionFixture: Sendable {
    @TLADomain(IntRange(0, through: 3)) let limit: Int

    @Assumption var printed: Bool {
        (limit == 2 && printValue(limit)) || printValue("No solution", returning: limit) == 3
    }

    static func scenarios() throws -> [ValidationScenario] {
        [
            .init(name: "solution", configuration: try .init(limit: 2)),
            .init(name: "fallback", configuration: try .init(limit: 3))
        ]
    }
}
