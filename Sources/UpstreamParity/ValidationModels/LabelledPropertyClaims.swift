import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct LabelledPropertyClaims {
    private(set) package var value = 0

    @TLAName("Loop") @Process private static func loop() async throws {
        while true { try await stay() }
    }

    @TLAName("stay") @Step private func stay() {}

    @Invariant @TLAName(label: "Safety / progress") var safe: Bool { value == 1 }
    @Reachable @TLAName(label: "Safety / progress") var reachable: Bool { value == 0 }
    @Temporal @TLAName(label: "Safety / progress") var always: TemporalProperty { .always(value == 0) }
    @Temporal @TLAName(label: "Safety / progress") var eventually: TemporalProperty { .eventually(value == 1) }
    @Temporal @TLAName(label: "Safety / progress") var recurring: TemporalProperty { .alwaysEventually(value == 0) }
    @Temporal @TLAName(label: "Safety / progress") var stable: TemporalProperty { .eventuallyAlways(value == 0) }
    @Temporal @TLAName(label: "Safety / progress") var response: TemporalProperty { .leadsTo(value == 0, value == 0) }
}

extension LabelledPropertyClaims {
    package static func scenarios() -> [CheckRequest<Machine>] {
        [
            .init("All", label: "Shared scenario", checking: Set(Machine.Property.allCases), expectingViolations: [.safe, .eventually]),
            .init("Selected", label: "Shared scenario", checking: [.reachable, .always])
        ]
    }
}
