import Foundation
import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA

struct ActionFrameConditionTests {
    @Test("Lowering and resolution preserve which authored arm a guard reports",
          arguments: [nil, 17] as [Int?])
    func guardArmIdentity(_ offset: Int?) throws {
        let condition: StateExpr = .bool(true)
        let guardAction = offset.map { ActionExpr.authoredGuard(condition, armOffset: $0) } ?? .guard_(condition)
        let spec = canonicalTestSpec(variables: [("value", .value(.int(0)))],
            actions: [("stay", .and(guardAction, .unchanged(.named("value"))), [])])
        let inputs = try SourceTypeResolver().resolve(in: spec.compile())
        let program = try CompiledProgram(inputs: inputs)
        let original = try #require(inputs.semantics.behavior.actions.first)
        let resolved = try #require(program.behavior.actions.first { $0.id == original.id })
        guard case .and(.guard_(let loweredGuard), let loweredTail) = original.body,
              case .and(.guard_(let resolvedGuard), let resolvedTail) = resolved.body else {
            Issue.record("The returned action must contain the guard and its frame")
            return
        }
        try #require(loweredGuard.authoredArmOffset == offset)
        try #require(resolvedGuard.authoredArmOffset == offset)
        func checkLowering(_ body: CompiledActionExpr) throws {
            let comparison = try StraightLineAssignmentCheck.verifyCompiled(spec.actions[0],
                bindings: original.bindings, body: body, layout: program.layout, bodyBinderOrdinals: 0..<0)
            _ = try #require(comparison)
        }
        func checkResolution(_ body: CompiledActionExpr) throws {
            let comparison = try StraightLineAssignmentCheck.verifyResolved(original,
                resolved: .init(id: resolved.id, bindings: resolved.bindings, body: body),
                variableTypes: inputs.variableTypes, resolvedVariableTypes: program.variableTypes,
                resolvedBindingTypes: program.bindingTypes)
            _ = try #require(comparison)
        }
        try checkLowering(original.body)
        try checkResolution(resolved.body)
        #expect(throws: CompilationDiagnostic.self) {
            try checkLowering(.and(.guard_(loweredGuard.recordingArm(23)), loweredTail))
        }
        #expect(throws: CompilationDiagnostic.self) {
            try checkResolution(.and(.guard_(resolvedGuard.recordingArm(23)), resolvedTail))
        }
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
        guard case .existsAction(let binder, let domain,
                .and(.unchanged(let left), .unchanged(let right))) = action.body else {
            Issue.record("The source frames must survive inside the compiled selection")
            return
        }
        try StraightLineAssignmentCheck.verifyCompiled(spec.actions[0], bindings: action.bindings,
            body: action.body, layout: compiled.layout)
        #expect(left != right)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyCompiled(spec.actions[0], bindings: action.bindings,
                body: .existsAction(binder, domain,
                    .and(.unchanged(right), .unchanged(left))), layout: compiled.layout)
        }

        let renderer = CompiledTLARenderer(moduleName: spec.name, reservedNames: [],
            layout: compiled.layout, bindings: compiled.bindings,
            operators: compiled.semantics.operators,
            actions: compiled.semantics.behavior.actions, functions: [])
        let rendered = try renderer.action(action.body)
        let wrongFrame = rendered.replacingOccurrences(of: "UNCHANGED left", with: "UNCHANGED right")
        #expect(wrongFrame != rendered)
        try StraightLineRenderedActionCheck.verifyStructure(action.body,
            rendered: rendered, renderer: renderer)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verifyStructure(action.body,
                rendered: wrongFrame, renderer: renderer)
        }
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

    @Test("Frame completion cannot capture a continuation's state reads")
    func completionRenamesOnlyCapturingBinders() throws {
        let compilation = try canonicalTestSpec(
            variables: [("value", .value(.int(3))), ("copied", .value(.int(0)))],
            actions: [("copy", .and(
                .existsAction("value", .setLiteral([.int(1)]), .guard_(.bool(true))),
                .assign(.named("copied"), .variable("value"))
            ), [])]
        ).compile()
        let runtime = CompiledRuntime(compilation: compilation)
        let initial = try #require(try runtime.initialStates().first)
        let next = try #require(try runtime.successors(from: initial).first)
        let copied = try #require(compilation.layout.testVariableID(named: "copied"))
        #expect(try next.state.value(for: copied) == .integer(3))
    }

    @Test("UNCHANGED disables conflicting assignments in either order")
    func unchangedDisablesConflictingUpdatesInEitherOrder() throws {
        let unchanged = ActionExpr.unchanged(.named("value"))
        let updates: [ActionExpr] = [
            .assign(.named("value"), .int(1)),
            .existsAction("selected", .setLiteral([.int(1)]), .assign(.named("value"), .variable("selected")))
        ]
        for update in updates {
            for body in [ActionExpr.and(update, unchanged), .and(unchanged, update)] {
                let compilation = try canonicalTestSpec(
                    variables: [("value", .value(.int(0)))], actions: [("change", body, [])]
                ).compile()
                let runtime = CompiledRuntime(compilation: compilation)
                let initial = try #require(try runtime.initialStates().first)
                #expect(try runtime.successors(from: initial).isEmpty)
            }
        }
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

    @Test("UNCHANGED permits matching assignments and independent updates")
    func unchangedPreservesConsistentFrameConditions() throws {
        let compilation = try canonicalTestSpec(
            variables: [("value", .value(.int(0))), ("other", .value(.int(0)))],
            actions: [("change", .and(
                .unchanged(.named("value")),
                .and(.assign(.named("value"), .int(0)), .assign(.named("other"), .int(1)))
            ), [])]
        ).compile()
        let runtime = CompiledRuntime(compilation: compilation)
        let initial = try #require(try runtime.initialStates().first)
        let next = try #require(try runtime.successors(from: initial).first)
        let unchanged = try #require(compilation.layout.testVariableID(named: "value"))
        let updated = try #require(compilation.layout.testVariableID(named: "other"))
        #expect(try next.state.value(for: unchanged) == .integer(0))
        #expect(try next.state.value(for: updated) == .integer(1))
    }
}
