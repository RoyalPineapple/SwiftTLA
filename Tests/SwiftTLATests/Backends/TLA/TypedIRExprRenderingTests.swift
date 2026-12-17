import Testing
import TLAPlusSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TypedIRExprRenderingTests {
    @Test("Quantifiers, comprehensions and ordered CASE remain structured under a tuple")
    func nestedOperands() throws {
        let compiled = try TLASpec(name: "Operands", variables: [], actions: [], invariants: []).compile()
        let item = BinderID(ordinal: 0)
        let renderer = TLAEmitter(moduleName: "Operands", reservedNames: [], layout: compiled.layout,
            bindings: .init(binders: [item: "item"]), operators: compiled.semantics.operators, actions: compiled.semantics.behavior.actions, functions: [])
        let one = IRExpr.value(.integer(1))
        let two = IRExpr.value(.integer(2))
        let three = IRExpr.value(.integer(3))
        let yes = IRExpr.value(.boolean(true))
        let domain = IRExpr(operation: .setLiteral, children: [two, one])
        let matches = IRExpr(operation: .equal, children: [.boundValue(item), two])
        let filter = IRExpr.setFilter(domain, item, matches)
        let map = IRExpr.setMap(.boundValue(item), item, domain)
        let all = IRExpr(operation: .forAll(item), children: [filter, matches])
        let ordered = IRExpr.caseExpr(.init(condition: yes, value: one), [.init(condition: yes, value: two)], otherwise: three)
        let expression = IRExpr(operation: .tupleLiteral, children: [map, all, ordered])

        let syntax = try #require(try renderer.stateSource(expression).expression)
        #expect(syntax.is(TupleExprSyntax.self))
        #expect(syntax.operands[0].is(SetOfAllExprSyntax.self))
        #expect(syntax.operands[1].is(ParenExprSyntax.self) && syntax.operands[2].is(ParenExprSyntax.self))
        #expect(syntax.operands[1].operands.first?.is(BoundQuantifierExprSyntax.self) == true)
        let conditional = try #require(syntax.operands[2].operands.first)
        #expect(conditional.is(IfExprSyntax.self))
        #expect(conditional.operands.last?.is(CaseExprSyntax.self) == true)
        #expect(syntax.description ==
            #"<<{item : item \in {1, 2}}, (\A item \in {item \in {1, 2} : (item = 2)} : (item = 2)), (IF TRUE THEN 1 ELSE CASE TRUE -> 2 [] OTHER -> 3)>>"#)
    }

    @Test("Configured words stay typed through the arithmetic call and ordered set operands")
    func configuredWords() throws {
        let compiled = try TLASpec(name: "Wire", variables: [], actions: [], invariants: []).compile()
        var renderer = TLAEmitter(moduleName: "Wire", reservedNames: [], layout: compiled.layout,
            bindings: .init(), operators: compiled.semantics.operators, actions: compiled.semantics.behavior.actions, functions: [])
        renderer.configuredInt64 = .init(prefix: "Wire")
        let ten = IRExpr.value(.integer(10))
        let two = IRExpr.value(.integer(2))
        let negative = IRExpr.value(.integer(-1))
        let sum = IRExpr(operation: .add, children: [ten, negative])
        let syntax = try #require(try renderer.stateSource(sum).expression)
        let tag = "\"__SwiftTLA_UTF8_V1__INT64\""
        let minusOne = "<<\(tag), -1, 65535, 65535, 65535>>"
        let positiveTen = "<<\(tag), 0, 0, 0, 10>>"
        let positiveTwo = "<<\(tag), 0, 0, 0, 2>>"
        #expect(syntax.is(OperatorApplicationExprSyntax.self))
        #expect(syntax.operands.dropFirst().allSatisfy { $0.is(TupleExprSyntax.self) })
        #expect(syntax.description == "WireAdd(\(positiveTen), \(minusOne))")

        let set = IRExpr(operation: .setLiteral, children: [two, ten, negative])
        let written = try #require(try renderer.stateSource(set).expression)
        #expect(written.is(SetEnumerationExprSyntax.self))
        #expect(written.operands.count == 3 && written.operands.allSatisfy { $0.is(TupleExprSyntax.self) })
        #expect(written.description == "{\(minusOne), \(positiveTen), \(positiveTwo)}")
    }

    @Test("An emitted assignment and its temporal action frame keep the typed variable operand")
    func actionAndTemporalFrame() throws {
        let compiled = try TLASpec(name: "Frame", variables: [.init(name: "flag", initial: .bool(false))],
            actions: [], invariants: []).compile()
        let id = try #require(compiled.layout.variables.first?.id)
        let renderer = TLAEmitter(moduleName: "Frame", reservedNames: [], layout: compiled.layout,
            bindings: .init(), operators: compiled.semantics.operators, actions: compiled.semantics.behavior.actions, functions: [])
        let assignment = try #require(try renderer.actionSource(.assign(id, .value(.boolean(true)))).expression)
        #expect(assignment.operatorText == "=")
        #expect(assignment.operands.first?.operatorText == "'")
        #expect(assignment.description == "flag' = TRUE")

        let step = IRExpr(operation: .stutteringStep, children: [.stateVariable(id), .value(.boolean(true))])
        let predicate = CompiledStateQuery(expression: step, enabledActions: [])
        let temporal = try #require(try renderer.temporalSource(.always(predicate)).expression)
        #expect(temporal.operatorText == "[]" && temporal.operands.first?.is(ActionExprSyntax.self) == true)
        #expect(temporal.operands.first?.operands.allSatisfy { $0.is(ParenExprSyntax.self) } == true)
        #expect(temporal.description == "[][(IF (flag = (flag)') THEN TRUE ELSE TRUE)]_(flag)")
    }

    @Test("An existential action retains its LET, conditional and conjunction as nested operands")
    func compoundAction() throws {
        let compiled = try TLASpec(name: "Compound", variables: [.init(name: "flag", initial: .bool(false))],
            actions: [], invariants: []).compile()
        let flag = try #require(compiled.layout.variables.first?.id)
        let choice = BinderID(ordinal: 0)
        let saved = BinderID(ordinal: 1)
        let renderer = TLAEmitter(moduleName: "Compound", reservedNames: [], layout: compiled.layout,
            bindings: .init(binders: [choice: "choice", saved: "saved"]),
            operators: compiled.semantics.operators, actions: compiled.semantics.behavior.actions, functions: [])
        let yes = IRExpr.value(.boolean(true))
        let domain = IRExpr.value(.set([.boolean(false), .boolean(true)]))
        let action: IRAction = .existsAction(choice, domain,
            .define(.local(saved), .boundValue(choice),
                .ifElse(yes, .and(.assign(flag, .boundValue(saved)), .guard_(yes)), .unchanged(flag))))
        let syntax = try #require(try renderer.actionSource(action).expression)
        let existential = try #require(syntax.operands.first)
        let definition = try #require(existential.operands.last?.operands.first)
        let conditional = try #require(definition.operands.last?.operands.first)
        #expect(existential.is(BoundQuantifierExprSyntax.self))
        #expect(definition.is(LetExprSyntax.self))
        #expect(conditional.is(IfExprSyntax.self))
        #expect(conditional.operands[1].operands.first?.operands.first?.operatorText == "/\\")
        #expect(syntax.description ==
            #"(\E choice \in {FALSE, TRUE}: (LET saved == choice IN (IF TRUE THEN ((flag' = saved /\ TRUE)) ELSE (UNCHANGED flag))))"#)
    }

    @Test("A fallible child keeps the compound action layout in the syntax tree")
    func compoundWithCheckedOperand() throws {
        let compiled = try TLASpec(name: "Checked", variables: [.init(name: "count", initial: .int(0))],
            actions: [], invariants: []).compile()
        let count = try #require(compiled.layout.variables.first?.id)
        let renderer = TLAEmitter(moduleName: "Checked", reservedNames: [], layout: compiled.layout,
            bindings: .init(), operators: compiled.semantics.operators, actions: compiled.semantics.behavior.actions, functions: [])
        let zero = IRExpr.value(.integer(0))
        let division = IRExpr(operation: .integerDivide, resultType: .int, children: [.value(.integer(1)), zero])
        let assignment = IRAction.assign(count, division)
        let action = IRAction.and(.unchanged(count), assignment)
        let result = try renderer.actionSource(action)
        #expect(result.expression?.is(ParenExprSyntax.self) == true)
        #expect(result.description == "(UNCHANGED count /\\ \(try renderer.action(assignment)))")
        #expect(result.description.contains(" ELSE FALSE)"))
    }
}
