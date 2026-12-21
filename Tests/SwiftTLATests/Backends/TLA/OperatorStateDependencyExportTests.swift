import SwiftTLAGateCore
import SwiftTLAExport
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct OperatorStateDependencyExportTests {
    @Test("nested recursive eager helpers retain every state dependency and compilation terminates")
    func nestedEagerRecursion() throws {
        let source = Parser.parse(source: """
        @TLAModel
        struct NumericDependencyRepro {
            let input: [Int]
            private(set) var progress: [Int] = []
            private(set) var right: [Int] = []
            static func digits(_ count: Int) -> [Int] { count == 0 ? [] : [count] + digits(count - 1) }
            static func merge(_ lhs: [Int], _ rhs: [Int], at: Int) -> [Int] {
                let column = at == lhs.count ? 0 : lhs[at] + rhs[at]
                return at == lhs.count ? [] : [column] + merge(lhs, rhs, at: at + 1)
            }
            func fold(_ values: [Int], count: Int) -> [Int] {
                count == 0 ? [0] : Self.merge(fold(values, count: count - 1), Self.digits(values[count - 1]), at: 0)
            }
            var original: [Int] { fold(input, count: input.count) }
            @Invariant var correct: Bool {
                original == Self.merge(fold(progress, count: progress.count), fold(right, count: right.count), at: 0)
            }
            @Action mutating func advance() throws { try #when(progress.isEmpty); progress.append(1) }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let compilation = try CompiledModel(declaration: declaration).specification
        let invariant = try #require(compilation.semantics.behavior.invariants.first)
        #expect(invariant.loweredQuery == nil)
        let model = try #require(Gate.check(declaration: declaration).model)
        let dependencies = try #require(model.claimDependencies.first { $0.name.swift == "correct" })
        let fields = dependencies.inputs.fields.map { model.fields[$0.index].name.swift }
        #expect(Set(fields) == ["progress", "right"])
        #expect(dependencies.inputs.settings.map { model.settings[$0.index].name.swift } == ["input"])
    }

    @Test("Formal checks preserve state dependency through helper calls and recursive parameter demand")
    func preservesStateDependency() throws {
        func call(_ name: String, _ arguments: StateExpr...) -> StateExpr {
            .operatorApplication(.reference(name, arity: arguments.count), arguments.map { .value($0) })
        }
        let marked: StateExpr = .variable("marked")
        let stateRead = call("ReadRelay")
        let recursionParameters: [FormalParameter] = [
            .value("again", typeName: "Bool"), .value("subject", typeName: "Bool"),
        ]
        let again: StateExpr = .variable("again")
        let subject: StateExpr = .variable("subject")
        func invariant(_ name: String, _ body: StateExpr) -> NamedStatePredicate {
            NamedStatePredicate(name: name, body: body, reference: .init(name: name))
        }
        let spec = TLASpec(
            name: "OperatorStateDependency",
            variables: [NamedVar(name: "marked", initialization: .value(.bool(true)), generatedSwiftType: "Bool", origin: .source)],
            actions: [NamedAction(name: "ClearMark", body: .assign(.named("marked"), .bool(false)))],
            invariants: [
                invariant("ReadsThroughHelper", stateRead),
                invariant("ReadsDemandedArgument", call("KeepSecond", .bool(true), marked)),
                invariant("IgnoresFirstArgument", call("KeepSecond", marked, .bool(true))),
                invariant("ReadsThroughRecursion", call("RecurRelay", .bool(true), marked)),
            ],
            temporalProperties: [NamedTemporal(name: "AlwaysReadsMark", expr: .always(stateRead), bindings: [],
                reference: .init(name: "AlwaysReadsMark"))],
            formalOperatorDefinitions: [
                FormalOperatorDefinition(name: "ReadMark", parameters: [], body: marked),
                FormalOperatorDefinition(name: "ReadRelay", parameters: [], body: call("ReadMark")),
                FormalOperatorDefinition(name: "KeepSecond",
                    parameters: [.value("ignored", typeName: "Bool"), .value("used", typeName: "Bool")],
                    body: .variable("used")),
                FormalOperatorDefinition(name: "RecurRelay", parameters: recursionParameters, body: call("RecurOnce", again, subject)),
                FormalOperatorDefinition(name: "RecurOnce", parameters: recursionParameters,
                    body: .ifThenElse(again, call("RecurRelay", .bool(false), subject), subject)),
            ]
        )

        let compilation = try spec.compile()
        let invariants = compilation.semantics.behavior.invariants
        let actual = try invariants.map {
            try #require($0.loweredQuery).expression.stateRequirements(operators: compilation.semantics.operators)
        }
        #expect(actual.map { !$0.variables.isEmpty } == [true, true, false, true])
        let source = """
            @TLAModel struct OperatorStateDependency {
                private(set) var marked = true
                private var ReadMark: Bool { marked }
                private var ReadRelay: Bool { ReadMark }
                private func KeepSecond(_ ignored: Bool, _ used: Bool) -> Bool { used }
                private func RecurRelay(_ again: Int, _ subject: Bool) -> Bool { RecurOnce(again, subject) }
                private func RecurOnce(_ again: Int, _ subject: Bool) -> Bool {
                    if again == 0 { subject } else { RecurOnce(again - 1, subject) }
                }
                @Action mutating func ClearMark() { marked = false }
                @Invariant var ReadsThroughHelper: Bool { ReadRelay }
                @Invariant var ReadsDemandedArgument: Bool { KeepSecond(true, marked) }
                @Invariant var IgnoresFirstArgument: Bool { KeepSecond(marked, true) }
                @Invariant var ReadsThroughRecursion: Bool { RecurRelay(1, marked) }
                @Temporal var AlwaysReadsMark: TemporalProperty { .always(ReadRelay) }
            }
            """
        let module = try checkedModel(source: source, declaration: "OperatorStateDependency").exported()
        let lines = module.tla.split(separator: "\n")
        let configLines = module.configuration.split(separator: "\n").map(String.init)
        #expect(lines.contains("ReadMark == marked"))
        #expect(lines.contains("ReadRelay == ReadMark"))
        #expect(lines.contains("KeepSecond(ignored, used) == used"))
        #expect(lines.contains("RECURSIVE RecurOnce(_, _)"))
        #expect(lines.contains("RecurRelay(again, subject) == RecurOnce(again, subject)"))
        #expect(lines.contains { $0.hasPrefix("RecurOnce(") && $0.contains("THEN RecurOnce(again - 1, subject)") })

        // A state argument in the first slot has no effect on KeepSecond's result. TLC needs a state-level
        // invariant to retain an initial-state witness, so only that otherwise constant check gets the extra equality.
        for (name, operand, usesState) in [
            ("ReadsThroughHelper", "ReadRelay", true),
            ("ReadsDemandedArgument", "KeepSecond(TRUE, marked)", true),
            ("IgnoresFirstArgument", "KeepSecond(marked, TRUE)", false),
            ("ReadsThroughRecursion", "RecurRelay(1, marked)", true),
        ] {
            let invariant = try #require(lines.first { $0.hasPrefix("\(name) == ") })
            #expect(invariant.contains(operand), "\(invariant)")
            #expect(invariant.contains("/\\ marked = marked") == !usesState, "\(invariant)")
            #expect(configLines.contains("INVARIANT \(name)"))
        }
        #expect(lines.contains { $0.hasPrefix("ClearMark == ") && $0.contains("marked' = FALSE") })
        #expect(lines.contains { $0.hasPrefix("AlwaysReadsMark == ") && $0.contains("[]") && $0.contains("ReadRelay") })
        #expect(configLines.contains("PROPERTY AlwaysReadsMark"))
    }
}
