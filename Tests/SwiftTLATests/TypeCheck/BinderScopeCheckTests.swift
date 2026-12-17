@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// Each form below holds one read of its binder. The read is legal in exactly one operand.
struct BinderScopeCheckTests {
    private static let binder = BinderID(ordinal: 0)
    private static let other = BinderID(ordinal: 1)
    private let read = IRExpr.boundValue(BinderScopeCheckTests.binder)
    private let zero = IRExpr.value(.integer(0))

    private func accepts(_ expression: IRExpr, in scope: IRStructuralScope = .init(),
                         operators: CompiledOperators = .init()) -> Bool {
        var scopes = BinderScopeCheck(parameters: [], operators: operators)
        do {
            try scopes.require(expression, in: scope, at: "expression")
            return true
        } catch {
            #expect((error as? CompilationDiagnostic)?.path == "expression.binder[0]")
            return false
        }
    }

    @Test("A LET, a quantifier, a set or function form and a selection declare their binder for the body only")
    func singleBinderForms() {
        let binder = Self.binder
        let forms: [(name: String, inBody: IRExpr, inDomain: IRExpr)] = [
            ("letValue", .letValue(binder, zero, read), .letValue(binder, read, zero)),
            ("setFilter", .setFilter(zero, binder, read), .setFilter(read, binder, zero)),
            ("setMap", .setMap(read, binder, zero), .setMap(zero, binder, read)),
            ("functionLiteral", .functionLiteral(zero, binder, read), .functionLiteral(read, binder, zero)),
            ("forAll", .forAll(zero, binder, read), .forAll(read, binder, zero)),
            ("exists", .exists(zero, binder, read), .exists(read, binder, zero)),
            ("choose", .choose(zero, binder, read), .choose(read, binder, zero)),
            ("sequenceSelect", .sequenceSelect(zero, binder, read), .sequenceSelect(read, binder, zero))
        ]
        for form in forms {
            #expect(accepts(form.inBody), "\(form.name) body")
            #expect(!accepts(form.inDomain), "\(form.name) domain")
        }
    }

    @Test("A fold declares its member and its accumulator for the combining body only")
    func foldForms() {
        func fold(member: BinderID, accumulator: BinderID, body: IRExpr, initial: IRExpr, sequence: IRExpr) -> IRExpr {
            .init(operation: .foldFunction(.init(member: member, accumulator: accumulator, direction: .right,
                body: body, initial: initial, sequence: sequence)), children: [])
        }
        #expect(accepts(fold(member: Self.binder, accumulator: Self.other, body: read, initial: zero, sequence: zero)))
        #expect(accepts(fold(member: Self.other, accumulator: Self.binder, body: read, initial: zero, sequence: zero)))
        #expect(!accepts(fold(member: Self.binder, accumulator: Self.other, body: zero, initial: read, sequence: zero)))
        #expect(!accepts(fold(member: Self.other, accumulator: Self.binder, body: zero, initial: zero, sequence: read)))
    }

    @Test("A payload name belongs to its own arm, and a name in a CASE condition does not reach the value")
    func selectionForms() throws {
        let first = CompiledVariantCase(name: "first", labels: nil, payload: [.int])
        let second = CompiledVariantCase(name: "second", labels: nil, payload: [.int])
        func select(subject: IRExpr, first firstBody: IRExpr, second secondBody: IRExpr) throws -> IRExpr {
            try .init(operation: .variantSwitch(.init(variant: .init(name: "Choice", cases: [first, second]), subject: subject,
                first: .init(declaration: first, binders: [Self.binder], body: firstBody),
                remaining: [.init(declaration: second, binders: [Self.other], body: secondBody)])), children: [])
        }
        #expect(try accepts(select(subject: zero, first: read, second: zero)))
        #expect(try !accepts(select(subject: zero, first: zero, second: read)))
        #expect(try !accepts(select(subject: read, first: zero, second: zero)))

        let declared = IRExpr.letValue(Self.binder, zero, read)
        #expect(accepts(.caseExpr(.init(condition: declared, value: zero), [], otherwise: nil)))
        #expect(!accepts(.caseExpr(.init(condition: declared, value: read), [], otherwise: nil)))
    }

    @Test("One read shared by two scopes is accepted where both declare its binder and rejected where one does not")
    func sharedRead() {
        let inside = IRExpr.letValue(Self.binder, zero, read)
        #expect(accepts(.tupleLiteral([inside, .forAll(zero, Self.binder, read)])))
        #expect(!accepts(.tupleLiteral([inside, read])))
        #expect(!accepts(.tupleLiteral([read, inside])))
        #expect(accepts(.tupleLiteral([inside, read]), in: .init().binding(Self.binder)))
        #expect(!accepts(read, in: .init().binding(Self.other)))
    }

    @Test("A local operator and a lambda can read the values declared around them, and only there")
    func capturedReads() {
        let id = OperatorID(ordinal: 0)
        var operators = CompiledOperators()
        operators.register(.init(id: id, parameters: [.value(Self.other)], domain: nil,
            body: .tupleLiteral([read, .boundValue(Self.other)]), isRecursive: false,
            capturedBindings: [Self.binder], enclosingBindings: [Self.binder], referencedOperators: []))
        let local = IRExpr.letIn([id], .operatorApplication(.reference(id, arity: 1), [.value(zero)]))
        let direct = IRExpr.operatorApplication(.lambda(id, arity: 1), [.value(zero)])
        let passed = IRExpr.operatorApplication(.reference(.init(ordinal: 1), arity: 1), [.operator(.lambda(id, arity: 1))])
        for use in [local, direct, passed] {
            #expect(accepts(.letValue(Self.binder, zero, use), operators: operators))
            #expect(!accepts(use, operators: operators))
        }
        let argument = IRExpr.operatorApplication(.reference(.init(ordinal: 1), arity: 1), [.value(read)])
        #expect(!accepts(argument, operators: operators))
    }

    @Test("The innermost of 1,024 nested declarations can read the outermost one")
    func deepNesting() {
        var body = read
        for ordinal in (1..<1_024).reversed() { body = .letValue(.init(ordinal: ordinal), zero, body) }
        #expect(accepts(.letValue(Self.binder, zero, body)))
        #expect(!accepts(body))
    }
}
