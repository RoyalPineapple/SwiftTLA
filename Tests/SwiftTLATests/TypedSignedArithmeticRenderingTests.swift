import Testing
@testable import SwiftTLA

struct TypedSignedArithmeticRenderingTests {
    @Test("Signed division retains both typed bindings and the exact normalized quotient under modulo",
          arguments: [CompiledOperation.divide, .integerDivide])
    func nestedSignedDivision(operation: CompiledOperation) throws {
        let compiled = try TLASpec(name: "Signed", variables: [], actions: [], invariants: []).compile()
        let renderer = CompiledTLARenderer(moduleName: "Signed", reservedNames: ["__Signed_dividend0"],
            layout: compiled.layout, bindings: .init(), operators: compiled.semantics.operators, actions: [], functions: [])
        let three = CompiledExpression.value(.integer(3))
        let dividend = CompiledExpression(operation: .add, resultType: .int, children: [three, .value(.integer(2))])
        let division = CompiledExpression(operation: operation, resultType: .int, children: [dividend, .value(.integer(-2))])
        let modulo = CompiledExpression(operation: .modulo, resultType: .int, children: [division, three])

        let source = try #require(try renderer.stateSource(modulo).expression)
        let remainder = try #require(source.operands.first)
        let dividendBinding = try #require(remainder.operands.first?.operands.first)
        let divisorBinding = try #require(dividendBinding.operands.last?.operands.first)
        let normalized = try #require(divisorBinding.operands.last?.operands.first)
        #expect(remainder.expressionKind == .infix(.percent))
        #expect(dividendBinding.expressionKind == .letIn)
        #expect(divisorBinding.expressionKind == .letIn)
        #expect(normalized.expressionKind == .conditional)
        #expect(normalized.operands.map(\.expressionKind) == [.infix(.lessThan), .infix(.div), .infix(.div)])
        #expect(normalized.operands[1].operands.map(\.expressionKind) == [.parentheses, .parentheses])
        #expect(source.description ==
            #"((LET __Signed_dividend0_ == (3 + 2) IN (LET __Signed_divisor1 == -2 IN (IF __Signed_divisor1 < 0 THEN (-__Signed_dividend0_) \div (-__Signed_divisor1) ELSE __Signed_dividend0_ \div __Signed_divisor1))) % 3)"#)
    }

    @Test("The rendered divisor failures precede a failing dividend and keep their original guard spelling")
    func divisorFailurePrecedesDividend() throws {
        let compiled = try TLASpec(name: "Signed", variables: [.init(name: "result", initial: .int(0))],
            actions: [], invariants: []).compile()
        let target = try #require(compiled.layout.variables.first?.id)
        let renderer = CompiledTLARenderer(moduleName: "Signed", reservedNames: [],
            layout: compiled.layout, bindings: .init(), operators: compiled.semantics.operators, actions: [], functions: [])
        let overflow = CompiledExpression(operation: .add, resultType: .int,
            children: [.value(.integer(.max)), .value(.integer(1))])
        let divisor = CompiledExpression(operation: .modulo, resultType: .int,
            children: [.value(.integer(5)), .value(.integer(-2))])
        let division = CompiledExpression(operation: .divide, resultType: .int, children: [overflow, divisor])

        let failures = try renderer.evaluationFailures(.assign(target, division))
        try #require(failures.count == 5)
        guard case .divisionByZero = failures[0].kind, case .negativeModuloDivisor = failures[1].kind,
              case .overflow(.addition) = failures[2].kind, case .divisionByZero = failures[3].kind,
              case .overflow(.division) = failures[4].kind else {
            Issue.record("The modulo checks must precede the dividend overflow and the outer division checks")
            return
        }
        #expect(failures[0].predicate == "~(-2 # 0)")
        #expect(failures[1].predicate == "(IF -2 # 0 THEN ~(-2 > 0) ELSE FALSE)")
        #expect(failures[1].operands == "-2")
        #expect(failures[2].predicate.hasPrefix("(IF -2 # 0 THEN (IF -2 > 0 THEN "))
        let maximum = "((9 * 1000000000 + 223372036) * 1000000000 + 854775807)"
        #expect(failures[4].operands == "<<(\(maximum) + 1), (5 % -2)>>")

        let extreme = CompiledExpression(operation: .integerDivide, resultType: .int,
            children: [.value(.integer(.min)), .value(.integer(-1))])
        let extremeFailures = try renderer.evaluationFailures(.assign(target, extreme))
        try #require(extremeFailures.count == 2)
        let minimum = "((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)"
        #expect(extremeFailures[1].predicate ==
            "(IF -1 # 0 THEN ~((IF -1 # -1 THEN TRUE ELSE \(minimum) # \(minimum))) ELSE FALSE)")
        #expect(extremeFailures[1].operands == "<<\(minimum), -1>>")
    }

    @Test("An opaque qualified input retains its source in the legacy division span")
    func opaqueInput() throws {
        let compiled = try TLASpec(name: "Signed", variables: [.init(name: "value", initial: .int(0))],
            actions: [], invariants: []).compile()
        let id = try #require(compiled.layout.variables.first?.id)
        let renderer = CompiledTLARenderer(moduleName: "Signed", reservedNames: [],
            layout: compiled.layout, bindings: .init(), operators: compiled.semantics.operators, actions: [], functions: [])
        let expression = CompiledExpression(operation: .integerDivide, resultType: .int,
            children: [.stateVariable(id), .value(.integer(-2))])
        let source = try renderer.stateSource(expression, stateNames: [id: "Numbers!Dividend"])
        #expect(source.expression == nil)
        #expect(source.description ==
            #"(LET __Signed_dividend0 == Numbers!Dividend IN (LET __Signed_divisor1 == -2 IN (IF __Signed_divisor1 < 0 THEN (-__Signed_dividend0) \div (-__Signed_divisor1) ELSE __Signed_dividend0 \div __Signed_divisor1)))"#)
    }
}
