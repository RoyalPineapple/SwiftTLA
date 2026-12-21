import SwiftTLA
import SwiftTLAMacros

@TLAName("UnitCounter") @TLAModel
package struct RefinementUnitCounter {
    private(set) package var value = 0

    @Action mutating func advance() throws {
        try #when(value < 2)
        value += 1
    }
}

@TLAModel
package struct RefinementScenarioCounter {
    package let stride: Int
    private(set) package var count = 0

    @TLAName("Loop") @Process private static func loop() async throws {
        while true { try await advance() }
    }

    @TLAName("advance") @Step private mutating func advance() throws {
        try #when(count < 2)
        count += stride
    }

    @Invariant var bounded: Bool { count <= 3 }

    @TLAName("UnitSteps") @Refinement @TLAName(label: "Unit-step behavior")
    var unitSteps: RefinementUnitCounter { RefinementUnitCounter(value: count) }
}

extension RefinementScenarioCounter {
    package static func scenarios() throws -> [CheckRequest<Machine>] {
        let properties = Set(Machine.Property.allCases)
        return [
            .init("unitSteps", label: "Unit steps", configuration: .init(stride: 1),
                 checking: properties, deadlock: .violated),
            .init("skippedStep", label: "Skipped step", configuration: .init(stride: 2),
                 checking: properties, expectingViolations: [.UnitSteps], deadlock: .violated)
        ]
    }
}
