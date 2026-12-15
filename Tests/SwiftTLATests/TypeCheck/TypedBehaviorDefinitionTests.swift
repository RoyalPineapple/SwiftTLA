import Testing
import TLAPlusSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TypedBehaviorDefinitionTests {
    @Test("Behavior combines a selected initial predicate, stuttering frame and fairness as ordered syntax")
    func keepsBehaviorOperandsTyped() throws {
        let weak = try #require(ExprSyntax.parsed("WF_counter(Next)"))
        let definition = RenderedSpecificationDefinition(name: "Spec", frame: ["counter", "saved"], fairness: [.syntax(weak)])
        let selected = try definition.source(named: "Profile", startingWith: "SelectedInit")
        guard case .syntax(let declarations) = selected,
              let operation = declarations.first?.as(OperatorDeclSyntax.self) else {
            Issue.record("Expected an operator declaration")
            return
        }
        let conjunction = try #require(operation.body.as(ConjunctionExprSyntax.self))
        let items = conjunction.items.map(\.expression)
        #expect(items[0].is(GeneralIdentifierExprSyntax.self))
        #expect(items[1].operatorText == "[]" && items[2].is(FairnessExprSyntax.self))
        #expect(selected.text == """
            Profile ==
              /\\ SelectedInit
              /\\ [][Next]_<<counter, saved>>
              /\\ WF_counter(Next)
            """)

        let oneVariable = RenderedSpecificationDefinition(name: "Spec", frame: ["counter"], fairness: [])
        #expect(try oneVariable.source().text == "Spec ==\n  /\\ Init\n  /\\ [][Next]_counter")
    }

    @Test("Empty, single and multiple initialization predicates keep their exact layouts")
    func keepsInitializationTyped() throws {
        let empty = try RenderedSpecificationDefinition.initialization(predicates: [])
        let single = try RenderedSpecificationDefinition.initialization(predicates: [.reference("Ready")])
        let list = try RenderedSpecificationDefinition.initialization(predicates: [.reference("Ready"), .reference("Bound")])
        for section in [empty, single, list] {
            guard case .syntax(let declarations) = section, declarations.first?.is(OperatorDeclSyntax.self) == true else {
                Issue.record("Expected typed initialization")
                return
            }
        }
        #expect(empty.text == "Init == TRUE")
        #expect(single.text == "Init == Ready")
        #expect(list.text == "Init ==\n  /\\ Ready\n  /\\ Bound")
    }

    @Test("The disjunction writer uses false for no actions and preserves alternative order")
    func keepsDisjunctionLayout() throws {
        let empty = try RenderedSpecificationDefinition.definition(named: "Next", predicates: [], junction: .or)
        let single = try RenderedSpecificationDefinition.definition(named: "Next", predicates: [.reference("Poll")], junction: .or)
        let multiple = try RenderedSpecificationDefinition.definition(named: "Next",
            predicates: [.reference("Poll"), .reference("Commit")], junction: .or)
        let legacy = try RenderedSpecificationDefinition.definition(named: "Next",
            predicates: [.reference("Poll"), .text("Commit(1)")], junction: .or)
        #expect(empty.text == "Next == FALSE")
        #expect(single.text == "Next == Poll")
        #expect(multiple.text == "Next ==\n  \\/ Poll\n  \\/ Commit")
        #expect(legacy.text == "Next ==\n  \\/ Poll\n  \\/ Commit(1)")
    }

    @Test("An exact legacy clause keeps its whitespace and stays in conjunction order")
    func preservesLegacyFairnessLayout() throws {
        let legacy = "WF_(counter)(\r\n      Next /\\ Enabled)"
        let definition = RenderedSpecificationDefinition(name: "Spec", frame: ["counter"], fairness: [.text(legacy)])
        let spec = try definition.source()
        guard case .rendered = spec else {
            Issue.record("Expected the existing legacy layout")
            return
        }
        #expect(spec.text.utf8.elementsEqual(
            ("Spec ==\n  /\\ Init\n  /\\ [][Next]_counter\n  /\\ " + legacy).utf8))
    }
}
