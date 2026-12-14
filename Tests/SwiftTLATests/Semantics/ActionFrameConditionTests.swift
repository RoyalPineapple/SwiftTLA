import Foundation
import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct ActionFrameConditionTests {
    @Test("Lowering and resolution preserve which authored arm a guard reports",
          arguments: [nil, 17] as [Int?])
    func guardArmIdentity(_ offset: Int?) throws {
        let condition: StateExpr = .bool(true)
        let guardAction = offset.map { ActionExpr.authoredGuard(condition, armOffset: $0) } ?? .guard_(condition)
        let spec = canonicalTestSpec(variables: [("value", .value(.int(0)))],
            actions: [("stay", .and(guardAction, .unchanged(.named("value"))), [])])
        let inputs = try SourceTypeResolver().resolve(in: spec.compile())
        let program = try IRProgram(inputs: inputs)
        let original = try #require(inputs.semantics.behavior.actions.first)
        let resolved = try #require(program.behavior.actions.first { $0.id == original.id })
        guard case .and(.guard_(let loweredGuard), _) = original.body,
              case .and(.guard_(let resolvedGuard), _) = resolved.body else {
            Issue.record("The returned action must contain the guard and its frame")
            return
        }
        try #require(loweredGuard.authoredArmOffset == offset)
        try #require(resolvedGuard.authoredArmOffset == offset)
    }

    @Test("Nested frames retain source identities through lowering and TLA+ emission")
    func nestedFramesRetainVariableIdentity() throws {
        let source = ActionExpr.existsAction("selected", .setLiteral([.int(0)]),
            .and(.unchanged(.named("left")), .unchanged(.named("right"))))
        let spec = canonicalTestSpec(
            variables: [("left", .value(.int(0))), ("right", .value(.int(0)))],
            actions: [("stay", source, [])])
        let compiled = try spec.compile()
        let action = try #require(compiled.semantics.behavior.actions.first)
        guard case .existsAction(_, _, .and(.unchanged(let left), .unchanged(let right))) = action.body else {
            Issue.record("The source frames must survive inside the compiled selection")
            return
        }
        #expect(left != right)

        let renderer = TLAEmitter(moduleName: spec.name, reservedNames: [],
            layout: compiled.layout, bindings: compiled.bindings,
            operators: compiled.semantics.operators,
            actions: compiled.semantics.behavior.actions, functions: [])
        let rendered = try renderer.action(action.body)
        #expect(rendered.contains("UNCHANGED left"))
        #expect(rendered.contains("UNCHANGED right"))
    }

    @Test("every enabled branch must account for every model variable")
    func enabledBranchesRequireCompleteFrames() throws {
        let variables = [
            NamedVar(name: "left", initial: .int(0)),
            NamedVar(name: "right", initial: .int(0))
        ]
        let incomplete = ActionExpr.or(
            .assign(.named("left"), .int(1)),
            .assign(.named("right"), .int(1))
        )
        #expect(throws: CompilationDiagnostic.self) {
            try ActionNormalization.verifyComplete(incomplete, variables: variables,
                at: "actions.step.body")
        }
        try ActionNormalization.verifyComplete(
            ActionNormalization.complete(incomplete, variables: variables),
            variables: variables, at: "actions.step.body"
        )
        let disabledAlternative = ActionExpr.or(
            .guard_(.bool(false)),
            .and(.assign(.named("left"), .int(1)), .unchanged(.named("right")))
        )
        try ActionNormalization.verifyComplete(disabledAlternative, variables: variables,
            at: "actions.step.body")
    }

    @Test("Terminal normalization retains the hidden program-counter frame")
    func terminalRequiresHiddenControlFrame() throws {
        let variables = [
            NamedVar(name: "pc", initialization: .expression(.controlLocation(.init(
                owner: .sequential(algorithm: "Frame"), sourceName: "done"))),
                origin: .programCounter),
            NamedVar(name: "value", initial: .int(0)),
        ]
        let source = ActionExpr.and(.unchanged(.named("pc")), .unchanged(.named("value")))
        #expect(throws: CompilationDiagnostic.self) {
            try ActionNormalization.verifyComplete(source, variables: variables,
                at: "actions.Terminating.body")
        }
        try ActionNormalization.verifyComplete(
            ActionNormalization.complete(source, variables: variables),
            variables: variables, at: "actions.Terminating.body")
    }

    @Test("Frame completion preserves shared effects and short-circuited continuations")
    func completionKeepsEffectOrder() {
        let variables = [NamedVar(name: "value", initial: .int(0))]
        let register = CheckingRegisterReference(name: "visits")
        let write = ActionExpr.guard_(.setCheckingRegister(register,
            .add(.checkingRegister(register), .int(1))))
        let assignment = ActionExpr.assign(.named("value"), .int(1))
        let disabled = ActionExpr.guard_(.bool(false))
        let action = ActionExpr.and(write, .or(assignment, disabled))
        #expect(ActionNormalization.complete(action, variables: variables) == action)
        #expect(ActionNormalization.complete(.and(write, .and(disabled, assignment)),
            variables: variables) == .and(write, disabled))
    }

    @Test("a conflicting conjunction leaves an alternative generated transition enabled")
    func conflictingConjunctionDoesNotAbortAlternative() throws {
        let machine = try ConjunctiveFrameModel.makeMachine()
        #expect(try !machine.isEnabled(.blocked))
        #expect(try machine.successors(for: .blocked).isEmpty)
        #expect(try machine.isEnabled(.choose))
        let successors = try machine.successors(for: .choose)
        #expect(successors.count == 1)
        #expect(successors.first?.state.value == 0)
    }
}
