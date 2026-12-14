import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

/// Each `Do` step is one PlusCal label, and a `Macro` is a PlusCal macro. A model that SwiftTLA accepts
/// must export PlusCal that the official translator accepts, so it obeys the translator's rules for
/// labels, macros and procedures (PlusCal manual 3.4, 3.5, 3.7).
@Suite("PlusCal translator rules")
struct PlusCalTranslatorRuleTests {
    private enum ProcedureName: String, CaseIterable {
        case work
    }

    private let count = Var<Int>("count")
    private let other = Var<Int>("other")

    private func specification(_ algorithm: Algorithm) -> TLASpec {
        TLASpec(algorithm.model.name) {
            Variable(count, 0)
            Variable(other, 0)
            algorithm
        }
    }

    private func expectRejected(_ algorithm: Algorithm, _ code: AlgorithmDiagnosticCode) {
        #expect(algorithm.validate().map(\.code).contains(code))
        let spec = specification(algorithm)
        do {
            _ = try spec.compile()
            Issue.record("\(code) was accepted")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.actual == code.rawValue)
            #expect(diagnostic.expected.contains("PlusCal rule"))
            #expect(diagnostic.path.contains("algorithms[\(algorithm.model.name)]"))
            if code == .plusCalRepeatedAssignment {
                #expect(diagnostic.nextSafeAction.contains("Split the statements into separate Do steps"))
            }
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    private func expectAccepted(_ algorithm: Algorithm) throws {
        #expect(algorithm.validate().isEmpty)
        _ = try specification(algorithm).compile()
    }

    @Test("Two assignments to one variable in one step are rejected")
    func repeatedAssignment() throws {
        let algorithm = Algorithm("RepeatedAssignment") {
            Do(TestControlLabel.increment) {
                Assign(count, to: 1)
                Assign(count, to: count.expr + 1)
            }
        }
        expectRejected(algorithm, .plusCalRepeatedAssignment)

        try expectAccepted(Algorithm("SplitAssignment") {
            Do(TestControlLabel.increment) { Assign(count, to: 1) }
            Do(TestControlLabel.finish) {
                Assign(count, to: count.expr + 1)
                Stop()
            }
        })
    }

    @Test("A second assignment after a branch that assigned the variable is rejected")
    func repeatedAssignmentAfterBranch() {
        let algorithm = Algorithm("RepeatedAfterBranch") {
            Do(TestControlLabel.increment) {
                If(count == 0) { Assign(count, to: 1) }
                Assign(count, to: 2)
            }
        }
        expectRejected(algorithm, .plusCalRepeatedAssignment)
    }

    @Test("Assignments in different branches of one step are accepted")
    func assignmentsInSeparateBranches() throws {
        let algorithm = Algorithm("SeparateBranches") {
            Do(TestControlLabel.increment) {
                If(count == 0) { Assign(count, to: 1) } else: { Assign(count, to: 2) }
                Assign(other, to: count.expr)
            }
            Do(TestControlLabel.finished) { Stop() }
        }
        try expectAccepted(algorithm)
    }

    @Test("A statement after a branch that contains a goto is rejected")
    func statementAfterGoto() {
        let algorithm = Algorithm("StatementAfterGoto") {
            Do(TestControlLabel.check) {
                If(count == 0) { Goto(TestControlLabel.finished) }
                Assign(count, to: 1)
            }
            Do(TestControlLabel.finished) { Stop() }
        }
        expectRejected(algorithm, .plusCalStatementAfterTransfer)
    }

    @Test("A statement after a branch that contains a call is rejected")
    func statementAfterCall() {
        let algorithm = Algorithm("StatementAfterCall") {
            Procedure(ProcedureName.work) {
                Do(TestControlLabel.enter) { Return() }
            }
            Do(TestControlLabel.check) {
                If(count == 0) { Call(ProcedureName.work) }
                Assign(count, to: 1)
            }
            Do(TestControlLabel.finished) { Stop() }
        }
        expectRejected(algorithm, .plusCalStatementAfterTransfer)
    }

    @Test("A call sets the callee's locals, so assigning one before the call is rejected")
    func assignmentBeforeCallOfOwner() {
        // A procedure's parameter is not nameable outside it in the builders, so this case is stated on the model.
        let model = AlgorithmModel(name: "AssignBeforeCallModel", components: [
            .procedure(.init(name: "work", parameters: [.init(root: "value", initial: .value(.int(0)), swiftTypeName: nil)],
                components: [.step(.init(label: .init(name: "enter"), statements: [.return]))])),
            .step(.init(label: .init(name: "check"), statements: [
                .set(target: .root("value"), value: .value(.int(3))),
                .call(target: "work", arguments: [.value(.int(1))]),
            ])),
            .step(.init(label: .init(name: "finished"), statements: [.stop])),
        ])
        #expect(Algorithm(model: model).validate().map(\.code).contains(.plusCalRepeatedAssignment))
    }

    @Test("A tail call followed by return in one step is accepted")
    func tailCallReturn() throws {
        let algorithm = Algorithm("TailCall") {
            Procedure(ProcedureName.work) {
                Do(TestControlLabel.enter) {
                    If(count < 2) {
                        Assign(count, to: count.expr + 1)
                        Call(ProcedureName.work)
                        Return()
                    } else: {
                        Return()
                    }
                }
            }
            Do(TestControlLabel.start) { Call(ProcedureName.work) }
            Do(TestControlLabel.finished) { Stop() }
        }
        try expectAccepted(algorithm)
    }

    @Test("A macro that contains a call or a goto is rejected", arguments: [false, true])
    func macroControlTransfer(usesGoto: Bool) {
        let algorithm = Algorithm("MacroTransfer") {
            Procedure(ProcedureName.work) {
                Do(TestControlLabel.enter) { Return() }
            }
            let leave = Macro {
                Assign(count, to: 1)
                if usesGoto { Goto(TestControlLabel.finished) } else { Call(ProcedureName.work) }
            }
            Do(TestControlLabel.check) { leave() }
            Do(TestControlLabel.finished) { Stop() }
        }
        expectRejected(algorithm, .plusCalMacroControlTransfer)
    }

    @Test("A procedure local chosen from a set is rejected")
    func procedureLocalChoice() {
        let model = AlgorithmModel(name: "ProcedureLocalChoice", components: [
            .procedure(.init(name: "work", parameters: [], components: [
                .local(.init(root: "pick", initialization: .memberOf(.setLiteral([.value(.int(1)), .value(.int(2))])))),
                .step(.init(label: .init(name: "enter"), statements: [.return])),
            ])),
            .step(.init(label: .init(name: "check"), statements: [.call(target: "work", arguments: [])])),
            .step(.init(label: .init(name: "finished"), statements: [.stop])),
        ])
        #expect(Algorithm(model: model).validate().map(\.code) == [.plusCalProcedureLocalChoice])
    }
}
