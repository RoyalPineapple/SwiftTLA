import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import SwiftTLAExport
import Testing

struct LocalOperatorNameExportTests {
    private func export(_ body: String, members: String = "") throws -> String {
        try checkedModel(source: """
            @TLAModel struct LocalNames {
                private(set) var count = 0
                \(members)
                @Action mutating func advance() {
                    \(body)
                }
            }
            """, declaration: "LocalNames").exported().tla
    }

    @Test("a local operator uses the authored names of its owner and declaration")
    func exportsLocalOperatorName() throws {
        let source = try export("""
            func ChooseCount(_ number: Int) -> Int { number < count ? count : number }
            count = ChooseCount(41)
            """)
        #expect(source.contains("\nadvance_ChooseCount(number) == IF number < count THEN count ELSE number\n"))
        #expect(source.contains("\nadvance == count' = advance_ChooseCount(41)\n"))
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("a recursive local operator calls itself under its qualified name")
    func exportsRecursiveLocalOperator() throws {
        let source = try export("""
            func Down(_ number: Int) -> Int { number == 0 ? 0 : Down(number - 1) }
            count = Down(4)
            """)
        #expect(source.contains("\nRECURSIVE advance_Down(_)\n"))
        #expect(source.contains("\nadvance_Down(number) == IF number = 0 THEN 0 ELSE "
            + "IF number > 0 THEN advance_Down(number - 1) ELSE Assert(FALSE, \"No progress in advance_Down\")\n"))
        #expect(source.contains("\nadvance == count' = advance_Down(4)\n"))
    }

    @Test("a local name and a bound variable in another scope stay distinct")
    func avoidsBoundVariable() throws {
        let source = try export("""
            func item(_ number: Int) -> Int { number < 1 ? 1 : number }
            count = item(41)
            """, members: "@Invariant var Small: Bool { Set([1, 2]).allSatisfy { item in item < 9 } }")
        #expect(source.contains("\nadvance_item(number) == IF number < 1 THEN 1 ELSE number\n"))
        #expect(source.contains("\nadvance == count' = advance_item(41)\n"))
        #expect(source.contains("(\\A item \\in {1, 2} : item < 9)"))
        #expect(!source.contains("\nitem("))
    }

    @Test("two uses of the same local operator share one definition")
    func sharesEqualLocalOperators() throws {
        let source = try export("""
            func Step(_ number: Int) -> Int { number < 1 ? 1 : number }
            count = Step(1) < Step(2) ? 1 : 0
            """)
        #expect(source.split(separator: "\n").filter { $0.hasPrefix("advance_Step(") }
            == ["advance_Step(number) == IF number < 1 THEN 1 ELSE number"])
        #expect(source.contains("\nadvance == count' = (IF advance_Step(1) < advance_Step(2) THEN 1 ELSE 0)\n"))
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("two local operators with the same name and different bodies stay distinct")
    func repeatedLocalName() throws {
        let source = try export("""
            func Left() -> Int {
                func Step(_ number: Int) -> Int { number < 1 ? 1 : number }
                return Step(0)
            }
            func Right() -> Int {
                func Step(_ number: Int) -> Int { number < 2 ? 2 : number }
                return Step(0)
            }
            count = Left() < Right() ? 1 : 0
            """)
        #expect(source.contains("\nadvance_Left_Step(number) == IF number < 1 THEN 1 ELSE number\n"))
        #expect(source.contains("\nadvance_Right_Step(number) == IF number < 2 THEN 2 ELSE number\n"))
        #expect(source.contains("\nadvance_Left == advance_Left_Step(0)\n"))
        #expect(source.contains("\nadvance_Right == advance_Right_Step(0)\n"))
        #expect(source.contains("\nadvance == count' = (IF advance_Left < advance_Right THEN 1 ELSE 0)\n"))
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("the local and the action can have the same Swift name")
    func avoidsDeclaration() throws {
        let source = try export("""
            func advance(_ number: Int) -> Int { number < 1 ? 1 : number }
            count = advance(41)
            """)
        #expect(source.contains("\nadvance_advance(number) == IF number < 1 THEN 1 ELSE number\n"))
        #expect(source.contains("\nadvance == count' = advance_advance(41)\n"))
        #expect(!source.contains("\nadvance("))
    }

    @Test("a model with an algorithm uses the local name")
    func exportsLocalNameBesideAnAlgorithm() throws {
        let source = """
            @TLAModel
            struct LocalSteps {
                private(set) var count = 0

                @TLAName("LocalSteps") @Process
                private static func run() async throws {
                    try await advance()
                }

                @Step private mutating func advance() {
                    count = Self.Outer(count)
                }

                static func Outer(_ input: Int) -> Int {
                    func Inner(_ n: Int) -> Int { n + input }
                    return Inner(1)
                }
            }
            """
        let text = try checkedModel(source: source, declaration: "LocalSteps").exported().tla
        #expect(text.contains("\nOuter_Inner(n, input) == n + input\n"))
        #expect(text.contains("\nOuter(input) == Outer_Inner(1, input)\n"))
        #expect(!text.contains("resolvedFunction"))
    }

    @Test("a nullary local in value position is a native call without arguments")
    func nullaryLocalInValuePosition() throws {
        let checked = try checkedModel(source: """
            @TLAModel struct InvariantLocal {
                private(set) var count = 0
                @Action mutating func advance() { count = 1 }
                @Invariant var Check: Bool {
                    func item() -> Bool { true }
                    return item() && count <= 1
                }
            }
            """, declaration: "InvariantLocal")
        let check = try #require(checked.claims.first { $0.name.swift == "Check" })
        guard case .apply(.and, let operands) = check.condition.kind, operands.count == 2,
              case .call(let helper, let arguments) = operands[0].kind,
              case .apply(.intLessOrEqual, let comparison) = operands[1].kind, comparison.count == 2,
              case .field(let field) = comparison[0].kind else {
            Issue.record("Expected a nullary call and a state comparison in the checked claim")
            return
        }
        #expect(checked.helpers[helper.index].name.tla == "Check_item")
        #expect(checked.helpers[helper.index].parameters.isEmpty)
        #expect(arguments.isEmpty)
        #expect(checked.helpers[helper.index].value.kind == .bool(true))
        #expect(operands.map(\.type) == [.bool, .bool])
        #expect(checked.fields[field.index].name.swift == "count")
        #expect(comparison[1].kind == .int(1))

        // The intermediate compiler still accepts a bare nullary operator reference.
        // Exercise that path in an executable assignment and keep the mutation control.
        let local = StateExpr.letIn([LocalOperator("item", body: .bool(true))], .variable("item"))
        let compiled = try TLASpec(name: "ActionLocal", variables: [
            .init(name: "count", initial: .int(0)), .init(name: "accepted", initial: .bool(false))
        ], actions: [.init(name: "advance", body: .assign(.named("accepted"),
            .and(local, .lessOrEqual(.variable("count"), .int(1)))))], invariants: []).compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let count = try #require(compiled.layout.testVariableID(named: "count"))
        let accepted = try #require(compiled.layout.testVariableID(named: "accepted"))
        let action = try #require(program.behavior.actions.first)
        var assignments: [IRExpr] = []
        _ = action.traverse(mode: .read, observe: { _, _ in }) { expression, _, role in
            if case .assignmentValue(let target) = role, target == accepted { assignments.append(expression) }
            return expression
        }
        try #require(assignments.count == 1)
        for value in [1, 2] {
            let evaluator = IREvaluator(variableValues: [count: .integer(value)],
                operators: compiled.semantics.operators, functions: program.functions)
            #expect(try evaluator.evaluate(assignments[0]) == .boolean(value == 1))
        }
    }

    @Test("an invariant exports its local operator under a qualified name")
    func invariantLocalOperatorExports() throws {
        let text = try export("count = 1", members: """
            @Invariant var Check: Bool {
                func item() -> Bool { true }
                return item() && count <= 1
            }
            """)
        #expect(text.contains("\nCheck_item == TRUE\n"))
        #expect(text.contains("\nCheck == Check_item /\\ count <= 1\n"))
    }

    @Test("two locals of one name inside one invariant belong to different scopes")
    func siblingLocalsKeepDistinctNames() throws {
        let text = try export("count = 1", members: """
            @Invariant var Check: Bool {
                func left() -> Bool { func item() -> Bool { true }; return item() }
                func right() -> Bool { func item() -> Bool { count <= 1 }; return item() }
                return left() && right()
            }
            """)
        #expect(text.contains("\nCheck_left_item == TRUE\n"))
        #expect(text.contains("\nCheck_right_item == count <= 1\n"))
        #expect(text.contains("\nCheck_left == Check_left_item\n"))
        #expect(text.contains("\nCheck_right == Check_right_item\n"))
        #expect(text.contains("\nCheck == Check_left /\\ Check_right\n"))
        #expect(!text.contains("resolvedFunction"))
    }

    @Test("locals in an action and in an initial value are called by qualified name")
    func actionAndInitialLocals() throws {
        let text = try checkedModel(source: """
            @TLAModel struct ActionLocal {
                private(set) var count: Int
                init() { count = Self.initial() }
                private static func initial() -> Int {
                    func Start() -> Int { 2 }
                    return Start()
                }
                @Action mutating func advance() {
                    func AtLeastThree(_ number: Int) -> Int { number < 3 ? 3 : number }
                    count = AtLeastThree(count)
                }
            }
            """, declaration: "ActionLocal").exported().tla
        #expect(text.contains("\ninitial_Start == 2\n"))
        #expect(text.contains("\ninitial == initial_Start\n"))
        #expect(text.contains("\nadvance_AtLeastThree(number) == IF number < 3 THEN 3 ELSE number\n"))
        #expect(text.contains("\nadvance == count' = advance_AtLeastThree(count)\n"))
        #expect(text.contains("\nInit == count = initial\n"))
    }
}
