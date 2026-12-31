import UpstreamPorts
import Testing
import SwiftTLA
import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
@testable import UpstreamParity

struct SumSequenceSourceContractTests {
    @Test("Unbounded source model accepts selected sequences without fixture limits")
    func selectedInputsPreserveClaims() throws {
        let configuration = SumSequenceModel.Configuration(values: [-2, 1])
        for input in [[], [1, -2, 1], [-2, -2, 1]] {
            var machine = try SumSequenceModel(
                validating: .init(values: configuration.values, seq: input, sum: 0, n: 1), configuredWith: configuration)
            #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            for _ in 0...input.count {
                try machine.step(.accumulate)
                #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            }
            #expect(machine.seq == input)
            #expect(machine.sum == input.reduce(0, +))
            #expect(machine.n == input.count + 1)
        }
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try SumSequenceModel(
                validating: .init(values: configuration.values, seq: [3], sum: 0, n: 1), configuredWith: configuration)
        }
    }

    @Test("Source claims and unbounded parameter domain survive formal export")
    func exportsSourceClaims() throws {
        let configuration = SumSequenceModel.Configuration(values: [-2, 1])
        let file = projectURL("Examples/Sources/UpstreamPorts/LoopInvariance/SumSequence.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let checked = try #require(result.models.first { $0.name.swift == "SumSequenceModel" })
        let model = try checked.configured(with: configuration.formalParameters())
        #expect(model.hasUnboundedInitialDomain)
        let bundle = try model.exported()
        #expect(bundle.configuration.contains("CONSTANT Values <- __SwiftTLASetting0"))
        #expect(bundle.tla.contains("__SwiftTLASetting0 == {-2, 1}"))
        // A configuration field states no domain unless it carries `@In`, so `Values` is a CONSTANT without an ASSUME.
        #expect(bundle.tla.contains("CONSTANT Values"))
        #expect(!bundle.tla.contains("ASSUME Values"))
        #expect(bundle.tla.contains("Seq(Values)"))
        #expect(bundle.tla.contains("SubSeq("))
        #expect(bundle.tla.contains("RECURSIVE "))
        // The helper is plain Swift: `current[0]` is the sequence's first element, and its parameter has no domain.
        #expect(bundle.tla.contains("RECURSIVE SeqSum(_)"))
        #expect(bundle.tla.contains("current[0 + 1]"))
        #expect(bundle.tla.contains("SubSeq(current, 2, Len(current))"))
        for property in ["TypeOK", "Inv", "PCorrect", "Termination"] {
            #expect(bundle.tla.contains(property))
        }
    }
}
