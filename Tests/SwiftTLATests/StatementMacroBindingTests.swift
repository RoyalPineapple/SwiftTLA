import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLANativeCompiler
import Testing

struct StatementMacroBindingTests {
    private enum Label: String, CaseIterable, Sendable { case apply }

    @Test("Statement macro bodies retain ordered positional handles of the declared types")
    func bindsBuilderArgumentsInOrder() {
        let count = Var<Int>("count")
        let number = Var<Int>("number")
        let flag = Var<Bool>("flag")
        let other = Var<Int>("other")
        let increment = Macro {
            Assign(count, to: count + 1)
        }
        let positive = Macro { (value: MacroParameter<Int>) in
            Assert(value > 0)
        }
        let ready = Macro { (target: MacroParameter<Bool>, value: MacroParameter<Int>) in
            Assign(target, to: value == 3)
        }
        let copy = Macro { (target: MacroParameter<Int>, value: MacroParameter<Int>) in
            Assign(target, to: value.expr)
        }

        let step = Do(Label.apply) {
            increment()
            positive(other)
            ready(flag, number)
            copy(number, other.expr)
        }
        #expect(step.model.statements == [
            .set(target: .root("count"), value: .add(.variable("count"), .int(1))),
            .assert(.greaterThan(.variable("other"), .int(0))),
            .set(target: .root("flag"), value: .equal(.variable("number"), .int(3))),
            .set(target: .root("number"), value: .variable("other"))
        ])
    }

    @Test("One generated action applies zero-, one- and two-argument statement macros")
    func runsAuthoredMacros() throws {
        var machine = try StatementMacroBindingModel.Machine.makeMachine()
        try machine.send(.apply)
        #expect(machine.state.source == 9)
        #expect(machine.state.destination == 9)
        #expect(machine.state.single == 4)
        #expect(machine.state.count == 1)
        #expect(machine.state.selectedCount == 4)
        #expect(machine.state.matched)
    }

    @Test("A read expression cannot bind a writable statement macro parameter")
    func rejectsNonVariableInBuilderWritePosition() {
        let source = Var<Int>("source")
        let destination = Var<Int>("destination")
        let copy = Macro { (value: MacroParameter<Int>, target: MacroParameter<Int>) in
            Assign(target, to: value.expr)
        }
        let step = Do(Label.apply) {
            copy(source, destination.expr + 1)
        }
        #expect(step.model.statements == [.rejected(.statementMacroAssignmentTarget)])
    }

    @Test("Source diagnostics locate malformed statement macro arguments",
          arguments: [
              ("copy(state.destination)", "Statement macro 'copy' expects 2 arguments but received 1."),
              ("copy(state.destination + 1, state.source)", "Statement macro 'copy' assigns through parameter 'target'.")
          ])
    func diagnosesMalformedInvocation(invocation: String, expected: String) throws {
        let source = """
        enum MalformedMacro {
            struct State { var destination: Int = 0; var source: Int = 9 }
            enum Action: String, CaseIterable, Sendable { case apply }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    let algorithm = Algorithm(label: "MalformedMacro") {
                        let copy = Macro { (target: MacroParameter<Int>, value: MacroParameter<Int>) in
                            Assign(target, to: value.expr)
                        }
                        Do(Action.apply) { \(invocation) }
                    }
                    algorithm
                }
            }
        }
        """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(EnumDeclSyntax.self))
        do {
            _ = try TLASpecVerifier.parseAndVerify(declaration)
            Issue.record("Expected a diagnostic for \(invocation).")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message.lowercased().contains(expected.lowercased()))
        }
    }
}
