import Testing
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct NativeEnablednessTests {
    @Test("enabledness retains its Boolean type and yields to lexical record bindings")
    func lexicalScope() throws {
        let parser = ParserSession()
        parser.specBindings.atomicSteps["step"] = AtomicStep(model: .init(label: .init(name: "advance"), statements: []))
        let syntax: ExprSyntax = "step.enabled"
        #expect(parser.decodeTypedFacadeValue(syntax, scope: .empty) == .enabledAction("advance"))
        #expect(parser.typedFacadeValueType(syntax, scope: .empty) == .bool)
        let scope = ParserSession.TypedFacadeScope.empty.extending(binding: "step", to: .variable("local"),
            shape: .record([.init(name: "enabled", type: .bool)]))
        #expect(parser.decodeTypedFacadeValue(syntax, scope: scope) == .recordAccess(.variable("local"), "enabled"))
        #expect(parser.typedFacadeValueType(syntax, scope: scope) == .bool)
    }

    @Test("bound independent steps share enabledness and fairness across configuration, checking, and export")
    func boundSteps() throws {
        let scenario = try #require(BoundStepEnabledness.Machine.validationScenarios().first)
        let graph = try scenario.explore(maximumStates: 10)
        #expect(graph.transitions.count == 4)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.temporalResults[.Finished]?.status == .satisfied)
        let rendered = try compiledFixture(BoundStepEnabledness.self, in: "EnablednessFixtures.swift").render(validation: scenario).tlaBundle.tla
        #expect(rendered.contains("ENABLED"))
        #expect(rendered.contains("WF_count((\\E amount \\in choices : advance(amount)))"))
        #expect(rendered.contains("SF_count(finish)"))
        let configuration = try BoundStepEnabledness.Configuration(choices: [])
        let empty = try BoundStepEnabledness.Machine.makeMachine(configuration: configuration)
        #expect(try empty.enabledActions().isEmpty)
        #expect(try empty.violatedInvariants(atLevel: 1).isEmpty)
    }

    @Test("Native action guards evaluate enabledness only when demanded")
    func actionGuards() throws {
        let machine = try GuardedEnabledness.Machine.makeMachine()
        #expect(try machine.successors(for: .blocked).isEmpty)
        let next = try machine.successors(for: .guardedStay)
        #expect(next.count == 1)
        #expect(next.first?.state == machine.state)
        #expect(throws: (any Error).self) { try machine.successors(for: .divide) }
    }

    @Test("A nested enabledness query preserves failures without recording another action's writes")
    func separatesEnablednessFromWriteHistory() throws {
        typealias Model = EnablednessFailureHistory
        let machine = try Model.Machine.makeMachine()
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        context.startRecordingActionFailureHistory()
        var failures: [Model.Action] = []
        _ = try machine.visitValidationOutcomes(checking: &context) { action, _ in
            Issue.record("Unexpected successor from \(action)")
            return true
        } onEvaluationFailure: { action, reason in
            #expect(reason == .divisionByZero)
            failures.append(action)
            return true
        }

        #expect(Set(failures) == [.divide, .query])
        #expect(failures.count == 2)
        let history = context.finishRecordingActionFailureHistory()
        try #require(history.count == 1)
        let compilation = try compiledFixture(Model.self, in: "EnablednessFixtures.swift")
        let divided = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "divide" })
        #expect(history[0].action == divided.id.ordinal && history[0].before.isEmpty)
    }

    @Test("State predicates preserve short-circuit enabledness and demanded failures")
    func statePredicates() throws {
        let machine = try GuardedEnabledness.Machine.makeMachine()
        #expect(try machine.satisfiesStateConstraint())
        #expect(try machine.violatedInvariants(checking: [.guardedInvariant], atLevel: 1).isEmpty)
        #expect(try machine.matchedReachabilityProperties(checking: [.guardedReachable]) == [.guardedReachable])
        #expect(throws: (any Error).self) { try machine.violatedInvariants(checking: [.demandedInvariant], atLevel: 1) }
        #expect(throws: (any Error).self) { try machine.matchedReachabilityProperties(checking: [.demandedReachable]) }
        let rendered = try compiledFixture(GuardedEnabledness.self, in: "EnablednessFixtures.swift").render().tlaBundle.root.tla
        #expect(rendered.contains("IF (count > 0) THEN (ENABLED divide) ELSE FALSE"))
    }
}
