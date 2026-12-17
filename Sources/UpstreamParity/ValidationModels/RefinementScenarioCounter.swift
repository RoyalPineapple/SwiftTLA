import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "UnitCounter")
package struct RefinementUnitCounter {
    package var value = 0

    @Action("advance") mutating func advance() throws {
        try require(value < 2)
        value += 1
    }
}

@TLAModel
package struct RefinementScenarioCounter {
    @TLADomain(IntRange(1, through: 2)) package let stride: Int
    package var count = 0

    @Process("Loop") mutating func loop() async throws {
        while true { try await advance() }
    }

    @TLAName("advance") mutating func advance() throws {
        try require(count < 2)
        count += stride
    }

    @Invariant("bounded") var bounded: Bool { count <= 3 }

    @Refinement("UnitSteps") @TLAName(label: "Unit-step behavior")
    var unitSteps: RefinementUnitCounter.State { .init(value: count) }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("unitSteps", label: "Unit steps", configuration: try .init(stride: 1),
                 checking: properties, deadlock: .violated),
            .run("skippedStep", label: "Skipped step", configuration: try .init(stride: 2),
                 checking: properties, expectingViolations: [.UnitSteps], deadlock: .violated)
        ]
    }
}
