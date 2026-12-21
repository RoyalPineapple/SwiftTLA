import Foundation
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
        let probe = try #require(exported.initialProbe())
        #expect(exported.tla.contains("\\E initial_divisor"))
        #expect(exported.tla.contains("divisor /= 0"))
        #expect(!exported.tla.contains("Assert("))
        #expect(probe.tla.contains("EXTENDS Divide"))
        #expect(probe.tla.contains("ASSUME ~__SwiftTLAAnyInitialEvaluationFailure"))
        #expect(probe.tla.contains("FALSE /\\ Init"))
        #expect(!probe.configuration.contains("INVARIANT"))
        #expect(probe.configuration.contains("CHECK_DEADLOCK FALSE"))
        let ordinary = try model.exported()
        #expect(ordinary.initialProbe() == nil)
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
        let probe = try #require(exported.initialProbe())
        #expect(probe.configuration.contains("CONSTANT limit = 2"))
        #expect(probe.configuration.contains("INIT Counter__InitialFailureCheck__ProbeInit"))
        #expect(probe.configuration.contains("NEXT Counter__InitialFailureCheck__ProbeNext"))
        #expect(!probe.configuration.contains("SPECIFICATION"))
    }

    @Test func aNestedFailureRecordsTheFirstReachedOperationAndTheSavedPrefix() throws {
        let model = try GateTests.model("""
            @TLAModel struct Overflow {
                private(set) var z = 9_223_372_036_854_775_807
                private(set) var a = 1
                private(set) var output: Int
                init() { output = (z + a) * (z - a) }
            }
            """)
        let exported = try model.exportedForComparison()
        let record = try #require(exported.tla.split(separator: "\n").first { $0.hasPrefix("__SwiftTLASelectedInitialFailureRecord ==") })
        #expect(record.contains("site |-> 2"))
        #expect(record.contains("IF __SwiftIntCanAdd(initial_z"))
        #expect(record.contains("__SwiftIntCanSubtract(initial_z"))
        #expect(record.contains("THEN <<\"integerOverflow.multiplication\", <<__SwiftIntAdd(initial_z"))
        #expect(record.contains("ELSE IF __SwiftIntCanAdd(initial_z"))
        #expect(record.contains("THEN <<\"integerOverflow.subtraction\", <<initial_z"))
        #expect(record.contains("ELSE <<\"integerOverflow.addition\", <<initial_z"))
        let a = try #require(record.range(of: "name |-> \"a\""))
        let z = try #require(record.range(of: "name |-> \"z\""))
        #expect(a.lowerBound < z.lowerBound)
        let recording = try #require(exported.initialProbe(capturingRecord: true))
        #expect(recording.tla.contains("PrintT(__SwiftTLASelectedInitialFailureRecord) /\\ ~__SwiftTLAAnyInitialEvaluationFailure"))
        #expect(recording.tla.contains("SwiftTLA configured integers: int64-v1"))
    }

    @Test func anUnreportedTrapCannotBePresentedAsAnOverflow() throws {
        let model = try GateTests.model("""
            @TLAModel struct Mixed {
                private(set) var divisor = 0
                private(set) var result: Int
                init() { result = [1][divisor - 1] + 1 }
            }
            """)
        let exported = try model.exportedForComparison()
        #expect(exported.initialProbe() != nil)
        #expect(exported.initialProbe(capturingRecord: true) == nil)
        #expect(!exported.tla.contains("__SwiftTLASelectedInitialFailureRecord"))
        #expect(!exported.tla.contains("__SwiftTLAInitialFailureEvents"))
    }

    @Test func aLiteralStartNeedsNoProbe() throws {
        let model = try GateTests.model("@TLAModel struct Simple { private(set) var value = 0 }")
        #expect(try model.exportedForComparison().initialProbe() == nil)
    }
}
