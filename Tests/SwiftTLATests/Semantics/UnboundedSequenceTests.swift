import Foundation
import SwiftTLAExport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct UnboundedSequenceTests {
    @Test("Selected sequence inputs have no artificial length bound")
    func selectedInputAndExport() throws {
        for input in [[], [1, 2], Array(repeating: 2, count: 10_000)] {
            var machine = try UnboundedSequenceModel(validating: .init(sequence: input))
            #expect(machine.sequence == input)
            try machine.step(.append)
            #expect(machine.sequence == input + [1])
        }
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try UnboundedSequenceModel(validating: .init(sequence: [1, 3]))
        }
        #expect(throws: NativeMachineEvaluationError.nonEnumerableSequenceDomain) {
            try UnboundedSequenceModel(configuredWith: .init())
        }
        #expect(throws: NativeMachineEvaluationError.nonEnumerableSequenceDomain) {
            try UnboundedSequenceModel.initialMachines()
        }
        let source = try String(contentsOf: testSourceFile("UnboundedSequenceFixtures.swift"), encoding: .utf8)
        let bundle = try checkedModel(source: source, declaration: "UnboundedSequenceModel").exported()
        #expect(throws: ExportedConfiguration.SelectionError.unboundedInitialDomain) {
            _ = try bundle.checks.selecting([], checkDeadlock: false)
        }
        #expect(bundle.tla.contains("Seq({1, 2})"))
    }
}
