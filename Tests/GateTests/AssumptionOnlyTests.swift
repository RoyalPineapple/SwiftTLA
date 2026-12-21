import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct AssumptionOnlyTests {
    @Test func aModuleWithoutStateChecksAssumptionsWithoutStartingASearch() throws {
        let result = Gate.check(source: """
            @TLAModel struct Inputs {
                let count: Int
                @Assumption var valid: Bool { count > 0 }
            }
            """, file: "Inputs.swift", values: ["count": "2"])
        let module = try #require(result.models.first).exported()
        #expect(module.configuration == "CONSTANT count = 2\n")
        #expect(module.tla.contains("ASSUME valid"))
        for operatorName in ["vars", "Init", "Next", "Spec", "TypeOK"] {
            #expect(!module.tla.contains("\(operatorName) =="))
        }
        #expect(throws: ExportedConfiguration.SelectionError.self) {
            _ = try module.checks.selecting([], checkDeadlock: true)
        }
    }

    @Test func comparisonObservationsRetainBothTheValueAndTheResult() throws {
        let model = try GateTests.model("""
            @TLAModel struct Report {
                @Assumption var printed: Bool {
                    TLCComparison.record("entry") && TLCComparison.record(7, returning: 2) == 2
                }
            }
            """)
        let module = try model.exported()
        #expect(module.tla.contains("PrintT(\"entry\")"))
        #expect(module.tla.contains("Print(7, 2) = 2"))
        #expect(module.tla.contains("EXTENDS Integers, TLC"))
        #expect(module.configuration.isEmpty)
    }

    @Test func comparisonObservationsAreConfinedToAssumptionModules() {
        let result = Gate.check(source: """
            @TLAModel struct Device {
                private(set) var count = 0
                @Assumption var logged: Bool { TLCComparison.record(1) }
                @Action mutating func tick() { count += 1 }
            }
            """, file: "Device.swift")
        #expect(!result.diagnostics.isEmpty)
    }
}
