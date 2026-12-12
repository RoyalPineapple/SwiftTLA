import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

/// The expected text in this suite is written by hand from the models declared here.
struct SharedDefinitionInstanceExportTests {
    private static let pick = FormalOperatorDefinition(name: "Pick", parameters: [.value("input", typeName: nil)],
        body: .variable("input"))

    private func call(_ name: String, _ argument: StateExpr) -> StateExpr {
        .operatorApplication(.reference(name, arity: 1), [.value(argument)])
    }

    /// One action that calls `name` once with an integer and once with a Boolean.
    private func program(named module: String, calling name: String,
        definitions: [FormalOperatorDefinition]) throws -> CompiledProgram {
        let spec = TLASpec(name: module,
            variables: [.init(name: "count", initial: .int(0)), .init(name: "flag", initial: .bool(false))],
            actions: [.init(name: "advance", body: .and(
                .assign(.named("count"), call(name, .variable("count"))),
                .assign(.named("flag"), call(name, .variable("flag")))))],
            invariants: [], formalOperatorDefinitions: definitions)
        return try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
    }

    @Test("a definition used at two types is exported once under the author's name")
    func exportsOneDefinitionForEqualInstances() throws {
        let program = try program(named: "Shared", calling: "Pick", definitions: [Self.pick])
        // The generated machine keeps one function for each type.
        #expect(program.functions.count == 2)
        let source = try program.renderModule().renderedModuleSource
        #expect(source.contains("\nRECURSIVE Pick(_)\nPick(input) == input\n"))
        #expect(source.contains("\nadvance == (count' = Pick(count) /\\ flag' = Pick(flag))\n"))
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("instances that call instances of another definition are merged together")
    func mergesDefinitionsThatCallEachOther() throws {
        let twice = FormalOperatorDefinition(name: "Twice", parameters: [.value("x", typeName: nil)],
            body: call("Pick", call("Pick", .variable("x"))))
        let program = try program(named: "Nested", calling: "Twice", definitions: [Self.pick, twice])
        #expect(program.functions.count == 4)
        let source = try program.renderModule().renderedModuleSource
        #expect(source.contains("\nRECURSIVE Twice(_), Pick(_)\nTwice(x) == Pick(Pick(x))\nPick(input) == input\n"))
        #expect(source.contains("\nadvance == (count' = Twice(count) /\\ flag' = Twice(flag))\n"))
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("instances whose text depends on the type keep one definition each under the suffixed name")
    func keepsInstancesWithDifferentText() throws {
        // The least member of a set of integers and of a set of strings are found with different orders.
        let least = FormalOperatorDefinition(name: "Least", parameters: [.value("members", typeName: nil)],
            body: .choose(.variable("members"), "member", .bool(true)))
        let spec = TLASpec(name: "Ordered",
            variables: [.init(name: "count", initial: .int(0)), .init(name: "word", initial: .string("a"))],
            actions: [.init(name: "advance", body: .and(
                .assign(.named("count"), call("Least", .setLiteral([.int(1), .int(2)]))),
                .assign(.named("word"), call("Least", .setLiteral([.value(.string("a")), .value(.string("b"))])))))],
            invariants: [], formalOperatorDefinitions: [least])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        let source = try program.renderModule().renderedModuleSource
        #expect(source.contains("\nRECURSIVE Least(_), Least_1(_)\n"))
        #expect(source.contains(": member <= __Ordered_choiceOther1)))\n"))
        #expect(source.contains(": __SwiftTLAStringLE(member, __Ordered_choiceOther1))))\n"))
        let integerCall = "__SwiftTLACheckedCall0([site |-> 0, operands |-> <<>>, value |-> {1, 2}])"
        let integerWrite = "(LET __SwiftTLACheckedCall0Result == \(integerCall) IN IF __SwiftTLACheckedCall0Result.site = 0 "
            + "THEN (count' = __SwiftTLACheckedCall0Result.value) ELSE FALSE)"
        #expect(source.contains("\nadvance == (\(integerWrite) /\\ word' = Least_1({\"a\", \"b\"}))\n"))
        #expect(source.contains("\n__SwiftTLAChoiceFailure0 == ~((\(integerCall).site # 1))\n"))
        #expect(source.split(separator: "\n").contains {
            $0.hasPrefix("    __SwiftTLACheckedCall0Fn0(")
                && $0.contains("value |-> (CHOOSE member \\in __SwiftTLACheckedCall0Cell2 : "
                    + "\\A __SwiftTLACheckedCall0Cell3 \\in __SwiftTLACheckedCall0Cell2 : member <= __SwiftTLACheckedCall0Cell3)")
        })
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("a model with an algorithm writes the shared definition once in both modules")
    func sharesDefinitionBesideAnAlgorithm() throws {
        let count = Var<Int>("count")
        let flag = Var<Bool>("flag")
        let spec = TLASpec("SharedSteps") {
            Variable(count, 0)
            Variable(flag, false)
            FormalDefinition("Same", parameters: [.value("input", typeName: nil)], body: StateExpr.variable("input"))
            Algorithm("SharedSteps") {
                Do(TestControlLabel.advance) {
                    Assign(count, to: FormalCall(as: Int.self, "Same", count))
                    Assign(flag, to: FormalCall(as: Bool.self, "Same", flag))
                }
            }
        }
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        #expect(program.functions.count == 2)
        let module = try program.renderModule()
        let plusCal = try #require(try program.renderAuthoredPlusCal(declarations: module)).text
        for text in [module.renderedModuleSource, plusCal] {
            #expect(text.contains("\nRECURSIVE Same(_)\nSame(input) == input\n"))
            #expect(!text.contains("resolvedFunction"))
        }
        #expect(module.renderedModuleSource.contains("== Same(count) IN "))
        #expect(module.renderedModuleSource.contains("== Same(flag) IN "))
        #expect(plusCal.contains("= Same(count)"))
        #expect(plusCal.contains("= Same(flag)"))
    }

    @Test("a function without a definition is called under the name of the instance that has one")
    func omitsDefinitionOfMergedInstance() throws {
        let compilation = try TLASpec(name: "Merged", variables: [.init(name: "count", initial: .int(0))],
            actions: [], invariants: []).compile()
        let one = CompiledExpression(operation: .value(.integer(1)), resultType: .int, children: [])
        let first = CompiledExpression(operation: .call(.init(ordinal: 0)), resultType: .int, children: [])
        let second = CompiledExpression(operation: .call(.init(ordinal: 1)), resultType: .int, children: [])
        let third = CompiledExpression(operation: .call(.init(ordinal: 2)), resultType: .int, children: [])
        var renderer = CompiledTLARenderer(moduleName: "Merged", reservedNames: [],
            layout: compilation.layout, bindings: .init(), operators: .init(), actions: [], functions: [
                .init(parameters: [], resultType: .int, body: one, domainGuard: nil),
                .init(parameters: [], resultType: .int, body: one, domainGuard: nil),
                .init(parameters: [], resultType: .int,
                    body: .init(operation: .add, resultType: .int, children: [first, second]), domainGuard: nil)
            ])
        renderer.functionNames = [.init(ordinal: 0): "One", .init(ordinal: 1): "One"]
        renderer.functionsWithoutDefinition = [.init(ordinal: 1)]
        #expect(try renderer.resolvedFunctionDefinitions() == [
            "RECURSIVE One, __Merged_resolvedFunction2",
            "One == 1",
            "__Merged_resolvedFunction2 == (One + One)"
        ])
        #expect(try renderer.state(third) == "__Merged_resolvedFunction2")
    }
}
