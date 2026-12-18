import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct LabelledPropertyClaims {
    private(set) package var value = 0

    @Process("Loop") private static func loop() async throws {
        while true { try await stay() }
    }

    @TLAName("stay") private func stay() {}

    @Invariant("safe") @TLAName(label: "Safety / progress") var safe: Bool { value == 1 }
    @Reachable("reachable") @TLAName(label: "Safety / progress") var reachable: Bool { value == 0 }
    @Temporal("always") @TLAName(label: "Safety / progress") var always: TemporalProperty { .always(value == 0) }
    @Temporal("eventually") @TLAName(label: "Safety / progress") var eventually: TemporalProperty { .eventually(value == 1) }
    @Temporal("recurring") @TLAName(label: "Safety / progress") var recurring: TemporalProperty { .alwaysEventually(value == 0) }
    @Temporal("stable") @TLAName(label: "Safety / progress") var stable: TemporalProperty { .eventuallyAlways(value == 0) }
    @Temporal("response") @TLAName(label: "Safety / progress") var response: TemporalProperty { .leadsTo(value == 0, value == 0) }

    package static func scenarios() -> [Machine.ValidationScenario] {
        [
            .run("All", label: "Shared scenario", checking: Set(Machine.Property.allCases), expectingViolations: [.safe, .eventually]),
            .run("Selected", label: "Shared scenario", checking: [.reachable, .always])
        ]
    }
}
