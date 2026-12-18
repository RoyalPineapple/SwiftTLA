import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConstantStateClaims {
    package let enabled: Bool
    private(set) package var value = 0

    @Process("Loop") private static func loop() async throws {
        while true { try await stay() }
    }

    @TLAName("stay") private func stay() {}

    @Invariant("trueInvariant") var trueInvariant: Bool { true }
    @Invariant("falseInvariant") var falseInvariant: Bool { false }
    @Reachable("initialWitness") var initialWitness: Bool { true }
    @Reachable("absentWitness") var absentWitness: Bool { false }
    @Reachable("configuredWitness") var configuredWitness: Bool { enabled }

    package static func scenarios() -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("Enabled", configuration: .init(enabled: true), checking: properties,
                expectingViolations: [.falseInvariant, .absentWitness]),
            .run("Disabled", configuration: .init(enabled: false), checking: properties,
                expectingViolations: [.falseInvariant, .absentWitness, .configuredWitness])
        ]
    }
}
