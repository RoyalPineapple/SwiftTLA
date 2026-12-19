import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct ProgramStructuralOccurrenceTests {
    /// Debug builds copy operations into many stack slots. At 64 bytes, exporting a model overflowed the 512 KB stack
    /// of a macOS test thread. Store a large payload with `indirect`.
    @Test("An operation stays small enough to export on a 512 KB stack")
    func operationsStaySmall() {
        #expect(MemoryLayout<CompiledOperation>.size <= 32)
    }

    @Test("An action visitor error escapes the walk before it reaches the next sibling")
    func rethrowsActionVisitorErrors() {
        enum Stop: Error { case destination, operand }
        let action = IRAction.and(.assign(.init(ordinal: 0), .value(.integer(1))), .guard_(.value(.boolean(true))))
        for mode in [IRStructuralMode.read, .rewrite] {
            var visits = 0
            #expect(throws: Stop.destination) {
                try action.traverse(scope: .init(), mode: mode, observe: { _, _ in throw Stop.destination }) { value, _, _ in
                    visits += 1
                    return value
                }
            }
            #expect(visits == 0)
            #expect(throws: Stop.operand) {
                try action.traverse(scope: .init(), mode: mode, observe: { _, _ in }) { _, _, _ in
                    visits += 1
                    throw Stop.operand
                }
            }
            #expect(visits == 1)
        }
    }

    @Test("An expression shared by two branches is visited in each lexical scope")
    func preservesActionOccurrences() {
        let first = BinderID(ordinal: 1)
        let second = BinderID(ordinal: 2)
        let target = VariableID(ordinal: 0)
        let common = IRExpr.value(.integer(42))
        let arm = IRExpr.value(.boolean(false)).recordingGuard(.authoredArm(10))
        let action = IRAction.ifElse(arm,
            .define(.write(first, target: target, failureArm: 0), .value(.integer(1)), .assign(target, common)),
            .define(.write(second, target: target, failureArm: 1), .value(.integer(2)), .assign(target, common)))
        var branches: [BinderID] = []
        _ = action.traverse(scope: .init(), mode: .read, observe: { _, _ in }) { expression, scope, role in
            if case .assignmentValue(target) = role, expression.hasSameOccurrence(as: common),
               case .binding(let binder, .none) = scope.bindings {
                branches.append(binder)
            }
            return expression
        }
        #expect(branches == [first, second])

        let rewritten = action.map { $0.hasSameOccurrence(as: common) ? .value(.integer(43)) : $0 }
        guard case .ifElse(_, .define(.write(let left, let leftDestination, _), _, .assign(let leftTarget, let leftValue)),
                           .define(.write(let right, let rightDestination, _), _, .assign(let rightTarget, let rightValue))) = rewritten else {
            Issue.record("Rewriting changed ordered branches or destination roles")
            return
        }
        #expect(left == first && right == second)
        #expect(leftDestination == target && rightDestination == target)
        #expect(leftTarget == target && rightTarget == target)
        #expect(leftValue.operation == .value(.integer(43)) && rightValue.operation == .value(.integer(43)))
    }

    @Test("The structural action rewrite visits a deep body iteratively and retains guard provenance")
    func rewritesDeepAction() {
        let guardExpression = IRExpr.value(.boolean(true)).recordingGuard(.authoredArm(10))
        var action = IRAction.guard_(guardExpression)
        let common = IRExpr.value(.integer(0))
        for index in 0..<1_024 {
            action = .define(.local(BinderID(ordinal: index)), common, action)
        }
        var visits = 0
        var rebuilt = action.map { expression in
            visits += 1
            if expression.hasSameOccurrence(as: guardExpression) { return .value(.boolean(false)) }
            return expression
        }
        #expect(visits == 1_025)
        var binders = 0
        while case .define(_, _, let child) = rebuilt {
            binders += 1
            rebuilt = child
        }
        #expect(binders == 1_024)
        guard case .guard_(let guardResult) = rebuilt else {
            Issue.record("Expected the original guard role")
            return
        }
        #expect(guardResult.operation == .value(.boolean(false)))
        #expect(guardResult.authoredArmOffset == 10)
    }

    @Test("Fold rewrites keep distinct occurrences and distinguish the body from an equal base")
    func preservesFoldOperands() throws {
        let body = IRExpr.value(.integer(2))
        let initial = IRExpr.value(.integer(2))
        let sequence = IRExpr.value(.tuple([.integer(9)]))
        let fold = CompiledFold(member: .init(ordinal: 0), accumulator: .init(ordinal: 1),
            direction: .right, body: body, initial: initial, sequence: sequence)
        let expression = IRExpr(operation: .foldFunction(fold), resultType: .int, children: [])

        var forward: [IRExpr.OperandRole] = []
        var reverse: [IRExpr.OperandRole] = []
        expression.forEachStructuralOperand { role, _ in forward.append(role) }
        expression.forEachStructuralOperand(reversed: true) { role, _ in reverse.append(role) }
        #expect(forward == [.fold(.body), .fold(.initial), .fold(.sequence)])
        #expect(reverse == Array(forward.reversed()))
        #expect(!body.hasSameOccurrence(as: initial))

        let replacement = IRExpr.value(.integer(7))
        let rewritten = try #require(expression.mapStructuredOperands { role, operand in
            role == .fold(.body) ? replacement : operand
        })
        guard case .foldFunction(let resolved) = rewritten.operation else {
            Issue.record("The fold lost its structured operands during rewrite")
            return
        }
        #expect(resolved.member == fold.member && resolved.accumulator == fold.accumulator)
        #expect(resolved.direction == fold.direction)
        #expect(resolved.body.hasSameOccurrence(as: replacement))
        #expect(resolved.initial.hasSameOccurrence(as: initial))
        #expect(resolved.sequence.hasSameOccurrence(as: sequence))

        let evaluator = IREvaluator(variableValues: [:], operators: .init())
        #expect(try evaluator.evaluate(expression) == .integer(2))
        #expect(try evaluator.evaluate(rewritten) == .integer(7))
        let swapped = try #require(rewritten.mapStructuredOperands { role, operand in
            switch role {
            case .fold(.body): resolved.initial
            case .fold(.initial): resolved.body
            default: operand
            }
        })
        #expect(try evaluator.evaluate(swapped) == .integer(2))
    }
}
