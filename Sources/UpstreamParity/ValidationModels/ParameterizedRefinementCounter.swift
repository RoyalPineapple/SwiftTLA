import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ParameterizedAbstractCounter {
    @TLAName("Limit") package let limit: Int
    private(set) package var abstractValue: Int

    init(limit: Int) {
        self.limit = limit
        abstractValue = limit
    }

    @Action("advance") mutating func advance() throws {
        try require(abstractValue < limit + 1)
        abstractValue += 1
    }
}

@TLAModel
package struct ParameterizedRefinementCounter {
    @TLADomain(IntRange(1, through: 2)) package let limit: Int
    private(set) package var count: Int

    init(limit: Int) {
        self.limit = limit
        count = limit + 1
    }

    @Action("advance") mutating func advance() throws {
        try require(count < limit + 2)
        count += 1
    }

    @Refinement("Refines") var target: (
        configuration: ParameterizedAbstractCounter.Configuration, state: ParameterizedAbstractCounter.State
    ) {
        (configuration: .init(limit: limit + 1), state: .init(abstractValue: count))
    }
}

extension ParameterizedRefinementCounter {
    package static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("limitOne", label: "Limit one", configuration: try .init(limit: 1), checking: [.Refines], deadlock: .violated),
            .run("limitTwo", label: "Limit two", configuration: try .init(limit: 2), checking: [.Refines], deadlock: .violated)
        ]
    }
}
