import Foundation
import SwiftTLAGateCore
import SwiftTLAExport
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
        let slot = try #require(compiled.layout.variables.first { $0.declaration.name == "slot" })
        let evaluator = IREvaluator(variableValues: [slot.id: .integer(0)], operators: compiled.semantics.operators)
        // On the replaced state the left arm succeeds without checking the record.
        let skipped = IRExpr(operation: .or, resultType: .bool,
            children: [.value(.boolean(true)), predicate.children[0]])
        let required = IRExpr(operation: .and, resultType: .bool,
            children: [skipped, predicate.children[1]])
        #expect(try evaluator.evaluate(skipped) == .boolean(true))
        #expect(throws: EvalError.noMatchingCase) { try evaluator.evaluate(required) }
    }

    @Test("The formal view is checked again after a skipped read")
    func formalSkippedView() throws {
        // TLC cannot compare an untagged integer with a record. Retain the
        // native case above and exercise the same mutation with a model value.
        let file = "CheckedViewInvariantFixtures.swift"
        let original = try String(contentsOf: testSourceFile(file), encoding: .utf8)
        let result = Gate.check(source: original, file: file)
        #expect(result.diagnostics.contains { $0.message.contains("records and plain enum cases") })

        let alternative = """
            @TLAModel struct FormalSlot {
                enum Missing: CaseIterable, Hashable, Sendable { case absent }
                struct Entry: Hashable, Sendable { let id: Int; let limit: Int }
                typealias Slot = OneOf<Missing, Entry>
                private(set) var slot: Slot = OneOf<Missing, Entry>.second(Entry(id: 1, limit: 2))
                @Action mutating func replace() { slot = .first(.absent) }
                @Invariant var withinLimit: Bool {
                    (true || slot.secondValue!.id == 1) && slot.secondValue!.limit == 2
                }
            }
            """
        let checked = try CheckedTurn(source: alternative, declaration: "FormalSlot")
        let guarded = try checked.definition("withinLimit_defined")
        let view = "IF slot = absent THEN FALSE ELSE IF DOMAIN slot = {\"id\", \"limit\"} THEN TRUE ELSE FALSE"
        #expect(guarded.contains("TRUE \\/ (\(view))"))
        #expect(guarded.contains("(IF TRUE THEN TRUE ELSE slot.id = 1) => (\(view))"))
        #expect(try checked.definition("withinLimit") == "(IF TRUE THEN TRUE ELSE slot.id = 1) /\\ slot.limit = 2")
        #expect(checked.exported.configuration.contains("INVARIANT withinLimit_defined"))
    }
}
