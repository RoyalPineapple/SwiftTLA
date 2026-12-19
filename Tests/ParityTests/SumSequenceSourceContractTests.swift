import UpstreamPorts
import Testing
import SwiftTLA
import UpstreamParity

struct SumSequenceSourceContractTests {
    @Test("Unbounded source model accepts selected sequences without fixture limits")
    func selectedInputsPreserveClaims() throws {
        let configuration = SumSequenceModel.Configuration(values: [-2, 1])
        for input in [[], [1, -2, 1], [-2, -2, 1]] {
            var machine = try SumSequenceModel.Machine.makeMachine(
                .init(seq: input, sum: 0, n: 1), configuration: configuration)
            #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            for _ in 0...input.count {
                try machine.step(.accumulate)
                #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            }
            #expect(machine.state.seq == input)
            #expect(machine.state.sum == input.reduce(0, +))
            #expect(machine.state.n == input.count + 1)
        }
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try SumSequenceModel.Machine.makeMachine(
                .init(seq: [3], sum: 0, n: 1), configuration: configuration)
        }
    }

    @Test("Source claims and unbounded parameter domain survive formal export")
    func exportsSourceClaims() throws {
        let configuration = SumSequenceModel.Configuration(values: [-2, 1])
        let bundle = try compiledFixture(SumSequenceModel.self, in: "../../Examples/Sources/UpstreamPorts/LoopInvariance/SumSequence.swift").render(configuration: configuration).tlaBundle
        // A configuration field states no domain unless it carries `@In`, so `Values` is a CONSTANT without an ASSUME.
        #expect(bundle.tla.contains("CONSTANTS Values"))
        #expect(!bundle.tla.contains("ASSUME Values"))
        #expect(bundle.tla.contains("Seq(Values)"))
        #expect(bundle.tla.contains("SubSeq("))
        #expect(bundle.tla.contains("RECURSIVE "))
        // The helper is plain Swift: `current[0]` is the sequence's first element, and its parameter has no domain.
        #expect(bundle.tla.contains("RECURSIVE SeqSum(_)"))
        #expect(bundle.tla.contains("current[1]"))
        #expect(bundle.tla.contains("Tail(current)"))
        for property in ["TypeOK", "Inv", "PCorrect", "Termination"] {
            #expect(bundle.tla.contains(property))
        }
    }
}
