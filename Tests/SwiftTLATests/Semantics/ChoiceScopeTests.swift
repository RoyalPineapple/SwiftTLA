@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct ChoiceScopeTests {
    @Test("A direct conditional action reports choice failure only in its selected branch")
    func directConditionalChoiceFailureIsBranchScoped() throws {
        let choice = StateExpr.choose(.setLiteral([.int(1)]), "member", .bool(false))
        let action = ActionExpr.ifElse(.variable("attempt"),
            .define(.local("value"), choice, .assign(.named("selected"), .variable("value"))),
            .assign(.named("selected"), .int(2)))
        let compilation = try canonicalTestSpec(
            variables: [("attempt", .value(.bool(true))), ("selected", .value(.int(0)))],
            actions: [("select", action, [])]
        ).compile()
        guard case .ifElse = compilation.semantics.behavior.actions[0].body else {
            Issue.record("The direct conditional no longer reaches the conditional action constructor")
            return
        }
        let turn = try CheckedTurn(source: """
            @TLAModel struct ChoiceFailure {
                private(set) var attempt = true
                private(set) var selected = 0
                @Action mutating func select() {
                    if attempt {
                        let value = #choose(from: Set([1])) { member in false }
                        selected = value
                    } else { selected = 2 }
                }
            }
            """, declaration: "ChoiceFailure")
        let invariants = turn.bundle.cfg.split(separator: "\n").filter { $0.hasPrefix("INVARIANT ") }
        #expect(Set(invariants) == ["INVARIANT select_defined", "INVARIANT TypeOK"])
        let guardCondition = #"attempt => {member \in {1} : FALSE} /= {}"#
        #expect(try turn.definition("select_defined") == guardCondition)
        #expect(try turn.definition(turn.safety("select")) == guardCondition)
        #expect(try turn.definition(turn.failure("select")) == #"<<"noSatisfyingChoice", <<>>>>"#)
        #expect(try turn.definition("select").contains("ELSE selected' = 2"))
    }

    @Test("Rendering distinguishes selected arguments from formal operator state reads")
    func formalCallsDistinguishSelectedValuesFromCurrentState() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Distinction {
                private(set) var chosen = 0
                private(set) var copied = 0
                private(set) var observed = -1
                private func Echo(_ input: Int) -> Int { input }
                private func Read() -> Int { chosen }
                @Action mutating func pick() throws {
                    let selected = try #oneOf([1, 2])
                    try #when(selected == 2)
                    observed = Read()
                    chosen = selected
                    copied = Echo(selected)
                }
            }
            """, declaration: "Distinction")
        let rendered = try turn.definition("pick")
        #expect(rendered.contains(#"\E selected \in {1, 2} : selected = 2"#))
        #expect(rendered.contains("chosen' = selected"))
        #expect(rendered.contains("copied' = Echo(selected)"))
        #expect(rendered.contains("observed' = Read"))
        #expect(try turn.definition("Read") == "chosen")
        #expect(try turn.definition("Echo") == "input")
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
