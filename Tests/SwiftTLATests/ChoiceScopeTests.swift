@testable import SwiftTLA
import Testing

struct ChoiceScopeTests {
    @Test("A direct conditional action reports choice failure only in its selected branch")
    func directConditionalChoiceFailureIsBranchScoped() throws {
        let choice = StateExpr.choose(.setLiteral([.int(1)]), "member", .bool(false))
        let action = ActionExpr.ifElse(.variable("attempt"),
            .define("value", choice, .assign(.named("selected"), .variable("value"))),
            .assign(.named("selected"), .int(2)))
        let compilation = try canonicalTestSpec(
            variables: [("attempt", .value(.bool(true))), ("selected", .value(.int(0)))],
            actions: [("select", action, [])]
        ).compile()
        guard case .ifElse = compilation.semantics.behavior.actions[0].body else {
            Issue.record("The direct conditional no longer reaches the conditional action constructor")
            return
        }
        // UNCONFIRMED: the failure line below was read from the removed renderer; the resolved
        // program may spell the branch condition differently.
        let rendered = try compilation.renderResolvedProgram()
        #expect(rendered.intrinsicInvariantNames == Set(["__SwiftTLAEvaluationOK"]))
        let failure = try #require(rendered.tlaBundle.root.tla.split(separator: "\n").first {
            $0.hasPrefix("__SwiftTLAChoiceFailure0 ==")
        })
        #expect(failure.contains("IF attempt THEN"))
        #expect(failure.contains("ELSE FALSE"))
    }

    @Test("Rendering distinguishes selected arguments from formal operator state reads")
    func formalCallsDistinguishSelectedValuesFromCurrentState() throws {
        let action = ActionExpr.existsAction("selected", .setLiteral([.int(1), .int(2)]),
            .guard_(.equal(.variable("selected"), .int(2)))
                && .assign(.named("chosen"), .variable("selected"))
                && .assign(.named("copied"), .operatorApplication(.reference("Echo", arity: 1), [.value(.variable("selected"))]))
                && .assign(.named("observed"), .operatorApplication(.reference("Read", arity: 0), [])))
        let formalCalls = canonicalTestSpec(
            variables: [("chosen", .value(.int(0))), ("copied", .value(.int(0))), ("observed", .value(.int(-1)))],
            actions: [("pick", action, [])],
            formalOperatorDefinitions: [
                .init(name: "Echo", parameters: [.value("input")], body: .variable("input")),
                .init(name: "Read", parameters: [], body: .variable("chosen"))
            ]
        )
        let rendered = try formalCalls.renderedAsImportedModule().tla
        #expect(rendered.contains("chosen' = selected"))
        #expect(rendered.contains("copied' = Echo(selected)"))
        #expect(rendered.contains("observed' = Read"))
        #expect(rendered.contains("Read == chosen"))
    }

    @Test("Repeated normalization preserves conditional choice scopes and frame clauses")
    func normalizationIsIdempotentForBoundChoices() {
        let variables = [
            NamedVar(name: "chosen", initialization: .value(.int(0)), origin: .source),
            NamedVar(name: "copied", initialization: .value(.int(0)), origin: .source)
        ]
        let action = ActionExpr.ifElse(
            .equal(.variable("copied"), .int(0)),
            .existsAction("selected", .setLiteral([.int(1)]), .assign(.named("chosen"), .variable("selected"))),
            .and(.unchanged(.named("chosen")), .assign(.named("copied"), .int(2)))
        )
        let once = ActionNormalization.complete(action, variables: variables)
        #expect(once == ActionNormalization.complete(once, variables: variables))
        let disabled = ActionExpr.guard_(.bool(false))
        #expect(ActionNormalization.complete(disabled, variables: variables) == disabled)
    }
}
