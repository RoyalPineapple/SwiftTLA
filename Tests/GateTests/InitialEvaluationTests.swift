import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct InitialEvaluationTests {
    @Test func aFailedBranchDoesNotMaskAValidSibling() throws {
        let model = try GateTests.model("""
            @TLAModel struct Divide {
                private(set) var divisor: Int = #anyOf(Set([0, 1]))
                private(set) var quotient: Int
                init() { quotient = 1 / divisor }
            }
            """)
        let exported = try model.exportedForComparison()
        let probe = try #require(exported.initialProbe)
        #expect(exported.tla.contains("\\E initial_divisor"))
        #expect(exported.tla.contains("divisor /= 0"))
        #expect(!exported.tla.contains("Assert("))
        #expect(probe.tla.contains("EXTENDS Divide"))
        #expect(probe.tla.contains("ASSUME ~__SwiftTLAAnyInitialEvaluationFailure"))
        #expect(probe.tla.contains("FALSE /\\ Init"))
        #expect(!probe.configuration.contains("INVARIANT"))
        #expect(probe.configuration.contains("CHECK_DEADLOCK FALSE"))
        let ordinary = try model.exported()
        #expect(ordinary.initialProbe == nil)
        #expect(ordinary.tla.contains("Assert("))
    }

    @Test func aProbeReusesConfiguredValuesAndSkipsTheGraph() throws {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                let limit: Int
                private(set) var count: Int
                init(limit: Int) { self.limit = limit; count = limit + 1 }
            }
            """, file: "Counter.swift", values: ["limit": "2"])
        let exported = try #require(result.models.first).exportedForComparison()
        let probe = try #require(exported.initialProbe)
        #expect(probe.configuration.contains("CONSTANT limit = 2"))
        #expect(probe.configuration.contains("INIT Counter__InitialFailureCheck__ProbeInit"))
        #expect(probe.configuration.contains("NEXT Counter__InitialFailureCheck__ProbeNext"))
        #expect(!probe.configuration.contains("SPECIFICATION"))
    }

    @Test func aLiteralStartNeedsNoProbe() throws {
        let model = try GateTests.model("@TLAModel struct Simple { private(set) var value = 0 }")
        #expect(try model.exportedForComparison().initialProbe == nil)
    }
}
