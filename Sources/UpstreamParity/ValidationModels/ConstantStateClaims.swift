import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConstantStateClaims {
    package let enabled: Bool
    package var value = 0

    @Process("Loop") mutating func loop() async {
        while true { await stay() }
    }

    @TLAName("stay") func stay() {}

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
