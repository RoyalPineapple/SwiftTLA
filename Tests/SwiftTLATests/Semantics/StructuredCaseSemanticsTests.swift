import SwiftTLA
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
        let arms = [
            CompiledVariantArm(caseName: "first", labels: ["wrongField"], binders: [rejected], tag: "first", tagField: "kind"),
            CompiledVariantArm(caseName: "second", labels: ["amount"], binders: [selected], tag: "second", tagField: "kind")
        ]
        let payload = IRExpr.value(.record(.init([
            .init(key: .string("kind"), value: .string("second")),
            .init(key: .string("amount"), value: .integer(19))
        ])))
        let variant = IRExpr(operation: .variantSwitch(arms), resultType: .int,
            children: [payload, .boundValue(rejected), .boundValue(selected)])
        #expect(try evaluator.evaluate(variant) == .integer(19))
    }

    @Test("The native machine follows the first matching arm and distinguishes same-type value swaps")
    func generatedSwiftRetainsCaseOrder() throws {
        let modules = try [false, true].map { swapped in
            let name = modelName(swapped: swapped)
            var surface = GeneratedSurface(typeName: name)
            surface.namespace = true
            let compilation = try MacroCompilation(program: program(swapped: swapped, includeMissingCase: true), surface: surface)
            let members = try generatedMemberSource(for: compilation)
            return "enum \(name) {\n\(members)\n}"
        }
        let client = #"""
            @main struct Probe {
                static func main() throws {
                    var original = try OrderedCaseOriginal.Machine.makeMachine()
                    let entry = original.snapshot
                    do {
                        try original.send(.missing)
                        fatalError("An unmatched CASE committed a successor")
                    } catch NativeMachineEvaluationError.noMatchingCase {
                        guard original.snapshot == entry else {
                            fatalError("An unmatched CASE changed the original snapshot")
                        }
                    }
                    let originalTargets = try original.successors(for: .choose)
                    try original.send(.choose)
                    guard originalTargets.map(\.snapshot) == [original.snapshot] else {
                        fatalError("Original CASE visitation disagrees with public send")
                    }
                    print(original.state.result)

                    var swapped = try OrderedCaseSwapped.Machine.makeMachine()
                    let swappedTargets = try swapped.successors(for: .choose)
                    try swapped.send(.choose)
                    guard swappedTargets.map(\.snapshot) == [swapped.snapshot] else {
                        fatalError("Mutant CASE visitation disagrees with public send")
                    }
                    print(swapped.state.result)
                }
            }
            """#
        let output = try runExternalGeneratedConsumer((["import SwiftTLA"] + modules + [client]).joined(separator: "\n"))
        try #require(output.status == 0, "\(output.output)")
        #expect(output.output.split(whereSeparator: \.isNewline).map(String.init) == ["7", "19"])
    }

    @Test("Pinned TLC accepts first-match CASE and rejects the same-typed value swap",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func configuredTLCRetainsCaseOrder(swapped: Bool) throws {
        let compiled = try program(swapped: swapped)
        let rendered = try compiled.render(validation: nil)
        let bundle = try rendered.tlaBundle(checking: ["AuthoredOutcome"], checkDeadlock: false)
        let result = try pinnedTLCRun(bundle: bundle, id: swapped ? "case-values-swapped" : "case-first-match")
        if swapped {
            try #require(result.outcome == .safetyViolation, "\(result.output)")
            #expect(result.output.contains("Invariant AuthoredOutcome is violated"), "\(result.output)")
        } else {
            try #require(result.outcome == .completed, "\(result.output)")
            #expect(result.output.contains("2 distinct states found"), "\(result.output)")
        }
    }

    private func makeEvaluator() throws -> IREvaluator {
        let compilation = try TLASpec(name: "CaseEvaluator", variables: [], actions: [], invariants: []).compile()
        return IREvaluator(variableValues: [:], operators: compilation.semantics.operators)
    }

    private func modelName(swapped: Bool) -> String {
        swapped ? "OrderedCaseSwapped" : "OrderedCaseOriginal"
    }

    private func program(swapped: Bool, includeMissingCase: Bool = false) throws -> IRProgram {
        let name = modelName(swapped: swapped)
        let result = StateExpr.variable("result")
        let entry = StateExpr.equal(result, .int(0))
        let value = StateExpr.firstMatch(
            (when: entry, then: .int(swapped ? 19 : 7)),
            (when: entry, then: .int(swapped ? 7 : 19)),
            (when: .bool(true), then: .integerDivide(.int(1), .int(0))))
        let choose = NamedAction(name: "choose", body: .and(.guard_(entry), .assign(.named("result"), value)))
        var actions = [choose]
        if includeMissingCase {
            let missing = StateExpr.firstMatch((when: .lessThan(result, .int(0)), then: .int(9)))
            actions.append(.init(name: "missing", body: .assign(.named("result"), missing)))
        }
        let spec = TLASpec(name: name, variables: [.init(name: "result", initial: .int(0))], actions: actions,
            invariants: [.init(name: "AuthoredOutcome", body: .or(entry, .equal(result, .int(7))))])
        return try Pipeline.typedIR(Pipeline.lower(spec), types: SourceTypeResolver())
    }
}
