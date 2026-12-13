import Testing
@testable import SwiftTLA

struct TypedCompiledExpressionRenderingTests {
    @Test("Quantifiers, comprehensions and ordered CASE remain structured under a tuple")
    func nestedOperands() throws {
        let compiled = try TLASpec(name: "Operands", variables: [], actions: [], invariants: []).compile()
        let item = BinderID(ordinal: 0)
        let renderer = CompiledTLARenderer(moduleName: "Operands", reservedNames: [], layout: compiled.layout,
            bindings: .init(binders: [item: "item"]), operators: compiled.semantics.operators, actions: [], functions: [])
        let one = CompiledExpression.value(.integer(1))
        let two = CompiledExpression.value(.integer(2))
        let three = CompiledExpression.value(.integer(3))
        let yes = CompiledExpression.value(.boolean(true))
        let domain = CompiledExpression(operation: .setLiteral, children: [two, one])
        let matches = CompiledExpression(operation: .equal, children: [.boundValue(item), two])
        let filter = CompiledExpression.setFilter(domain, item, matches)
        let map = CompiledExpression.setMap(.boundValue(item), item, domain)
        let all = CompiledExpression(operation: .forAll(item), children: [filter, matches])
        let ordered = CompiledExpression(operation: .caseExpr(hasOtherwise: true), children: [yes, one, yes, two, three])
        let expression = CompiledExpression(operation: .tupleLiteral, children: [map, all, ordered])

        let syntax = try #require(try renderer.stateSource(expression).expression)
        #expect(syntax.expressionKind == .tuple)
        #expect(syntax.operands.map(\.expressionKind) == [.setMap, .parentheses, .parentheses])
        #expect(syntax.operands[1].operands.first?.expressionKind == .quantified)
        let conditional = try #require(syntax.operands[2].operands.first)
        #expect(conditional.expressionKind == .conditional)
        #expect(conditional.operands.last?.expressionKind == .caseExpression)
        #expect(syntax.description ==
            #"<<{item : item \in {1, 2}}, (\A item \in {item \in {1, 2} : (item = 2)} : (item = 2)), (IF TRUE THEN 1 ELSE CASE TRUE -> 2 [] OTHER -> 3)>>"#)
    }

    @Test("Configured words stay typed through the arithmetic call and ordered set operands")
    func configuredWords() throws {
        let compiled = try TLASpec(name: "Wire", variables: [], actions: [], invariants: []).compile()
        var renderer = CompiledTLARenderer(moduleName: "Wire", reservedNames: [], layout: compiled.layout,
            bindings: .init(), operators: compiled.semantics.operators, actions: [], functions: [])
        renderer.configuredInt64 = .init(prefix: "Wire")
        let ten = CompiledExpression.value(.integer(10))
        let two = CompiledExpression.value(.integer(2))
        let negative = CompiledExpression.value(.integer(-1))
        let sum = CompiledExpression(operation: .add, children: [ten, negative])
        let syntax = try #require(try renderer.stateSource(sum).expression)
        let tag = "\"__SwiftTLA_UTF8_V1__INT64\""
        let minusOne = "<<\(tag), -1, 65535, 65535, 65535>>"
        let positiveTen = "<<\(tag), 0, 0, 0, 10>>"
        let positiveTwo = "<<\(tag), 0, 0, 0, 2>>"
        #expect(syntax.expressionKind == .operatorApplication)
        #expect(syntax.operands.dropFirst().map(\.expressionKind) == [.tuple, .tuple])
        #expect(syntax.description == "WireAdd(\(positiveTen), \(minusOne))")

        let set = CompiledExpression(operation: .setLiteral, children: [two, ten, negative])
        let written = try #require(try renderer.stateSource(set).expression)
        #expect(written.expressionKind == .setEnumeration)
        #expect(written.operands.map(\.expressionKind) == [.tuple, .tuple, .tuple])
        #expect(written.description == "{\(minusOne), \(positiveTen), \(positiveTwo)}")
    }

    @Test("An emitted assignment and its temporal action frame keep the typed variable operand")
    func actionAndTemporalFrame() throws {
        let compiled = try TLASpec(name: "Frame", variables: [.init(name: "flag", initial: .bool(false))],
            actions: [], invariants: []).compile()
        let id = try #require(compiled.layout.variables.first?.id)
        let renderer = CompiledTLARenderer(moduleName: "Frame", reservedNames: [], layout: compiled.layout,
            bindings: .init(), operators: compiled.semantics.operators, actions: [], functions: [])
        let assignment = try #require(try renderer.actionSource(.assign(id, .value(.boolean(true)))).expression)
        #expect(assignment.expressionKind == .infix(.equal))
        #expect(assignment.operands.first?.expressionKind == .prime)
        #expect(assignment.description == "flag' = TRUE")

        let step = CompiledExpression(operation: .stutteringStep, children: [.stateVariable(id), .value(.boolean(true))])
        let predicate = CompiledStateQuery(expression: step, enabledActions: [])
        let temporal = try #require(try renderer.temporalSource(.always(predicate)).expression)
        #expect(temporal.expressionKind == .alwaysStuttering)
        #expect(temporal.operands.map(\.expressionKind) == [.parentheses, .parentheses])
        #expect(temporal.description == "[][(IF (flag = (flag)') THEN TRUE ELSE TRUE)]_(flag)")
    }
}
