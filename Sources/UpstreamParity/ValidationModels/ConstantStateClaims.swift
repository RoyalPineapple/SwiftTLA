import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConstantStateClaims {
    package let enabled: Bool
    private(set) package var value = 0

    @TLAName("Loop") @Process private static func loop() async throws {
        while true { try await stay() }
    }

    @TLAName("stay") @Step private func stay() {}

    @Invariant var trueInvariant: Bool { true }
    @Invariant var falseInvariant: Bool { false }
    @Reachable var initialWitness: Bool { true }
    @Reachable var absentWitness: Bool { false }
    @Reachable var configuredWitness: Bool { enabled }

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
