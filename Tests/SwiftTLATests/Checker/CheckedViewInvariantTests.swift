import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

@Suite("Checked record views in invariant predicates")
struct CheckedViewInvariantTests {
    @Test("A short-circuited predicate holds without reading the missing record")
    func shortCircuitSkipsMissingRecord() throws {
        var machine = try CheckedViewInvariantMachine.Machine.makeMachine()
        #expect(try machine.violatedInvariants(atLevel: 0).isEmpty)
        try machine.step(.replace)
        #expect(try machine.violatedInvariants(checking: [.ShortCircuit], atLevel: 1).isEmpty)
    }

    #if os(macOS) || os(Linux)
    @Test("A predicate that divides by a zero record field stops the process")
    func divisionByZeroStopsTheProcess() async {
        await #expect(processExitsWith: .failure) {
            // A thrown error returns normally, so only a stop of the process fails the child.
            guard var machine = try? CheckedViewInvariantMachine.Machine.makeMachine() else { return }
            guard (try? machine.step(.zero)) != nil else { return }
            _ = try? machine.violatedInvariants(checking: [.EarlierFailure], atLevel: 1)
        }
    }

    @Test("A predicate that reads the record of a slot holding an Int stops the process")
    func missingRecordStopsTheProcess() async {
        await #expect(processExitsWith: .failure) {
            // A thrown error returns normally, so only a stop of the process fails the child.
            guard var machine = try? CheckedViewInvariantMachine.Machine.makeMachine() else { return }
            guard (try? machine.step(.replace)) != nil else { return }
            _ = try? machine.violatedInvariants(checking: [.WithinLimit], atLevel: 1)
        }
    }
    #endif

    @Test("A view in a skipped branch cannot justify a later read")
    func skippedViewCannotBeReused() throws {
        let compiled = try syntaxSpecification(CheckedViewInvariantMachine.self, in: "CheckedViewInvariantFixtures.swift")
        let property = try #require(compiled.semantics.behavior.invariants.first { $0.name == "WithinLimit" })
        let predicate = property.predicate.expression
        let renderer = TLAEmitter(moduleName: "CheckedViewInvariantMachine", reservedNames: [],
            layout: compiled.layout, bindings: compiled.bindings, operators: compiled.semantics.operators,
            actions: compiled.semantics.behavior.actions, functions: [])
        // On the replaced state the left arm succeeds without checking the record.
        let skipped = IRExpr(operation: .or, resultType: .bool,
            children: [.value(.boolean(true)), predicate.children[0]])
        let required = IRExpr(operation: .and, resultType: .bool,
            children: [skipped, predicate.children[1]])
        #expect(try renderer.invariantPredicate(required) == renderer.stateSource(required))
    }
}
