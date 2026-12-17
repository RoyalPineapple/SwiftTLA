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

    @Test("PlusCal structural sites retain assignment keys, destination and both alternatives")
    func preservesAuthoredAssignmentRoles() {
        let destination = VariableID(ordinal: 0)
        let assignment = CompiledAuthoredPlusCalStatement.set(
            target: .element(base: .function(base: .root(destination), key: .value(.integer(11))),
                             index: .value(.integer(12))),
            value: .value(.integer(13)))
        let step = CompiledAuthoredPlusCalStep(label: .init(ordinal: 0), statements: [
            .either([assignment], [.assert(.value(.boolean(false)))])
        ], loopCondition: nil)
        let plan = CompiledAuthoredPlusCalAlgorithmPlan(algorithmName: "Steps", name: "Steps",
            sequentialFairness: .none, shared: [], procedures: [], processes: [], sequentialSteps: [step],
            properties: [], translatorOwnedPropertyNames: [])
        var keys: [CompiledOperation] = []
        var values: [CompiledOperation] = []
        var conditions: [CompiledOperation] = []
        var destinations: [VariableID] = []
        _ = plan.traverse(mode: .read, observe: { node, scope in
            if case .plusCalDestination(let id) = node, case .sequential = scope.owner { destinations.append(id) }
        }) { expression, _, role in
            switch role {
            case .assignmentIndex: keys.append(expression.operation)
            case .assignmentValue(destination): values.append(expression.operation)
            case .condition: conditions.append(expression.operation)
            default: break
            }
            return expression
        }
        #expect(destinations == [destination])
        #expect(keys == [.value(.integer(11)), .value(.integer(12))])
        #expect(values == [.value(.integer(13))])
        #expect(conditions == [.value(.boolean(false))])

        let changed = plan.map { expression in
            expression.operation == .value(.integer(12)) ? .value(.integer(21)) : expression
        }
        guard case .either(let writes, let assertions)? = changed.sequentialSteps.first?.statements.first,
              case .set(.element(.function(.root(let root), let key), let index), let value)? = writes.first,
              case .assert(let condition)? = assertions.first else {
            Issue.record("Rewriting lost a PlusCal branch or altered the path roles")
            return
        }
        #expect(root == destination)
        #expect(key.operation == .value(.integer(11)))
        #expect(index.operation == .value(.integer(21)))
        #expect(value.operation == .value(.integer(13)))
        #expect(condition.operation == .value(.boolean(false)))
    }

    @Test("Nested PlusCal bodies are visited in source order and rebuilt with their own statements")
    func rebuildsNestedPlusCalBodies() {
        struct Stop: Error {}
        func number(_ value: Int) -> IRExpr { .value(.integer(value)) }
        let outer = BinderID(ordinal: 1)
        let inner = BinderID(ordinal: 2)
        let step = CompiledAuthoredPlusCalStep(label: .init(ordinal: 0), statements: [
            .ifElse(number(1), [
                .letBinding(variable: outer, value: number(2), [
                    .assert(number(3)), .with(variable: inner, source: number(4), [.when(number(5))])
                ]),
                .skip
            ], [.assert(number(6))]),
            .either([], [.assert(number(7)), .assert(number(8))])
        ], loopCondition: nil)
        let plan = CompiledAuthoredPlusCalAlgorithmPlan(algorithmName: "Nested", name: "Nested",
            sequentialFairness: .none, shared: [], procedures: [], processes: [], sequentialSteps: [step],
            properties: [], translatorOwnedPropertyNames: [])

        func integer(_ expression: IRExpr) -> Int {
            guard case .value(.integer(let value)) = expression.operation else { return -1 }
            return value
        }
        func text(_ statements: [CompiledAuthoredPlusCalStatement]) -> String {
            statements.map { statement in
                switch statement {
                case .assert(let value): "assert \(integer(value))"
                case .when(let value): "when \(integer(value))"
                case .skip: "skip"
                case .letBinding(let binder, let value, let body): "let \(binder.ordinal) = \(integer(value)) {\(text(body))}"
                case .with(let binder, let value, let body): "with \(binder.ordinal) in \(integer(value)) {\(text(body))}"
                case .ifElse(let value, let yes, let no): "if \(integer(value)) {\(text(yes))} else {\(text(no))}"
                case .either(let first, let second): "either {\(text(first))} or {\(text(second))}"
                default: "other"
                }
            }.joined(separator: "; ")
        }

        for mode in [IRStructuralMode.read, .rewrite] {
            var visits: [[Int]] = []
            _ = plan.traverse(mode: mode, observe: { _, _ in }) { expression, scope, _ in
                var visit = [integer(expression)]
                var bindings = scope.bindings
                while case .binding(let binder, let enclosing) = bindings {
                    visit.append(binder.ordinal)
                    bindings = enclosing
                }
                visits.append(visit)
                return expression
            }
            #expect(visits == [[1], [2], [3, 1], [4, 1], [5, 2, 1], [6], [7], [8]])

            var visited: [Int] = []
            #expect(throws: Stop.self) {
                try plan.traverse(mode: mode, observe: { _, _ in }) { expression, _, _ in
                    visited.append(integer(expression))
                    if visited.count == 4 { throw Stop() }
                    return expression
                }
            }
            #expect(visited == [1, 2, 3, 4])
        }

        let changed = plan.map { number(integer($0) + 100) }
        #expect(text(changed.sequentialSteps[0].statements) == """
            if 101 {let 1 = 102 {assert 103; with 2 in 104 {when 105}}; skip} else {assert 106}; \
            either {} or {assert 107; assert 108}
            """)
    }

    @Test("The program seal rejects a malformed operand in an unselected authored alternative")
    func validatesUnselectedAuthoredOperand() throws {
        let model = try compiledFixture(ScopedControlProjectionMachine.self, in: "ScopedControlProjectionFixtures.swift")
        let inputs = try SourceTypeResolver().resolve(in: model.specification)
        var checker = try TypeChecker(inputs: inputs)
        var storage = try specialize(checker.checkProgram(), inputs: inputs)
        let plan = try #require(storage.authoredAlgorithm)
        let step = try #require(plan.sequentialSteps.last)
        let valid = IRExpr(operation: .value(.boolean(true)), resultType: .bool, children: [])
        let malformed = IRExpr(operation: .value(.boolean(true)), resultType: .unknown, children: [])

        func withAlternative(_ assertion: IRExpr) -> CompiledAuthoredPlusCalAlgorithmPlan {
            let alternative = CompiledAuthoredPlusCalStatement.ifElse(valid, step.statements, [.assert(assertion)])
            let altered = CompiledAuthoredPlusCalStep(label: step.label, statements: [alternative], loopCondition: step.loopCondition)
            return .init(algorithmName: plan.algorithmName, name: plan.name, sequentialFairness: plan.sequentialFairness,
                shared: plan.shared, procedures: plan.procedures, processes: plan.processes,
                sequentialSteps: Array(plan.sequentialSteps.dropLast()) + [altered], properties: plan.properties,
                translatorOwnedPropertyNames: plan.translatorOwnedPropertyNames)
        }

        storage.authoredAlgorithm = withAlternative(valid)
        _ = try IRProgram(sealing: storage)
        storage.authoredAlgorithm = withAlternative(malformed)
        do {
            _ = try IRProgram(sealing: storage)
            Issue.record("The seal omitted the unselected authored assertion")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unresolvedGeneratedValueShape)
            #expect(diagnostic.path == "nativeMachine.expression.value")
        }
    }

}
