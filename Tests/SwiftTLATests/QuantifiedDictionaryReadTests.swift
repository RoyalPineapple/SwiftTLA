import Testing
@testable import SwiftTLA

struct QuantifiedDictionaryReadTests {
    @Test func aClosureParameterCanShareAnAuthoredFieldName() throws {
        let compiled = try syntaxSpecification(QualifiedFieldRead.self, in: "QuantifiedDictionaryReadFixtures.swift")
        let runtime = CompiledRuntime(compilation: compiled)
        let state = try #require(try runtime.initialStates().first)
        let predicate = try #require(compiled.semantics.behavior.invariants.first { $0.name == "separateBindings" })
        #expect(try runtime.invariantHolds(predicate, in: state))

        let machine = try #require(try QualifiedFieldRead.Machine.initialMachines().first)
        #expect(try machine.violatedInvariants(checking: [.separateBindings], atLevel: 1).isEmpty)
    }

    @Test func repeatedReadsRespectTheKeyAndFirstReachedFailure() throws {
        let compiled = try syntaxSpecification(QuantifiedDictionaryReadModel.self, in: "QuantifiedDictionaryReadFixtures.swift")
        let runtime = CompiledRuntime(compilation: compiled)
        let state = try #require(try runtime.initialStates().first)
        func holds(_ name: String) throws -> Bool {
            let predicate = try #require(compiled.semantics.behavior.invariants.first { $0.name == name })
            return try runtime.invariantHolds(predicate, in: state)
        }
        #expect(try holds("guarded"))
        #expect(try holds("cells"))
        #expect(throws: EvalError.divisionByZero) { try holds("arithmeticFirst") }
        #expect(throws: EvalError.functionArgumentOutsideDomain(.integer(2))) { try holds("lookupFirst") }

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
