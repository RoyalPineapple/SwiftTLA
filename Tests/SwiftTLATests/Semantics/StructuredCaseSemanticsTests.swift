import SwiftTLA
import SwiftTLAExport
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

struct StructuredCaseSemanticsTests {
    @Test("CASE evaluates the first selected value and leaves later tests and overflow unread")
    func interpreterReachesOnlySelectedCaseOperands() throws {
        let evaluator = try makeEvaluator()
        let yes = IRExpr.value(.boolean(true))
        let no = IRExpr.value(.boolean(false))
        let seven = IRExpr.value(.integer(7))
        let nineteen = IRExpr.value(.integer(19))
        let overflow = IRExpr(operation: .add, resultType: .int, children: [.value(.integer(.max)), .value(.integer(1))])
        let failingCondition = IRExpr(operation: .equal, resultType: .bool, children: [overflow, seven])
        let selected = IRExpr.caseExpr(.init(condition: yes, value: seven), [
            .init(condition: yes, value: overflow), .init(condition: failingCondition, value: nineteen)
        ], otherwise: overflow)
        #expect(try evaluator.evaluate(selected) == .integer(7))
        #expect(try evaluator.evaluate(.caseExpr(.init(condition: no, value: overflow), [], otherwise: nineteen)) == .integer(19))
        #expect(throws: EvalError.noMatchingCase) {
            try evaluator.evaluate(.caseExpr(.init(condition: no, value: overflow), [], otherwise: nil))
        }
        #expect(throws: EvalError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try evaluator.evaluate(.caseExpr(.init(condition: failingCondition, value: seven), [
                .init(condition: yes, value: nineteen)
            ], otherwise: nil))
        }
    }

    @Test("Deep CASE checking and specialization retain the condition, value and default at every level")
    func deepSelection() throws {
        let depth = 512
        var value = StateExpr.int(73)
        for index in 0..<depth {
            value = .firstMatch((when: .bool(false), then: .int(index)), fallback: value)
        }
        let spec = TLASpec(name: "DeepSelection", variables: [.init(name: "result", initialization: .expression(value), origin: .source)],
            actions: [], invariants: [])
        let program = try Pipeline.typedIR(Pipeline.lower(spec), types: SourceTypeResolver())
        guard case .value(let root) = program.behavior.initializations.first?.initialization else {
            Issue.record("Missing deterministic initializer")
            return
        }
        var cursor = root
        for index in (0..<depth).reversed() {
            guard case .caseExpr(let selection) = cursor.computation.operation,
                  selection.branchCount == 1, selection.lastBranch.condition.booleanConstant == false,
                  selection.lastBranch.value.computation.operation == .value(.integer(index)),
                  let next = selection.otherwise else {
                Issue.record("Lost CASE operand at arm \(index)")
                return
            }
            cursor = next
        }
        #expect(cursor.computation.operation == .value(.integer(73)))
        #expect(try makeEvaluator().evaluate(root) == .integer(73))
    }

    @Test("Rebuilding retains CASE arm occurrences and the separate default", arguments: [false, true])
    func rebuildingPreservesCaseArms(hasSecond: Bool) throws {
        let first = CompiledCaseBranch(condition: .value(.boolean(false)), value: .value(.integer(7)))
        let second = CompiledCaseBranch(condition: .value(.boolean(false)), value: .value(.integer(7)))
        let otherwise = IRExpr.value(.integer(19))
        let expression = IRExpr.caseExpr(first, hasSecond ? [second] : [], otherwise: otherwise)
        guard case .caseExpr(let original) = expression.operation else {
            Issue.record("Expected a selection")
            return
        }
        let rewritten = IRExpr(operation: .caseExpr(original.mapOperands { _, operand in operand }),
            resultType: .int, children: [])
        guard case .caseExpr(let selection) = rewritten.operation else {
            Issue.record("Rebuilding changed the CASE operation")
            return
        }
        let replacement = IRExpr.value(.integer(23))
        let substituted = original.mapOperands { role, operand in
            role == .value(0) ? replacement : operand
        }
        #expect(substituted.branch(at: 0).value.hasSameOccurrence(as: replacement))
        #expect(substituted.otherwise?.hasSameOccurrence(as: otherwise) == true)
        if hasSecond { #expect(substituted.lastBranch.value.hasSameOccurrence(as: second.value)) }
        let expectedLast = hasSecond ? second : first
        #expect(selection.branchCount == (hasSecond ? 2 : 1))
        #expect(selection.branch(at: 0).condition.hasSameOccurrence(as: first.condition))
        #expect(selection.branch(at: 0).value.hasSameOccurrence(as: first.value))
        #expect(selection.lastBranch.condition.hasSameOccurrence(as: expectedLast.condition))
        #expect(selection.lastBranch.value.hasSameOccurrence(as: expectedLast.value))
        #expect(selection.otherwise?.hasSameOccurrence(as: otherwise) == true)
        #expect(try makeEvaluator().evaluate(rewritten) == .integer(19))
    }

    @Test("Variant-to-CASE lowering binds only the selected declaration's payload")
    func interpreterKeepsVariantPayloadsWithTheirArms() throws {
        let evaluator = try makeEvaluator()
        let rejected = BinderID(ordinal: 0)
        let selected = BinderID(ordinal: 1)
        let first = CompiledVariantCase(name: "first", labels: ["wrongField"], payload: [.int], tagField: "kind")
        let second = CompiledVariantCase(name: "second", labels: ["amount"], payload: [.int], tagField: "kind")
        let payload = IRExpr.value(.record(.init([
            .init(key: .string("kind"), value: .string("second")),
            .init(key: .string("amount"), value: .integer(19))
        ])))
        let selection = try CompiledVariantSwitch(variant: .init(name: "Choice", cases: [first, second]), subject: payload,
            first: .init(declaration: first, binders: [rejected], body: .boundValue(rejected)),
            remaining: [.init(declaration: second, binders: [selected], body: .boundValue(selected))])
        let variant = IRExpr(operation: .variantSwitch(selection), resultType: .int, children: [])
        #expect(try evaluator.evaluate(variant) == .integer(19))
    }

    /// The subject is `debit(from: 3, to: 5)`. Its arm returns 7, or `from - to = -2`.
    @Test("Swapping two arms or two payload names of the same type changes the selected value")
    func sameTypedVariantSwapsAreObserved() throws {
        let evaluator = try makeEvaluator()
        let debit = CompiledVariantCase(name: "debit", labels: ["from", "to"], payload: [.int, .int])
        let credit = CompiledVariantCase(name: "credit", labels: ["from", "to"], payload: [.int, .int])
        let transfer = CompiledVariantType(name: "Transfer", cases: [debit, credit])
        let subject = IRExpr.value(.record(.init([
            .init(key: .string("tag"), value: .string("debit")),
            .init(key: .string("from"), value: .integer(3)),
            .init(key: .string("to"), value: .integer(5))
        ])))
        func select(_ arms: [CompiledVariantArm]) throws -> CompiledValue {
            let selection = try CompiledVariantSwitch(variant: transfer, subject: subject, first: arms[0],
                remaining: Array(arms.dropFirst()))
            return try evaluator.evaluate(.init(operation: .variantSwitch(selection), resultType: .int, children: []))
        }
        let seven = IRExpr.value(.integer(7)), nineteen = IRExpr.value(.integer(19))
        #expect(try select([.init(declaration: debit, binders: [nil, nil], body: seven),
                            .init(declaration: credit, binders: [nil, nil], body: nineteen)]) == .integer(7))
        #expect(try select([.init(declaration: debit, binders: [nil, nil], body: nineteen),
                            .init(declaration: credit, binders: [nil, nil], body: seven)]) == .integer(19))
        let from = BinderID(ordinal: 0), to = BinderID(ordinal: 1)
        let difference = IRExpr(operation: .subtract, resultType: .int, children: [.boundValue(from), .boundValue(to)])
        #expect(try select([.init(declaration: debit, binders: [from, to], body: difference)]) == .integer(-2))
        #expect(try select([.init(declaration: debit, binders: [to, from], body: difference)]) == .integer(2))
    }

    @Test("A switch rejects a repeated case, a wrong payload count and the cases of a different declaration")
    func malformedVariantSwitchesAreRejected() throws {
        let debit = CompiledVariantCase(name: "debit", labels: nil, payload: [.int])
        let credit = CompiledVariantCase(name: "credit", labels: nil, payload: [.int])
        let transfer = CompiledVariantType(name: "Transfer", cases: [debit, credit])
        let zero = IRExpr.value(.integer(0))
        let arm = try CompiledVariantArm(declaration: debit, binders: [nil], body: zero)
        #expect(throws: CompilationDiagnostic.self) {
            try CompiledVariantSwitch(variant: transfer, subject: zero, first: arm, remaining: [arm])
        }
        #expect(throws: CompilationDiagnostic.self) {
            try CompiledVariantArm(declaration: debit, binders: [nil, nil], body: zero)
        }
        let selection = try CompiledVariantSwitch(variant: transfer, subject: zero, first: arm, remaining: [])
        try selection.validateSubject(.named("Transfer"), in: .init(cases: [:], variants: ["Transfer": transfer]))
        // A declaration with the same name, case names and types, whose cases are in the other order.
        let foreign = CompiledVariantType(name: "Transfer", cases: [credit, debit])
        #expect(throws: CompilationDiagnostic.self) {
            try selection.validateSubject(.named("Transfer"), in: .init(cases: [:], variants: ["Transfer": foreign]))
        }
        #expect(throws: CompilationDiagnostic.self) {
            try selection.validateSubject(.int, in: .init(cases: [:], variants: ["Transfer": transfer]))
        }
    }

    @Test("Pinned TLC accepts first-match CASE and rejects the same-typed value swap",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func configuredTLCRetainsCaseOrder(swapped: Bool) throws {
        let name = swapped ? "OrderedCaseSwapped" : "OrderedCaseOriginal"
        let turn = try CheckedTurn(source: """
            @TLAModel struct \(name) {
                private(set) var result = 0
                @Action mutating func choose() throws {
                    try #when(result == 0)
                    result = result == 0 ? \(swapped ? 19 : 7) : result == 0 ? \(swapped ? 7 : 19) : 1 / result
                }
                @Invariant var AuthoredOutcome: Bool { result == 0 || result == 7 }
            }
            """, declaration: name)
        let outcome = try #require(TLAName("AuthoredOutcome"))
        let bundle = try turn.exported.comparisonBundle(checking: [outcome], checkDeadlock: false)
        let result = try pinnedTLCRun(bundle: bundle, id: swapped ? "case-values-swapped" : "case-first-match")
        if swapped {
            try #require(result.outcome == .safetyViolation, "\(result.output)")
            #expect(result.output.contains("Invariant AuthoredOutcome is violated"), "\(result.output)")
        } else {
            try #require(result.outcome == .completed, "\(result.output)")
            #expect(result.output.contains("2 distinct states found"), "\(result.output)")
        }
    }

    /// The arms are `result = 1 -> 7` and `result = 2 -> 19`. Nothing covers a start of 0.
    @Test("Pinned TLC takes the one matching arm and refuses a CASE that no arm matches and OTHER does not cover",
          .enabled(if: pinnedTLCIsInstalled), arguments: 0...2)
    func configuredTLCRejectsAnUnmatchedCase(start: Int) throws {
        let selected: Int? = [nil, 7, 19][start]
        // A Swift conditional always has a fallback. Use an independent TLA+ module
        // for the case where every arm misses and there is no OTHER.
        let allowed = selected.map { " \\/ result = \($0)" } ?? ""
        let source = """
            ---- MODULE CaseWithoutOther ----
            EXTENDS Integers
            VARIABLE result
            Init == result = \(start)
            Next == result < 3 /\\ result' = (CASE result = 1 -> 7 [] result = 2 -> 19)
            AuthoredOutcome == result = \(start)\(allowed)
            ====
            """
        let cfg = "INIT Init\nNEXT Next\nINVARIANT AuthoredOutcome\nCHECK_DEADLOCK FALSE\n"
        let run = try pinnedTLCRun(modules: [("CaseWithoutOther", source)], root: "CaseWithoutOther",
            cfg: cfg, id: "case-without-other-\(start)")
        let unmatched = "CASE with no conditions true."
        if selected == nil {
            // A violated invariant would mean that TLC found a successor. TLC must stop on the expression instead.
            guard case .failed = run.outcome else {
                Issue.record("TLC gave the unmatched CASE a value: \(run.outcome)\n\(run.output)")
                return
            }
            #expect(run.output.contains(unmatched), "\(run.output)")
        } else {
            try #require(run.outcome == .completed, "\(run.output)")
            #expect(run.output.contains("2 distinct states found"), "\(run.output)")
            #expect(!run.output.contains(unmatched), "\(run.output)")
        }
    }

    private func makeEvaluator() throws -> IREvaluator {
        let compilation = try TLASpec(name: "CaseEvaluator", variables: [], actions: [], invariants: []).compile()
        return IREvaluator(variableValues: [:], operators: compilation.semantics.operators)
    }

    @Test("The evaluator distinguishes an unmatched CASE from each selected result", arguments: 0...2)
    func unmatchedCase(start: Int) throws {
        let input = StateExpr.variable("input")
        let value = StateExpr.firstMatch(
            (when: .equal(input, .int(1)), then: .int(7)),
            (when: .equal(input, .int(2)), then: .int(19)))
        let values = [("input", TLAValue.int(start))]
        if start == 0 {
            #expect(throws: EvalError.noMatchingCase) { try compiledValue(value, values: values) }
        } else {
            #expect(try compiledValue(value, values: values) == .int(start == 1 ? 7 : 19))
        }
    }

    @Test("The evaluator takes the first of two matching arms and skips division by zero", arguments: [false, true])
    func overlappingCase(swapped: Bool) throws {
        let entry = StateExpr.equal(.variable("input"), .int(0))
        let value = StateExpr.firstMatch(
            (when: entry, then: .int(swapped ? 19 : 7)),
            (when: entry, then: .int(swapped ? 7 : 19)),
            (when: .bool(true), then: .integerDivide(.int(1), .int(0))))
        #expect(try compiledValue(value, values: [("input", .int(0))]) == .int(swapped ? 19 : 7))
    }
}
