import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// One claim of each kind, each named by its Swift property.
@TLAModel(named: "QualifiedPropertyClaims")
struct QualifiedPropertyClaims {
    private(set) var value: Int = 0

    @Process("loop", label: "Loop")
    private static func run() async throws {
        try await stay()
    }

    // The step changes nothing: `value` stays 0, so every claim holds.
    @Step private mutating func stay() throws {
        try #when(true)
    }

    @Invariant var safe: Bool { value == 0 }
    @Reachable var reachable: Bool { value == 0 }
    @Temporal var always: TemporalProperty { .always(value == 0) }
    @Temporal var eventually: TemporalProperty { .eventually(value == 0) }
    @Temporal var recurring: TemporalProperty { .alwaysEventually(value == 0) }
    @Temporal var stable: TemporalProperty { .eventuallyAlways(value == 0) }
    @Temporal var response: TemporalProperty { .leadsTo(value == 0, value == 0) }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("all", label: "All", checking: Set(Machine.Property.allCases))]
    }
}
