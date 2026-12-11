@testable import SwiftTLA
import Testing

/// Expression outlining shares one definition between occurrences of the same arithmetic, and only
/// between those: the value numbering it runs keeps different operations in different classes.
struct ExpressionOutliningSharingTests {
    private static let variable = VariableID(ordinal: 0)

    private static func int(_ operation: CompiledOperation, _ children: [CompiledExpression] = []) -> CompiledExpression {
        CompiledExpression(operation: operation, resultType: .int, children: children)
    }

    /// `((x + 1) + (x + 1)) <top> (x + 1)`, built from fresh occurrences each time. Its cost is four, the
    /// least cost that is outlined.
    private static func tree(top: CompiledOperation) -> CompiledExpression {
        func step() -> CompiledExpression { int(.add, [int(.stateVariable(variable)), int(.value(.integer(1)))]) }
        return int(top, [int(.add, [step(), step()]), step()])
    }

    @Test("two occurrences of the same arithmetic share one definition that reads the variable")
    func sharesEqualArithmetic() throws {
        let first = Self.tree(top: .add)
        let second = Self.tree(top: .add)
        let outlining = try ExpressionOutlining(roots: [first, second], parameters: [])
        #expect(outlining.definitions.count == 1)
        #expect(outlining.uses[first] == 0)
        #expect(outlining.uses[second] == 0)
        #expect(outlining.definitions.first?.inputs.map(\.operation) == [.stateVariable(Self.variable)])
    }

    @Test("arithmetic that differs only in its last operation shares nothing")
    func keepsDifferentOperationsApart() throws {
        let sum = Self.tree(top: .add)
        let product = Self.tree(top: .multiply)
        let outlining = try ExpressionOutlining(roots: [sum, product], parameters: [])
        #expect(outlining.definitions.isEmpty)
        #expect(outlining.uses.isEmpty)
    }
}
