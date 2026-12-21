import Foundation
import SwiftTLAExport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct UnboundedSequenceTests {
    @Test("Selected sequence inputs have no artificial length bound")
    func selectedInputAndExport() throws {
        for input in [[], [1, 2], Array(repeating: 2, count: 10_000)] {
            var machine = try UnboundedSequenceModel.Machine.makeMachine(.init(sequence: input))
            #expect(machine.state.sequence == input)
            try machine.step(.append)
            #expect(machine.state.sequence == input + [1])
        }
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try UnboundedSequenceModel.Machine.makeMachine(.init(sequence: [1, 3]))
        }
        #expect(throws: NativeMachineEvaluationError.nonEnumerableSequenceDomain) {
            try UnboundedSequenceModel.Machine.makeMachine()
        }
        #expect(throws: NativeMachineEvaluationError.nonEnumerableSequenceDomain) {
            try UnboundedSequenceModel.Machine.initialOutcomes()
        }
        let source = try String(contentsOf: testSourceFile("UnboundedSequenceFixtures.swift"), encoding: .utf8)
        let bundle = try checkedModel(source: source, declaration: "UnboundedSequenceModel").exported()
        #expect(throws: ExportedConfiguration.SelectionError.unboundedInitialDomain) {
            _ = try bundle.checks.selecting([], checkDeadlock: false)
        }
        #expect(bundle.tla.contains("Seq({1, 2})"))
    }

    @Test("Sequence membership does not enumerate the sequence universe")
    func membershipAndEnumeration() throws {
        let domain = StateExpr.sequenceSet(.setLiteral([.int(1), .int(2)]))
        for input in [[], [1, 2], Array(repeating: 1, count: 100)] {
            #expect(try evaluateClosed(.in(.value(input.tlaValue), domain)) == .bool(true))
        }
        #expect(try evaluateClosed(.in(.value([3].tlaValue), domain)) == .bool(false))
        #expect(throws: EvalError.nonEnumerableSequenceDomain) {
            try evaluateClosed(domain)
        }
        #expect(try evaluateClosed(.sequenceSet(.setLiteral([]))) == .set([.tuple([])]))
    }
}
