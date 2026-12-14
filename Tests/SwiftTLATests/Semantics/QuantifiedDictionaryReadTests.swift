import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct QuantifiedDictionaryReadTests {
    @Test func aClosureParameterCanShareAnAuthoredFieldName() throws {
        let machine = try #require(try QualifiedFieldRead.Machine.initialMachines().first)
        #expect(try machine.violatedInvariants(checking: [.separateBindings], atLevel: 1).isEmpty)
    }

    @Test func repeatedReadsRespectTheKeyAndFirstReachedFailure() throws {
        let machine = try QuantifiedDictionaryReadModel.Machine.makeMachine()
        #expect(try machine.violatedInvariants(checking: [.guarded, .cells], atLevel: 0).isEmpty)
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try machine.violatedInvariants(checking: [.arithmeticFirst], atLevel: 0)
        }
        #expect(throws: NativeMachineEvaluationError.functionArgumentOutsideDomain) {
            try machine.violatedInvariants(checking: [.lookupFirst], atLevel: 0)
        }
    }
}
