import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
@testable import UpstreamParity
import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ResolvedFunctionRenderingTests {
    @Test("recursive helpers pass transitive state and guard captures explicitly without name capture")
    func rendersExplicitStateCaptures() throws {
        let source = """
            @TLAModel struct Captures {
                private(set) var count = 0
                private(set) var limit = 3
                private(set) var current_count = 1
                private func first(_ n: Int) -> Int { second(n) }
                private func second(_ n: Int) -> Int {
                    if n == 0 || count >= limit { 0 } else { count + second(n - 1) }
                }
                @Action mutating func advance() { count = first(2) }
            }
            """
        let turn = try CheckedTurn(source: source, declaration: "Captures")
        #expect(turn.bundle.tla.contains("RECURSIVE second(_, _, _)"))
        #expect(turn.bundle.tla.contains("second(n, current_count2, current_limit3) =="))
        #expect(try turn.definition("first") == "second(n, count, limit)")
        #expect(try turn.definition("first_defined") == "second_defined(n, count, limit)")
        let body = try turn.definition("second")
        #expect(body.contains(#"IF n = 0 \/ current_count2 >= current_limit3 THEN 0 ELSE current_count2 +"#))
        #expect(body.contains("IF n > 0 THEN second(n - 1, current_count2, current_limit3)"))
        let defined = try turn.definition("second_defined")
        #expect(defined.contains(#"n = 0 \/ current_count2 >= current_limit3"#))
        #expect(defined.contains("IF n > 0 THEN second_defined(n - 1, current_count2, current_limit3) ELSE FALSE"))
        // Mutual recursion with no decreasing argument was representable in raw
        // IR, but a checked model must refuse it before export.
        let cycling = source.replacingOccurrences(of: "second(n - 1)", with: "first(n)")
        let result = Gate.check(source: cycling, file: "Captures.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test("An empty transition relation exports FALSE and retains the requested deadlock check")
    func rendersEmptyNext() throws {
        let model = try checkedModel(source: """
            @TLAModel struct Stuck { private(set) var count = 0 }
            """, declaration: "Stuck")
        let module = try model.exported()
        #expect(module.tla.contains("Next == FALSE\n"))
        let formal = try module.comparisonBundle(checking: [], checkDeadlock: true)
        #expect(formal.tla == module.tla)
        #expect(formal.cfg.contains("CHECK_DEADLOCK TRUE"))
    }

    @Test("unsupported typed module closures fail explicitly without a source-rendering fallback")
    func rejectsUnsupportedClosure() throws {
        let compilation = try TLASpec(name: "UnsupportedClosure",
            variables: [.init(name: "count", initial: .int(0))], formalParameters: [.init("Base")],
            actions: [], invariants: []).compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let input = Gate.check(source: """
            @TLAModel struct UnsupportedClosure {
                let Base: Int
                private(set) var count = 0
            }
            """, file: "UnsupportedClosure.swift")
        try #require(input.diagnostics.isEmpty, "\(input.diagnostics)")
        #expect(throws: EvidenceFormatError.invalidField(record: program.moduleName, field: "unsupported comparison start")) {
            try CheckedGraphSpecification(result: input, declaration: program.moduleName)
        }
        // The machine of the authored struct whose stored state is `count`.
        var surface = GeneratedSurface(typeName: "UnsupportedClosure")
        surface.authoredStruct = GeneratedSurface.AuthoredStruct(actions: [:])
        var native = SwiftEmitter(model: try MacroCompilation(program: program, surface: surface))
        let members = try native.machineMembers().map(\.description).joined(separator: "\n")
        #expect(!members.contains("public static func render("))
        #expect(!members.contains("Resolve the complete module closure before typed export."))
        #expect(!members.contains(".compile("))
    }

    @Test("native and TLA generation consume the same resolved call and binders")
    func rendersResolvedProgram() throws {
        let increment = FormalOperatorDefinition(name: "Increment", parameters: [.value("input", typeName: "Int")],
            body: .add(.variable("input"), .int(1)))
        let spec = TLASpec(name: "ResolvedCalls", variables: [.init(name: "count", initial: .int(0))],
            actions: [.init(name: "advance", body: .assign(.named("count"),
                .operatorApplication(.reference("Increment", arity: 1), [.value(.variable("count"))])))],
            invariants: [], formalOperatorDefinitions: [increment])
        let compilation = try spec.compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let function = try #require(program.functions.first)
        let binder = try #require(function.parameters.first?.binder)
        let parameter = try #require(program.binderNames[binder])
        let action = try #require(program.behavior.actions.first).body
        guard case .assign(_, let value) = action, case .call(let id) = value.operation else {
            Issue.record("Expected the resolved increment assignment")
            return
        }
        #expect(id == .init(ordinal: 0))
        #expect(value.children.count == 1)
        let source = """
            @TLAModel struct ResolvedCalls {
                private(set) var count = 0
                private func Increment(_ input: Int) -> Int { input + 1 }
                @Action mutating func advance() { count = Increment(count) }
            }
            """
        let turn = try CheckedTurn(source: source, declaration: program.moduleName, identity: program.identity)
        #expect(turn.bundle.tla.contains("Increment(\(parameter)) == \(parameter) + 1\n"))
        #expect(try turn.definition("advance") == "count' = Increment(count)")
        #expect(!turn.bundle.tla.contains("__ResolvedCalls_resolvedFunction"))
        let wide = try CheckedTurn(source: source.replacingOccurrences(of: "count = 0", with: "count = #anyOf(Set([0, Int.max]))"),
            declaration: program.moduleName)
        let one = ConfiguredInt64.literal(1)
        #expect(try wide.definition("Increment") == "__SwiftIntAdd(\(parameter), \(one))")
        #expect(try wide.definition("Increment_defined") == "__SwiftIntCanAdd(\(parameter), \(one))")
        let guardName = try wide.safety("advance")
        #expect(try wide.definition(guardName) == "Increment_defined(count)")
        #expect(try wide.definition("advance") == "IF \(guardName) THEN count' = Increment(count) ELSE FALSE")
        let failure = try wide.definition(wide.failure("advance"))
        let report = try #require(failure.split(separator: "(").first)
        #expect(failure == "\(report)(count)")
        #expect(try wide.definition(String(report)) == "<<\"integerOverflow.addition\", <<\(parameter), \(one)>>>>")

        // The machine of the authored struct: `count` is its stored state, `advance` its @Action method.
        var surface = GeneratedSurface(typeName: "ResolvedCalls")
        surface.authoredStruct = GeneratedSurface.AuthoredStruct(actions: ["advance": .init(labels: [])])
        var native = SwiftEmitter(model: try MacroCompilation(program: program, surface: surface))
        let members = try native.machineMembers().map(\.description).joined(separator: "\n")
        #expect(!members.contains("public static func render("))
        #expect(!members.contains(".compile("))
    }

    @Test("recursive calls remain references and function domain guards remain explicit")
    func preservesRecursiveCallsAndGuards() throws {
        let source = """
            @TLAModel struct RecursiveCalls {
                private(set) var Countdown_defined = 0
                private func Countdown(_ input: Int) -> Int {
                    if input == 0 { 0 } else { Countdown(input - 1) }
                }
                @Action mutating func down() { Countdown_defined = Countdown(Countdown_defined) }
            }
            """
        let turn = try CheckedTurn(source: source, declaration: "RecursiveCalls")
        #expect(turn.bundle.tla.contains("RECURSIVE Countdown(_)"))
        #expect(turn.bundle.tla.contains("VARIABLE Countdown_defined2\n"))
        #expect(try turn.definition("Countdown") == #"IF input = 0 THEN 0 ELSE IF input > 0 THEN Countdown(input - 1) ELSE Assert(FALSE, "No progress in Countdown")"#)
        #expect(try turn.definition("Countdown_defined") == #"input = 0 \/ (IF input > 0 THEN Countdown_defined(input - 1) ELSE FALSE)"#)
        for replacement in ["Countdown()", "Missing(0)", "Countdown(input)"] {
            let mutant = source.replacingOccurrences(of: "Countdown(input - 1)", with: replacement)
            let result = Gate.check(source: mutant, file: "RecursiveCalls.swift")
            #expect(result.models.isEmpty)
            #expect(!result.diagnostics.isEmpty)
        }
    }
}
