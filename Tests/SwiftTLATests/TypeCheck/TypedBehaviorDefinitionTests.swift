import SwiftTLAExport
import Testing
import TLAPlusSyntax

struct TypedBehaviorDefinitionTests {
    private func definition(_ name: String, _ body: TLA) throws -> OperatorDeclSyntax {
        let declaration = TLADeclaration.define(try #require(TLAName(name)), as: body)
        let module = TLAModule(name: TLAName("Behavior")!, extending: [], [declaration])
        return try #require(module.syntax.units.first?.as(OperatorDeclSyntax.self))
    }

    @Test("Behavior combines the initial predicate, stuttering frame and fairness as ordered syntax")
    func keepsBehaviorOperandsTyped() throws {
        let initial = TLA.name(TLAName("Init")!)
        let next = TLA.name(TLAName("Next")!)
        let counter = TLAName("counter")!
        let frame = try definition("vars", .tuple([.name(counter), .name(TLAName("saved")!)]))
        #expect(frame.trimmedDescription == "vars == <<counter, saved>>")
        let selected = try definition("Profile", .conjunction([
            initial, .prefix(.always, .stepOrStutter(next, TLAName("vars")!)), .fairness(.weak, counter, next)
        ]))
        let conjunction = try #require(selected.body.as(ConjunctionExprSyntax.self))
        let items = conjunction.items.map(\.expression)
        try #require(items.count == 3)
        #expect(items[0].is(GeneralIdentifierExprSyntax.self))
        #expect(items[1].operatorText == "[]" && items[2].is(FairnessExprSyntax.self))
        #expect(selected.trimmedDescription == """
            Profile ==
                /\\ Init
                /\\ [][Next]_vars
                /\\ WF_counter(Next)
            """)

        let single = try definition("Spec", .conjunction([initial, .prefix(.always, .stepOrStutter(next, counter))]))
        #expect(single.trimmedDescription == "Spec ==\n    /\\ Init\n    /\\ [][Next]_counter")
    }

    @Test("Empty, single and multiple initialization predicates keep their exact layouts")
    func keepsInitializationTyped() throws {
        let ready = TLA.name(TLAName("Ready")!)
        let bound = TLA.name(TLAName("Bound")!)
        let empty = try definition("Init", .conjunction([]))
        let single = try definition("Init", .conjunction([ready]))
        let list = try definition("Init", .conjunction([ready, bound]))
        #expect(empty.trimmedDescription == "Init == TRUE")
        #expect(single.trimmedDescription == "Init == Ready")
        #expect(list.trimmedDescription == "Init ==\n    /\\ Ready\n    /\\ Bound")
    }

    @Test("The disjunction writer uses false for no actions and preserves alternative order")
    func keepsDisjunctionLayout() throws {
        let poll = TLA.name(TLAName("Poll")!)
        let commit = TLAName("Commit")!
        let empty = try definition("Next", .disjunction([]))
        let single = try definition("Next", .disjunction([poll]))
        let multiple = try definition("Next", .disjunction([poll, .name(commit)]))
        let applied = try definition("Next", .disjunction([poll, .call(commit, [.int(1)])]))
        #expect(empty.trimmedDescription == "Next == FALSE")
        #expect(single.trimmedDescription == "Next == Poll")
        #expect(multiple.trimmedDescription == "Next ==\n    \\/ Poll\n    \\/ Commit")
        #expect(applied.trimmedDescription == "Next ==\n    \\/ Poll\n    \\/ Commit(1)")
    }
}
