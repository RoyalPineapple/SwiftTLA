import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ResolvedFunctionRenderingTests {
    @Test("recursive helpers pass transitive state and guard captures explicitly without name capture")
    func rendersExplicitStateCaptures() throws {
        let compilation = try TLASpec(name: "Captures", variables: [
            .init(name: "count", initial: .int(0)), .init(name: "limit", initial: .int(3))
        ], actions: [], invariants: []).compile()
        let count = VariableID(ordinal: 0)
        let limit = VariableID(ordinal: 1)
        let countRead = IRExpr(operation: .stateVariable(count), resultType: .int, children: [])
        let limitRead = IRExpr(operation: .stateVariable(limit), resultType: .int, children: [])
        let first = IRExpr(operation: .call(.init(ordinal: 0)), resultType: .int, children: [])
        let second = IRExpr(operation: .call(.init(ordinal: 1)), resultType: .int, children: [])
        let renderer = TLAEmitter(moduleName: "Captures", reservedNames: ["__Captures_state0"],
            layout: compilation.layout, bindings: .init(), operators: .init(), actions: compilation.semantics.behavior.actions, functions: [
                .init(signature: .init(formals: []), resultType: .int, body: second, domainGuard: nil),
                .init(signature: .init(formals: []), resultType: .int,
                    body: .init(operation: .add, resultType: .int, children: [countRead, first]),
                    domainGuard: .init(operation: .lessThan, resultType: .bool, children: [countRead, limitRead]))
            ])
        #expect(try renderer.resolvedFunctionDefinitions() == [
            "RECURSIVE __Captures_resolvedFunction0(_, _), __Captures_resolvedFunction1(_, _)",
            "__Captures_resolvedFunction0(__Captures_state0_, __Captures_state1) == __Captures_resolvedFunction1(__Captures_state0_, __Captures_state1)",
            "__Captures_resolvedFunction1(__Captures_state0_, __Captures_state1) == CASE (__Captures_state0_ < __Captures_state1) -> ((__Captures_state0_ + __Captures_resolvedFunction0(__Captures_state0_, __Captures_state1)))"
        ])
        #expect(try renderer.state(first) == "__Captures_resolvedFunction0(count, limit)")
    }

    @Test("an empty transition relation exports FALSE and retains deadlock checking")
    func rendersEmptyNext() throws {
        let compilation = try TLASpec(name: "Stuck", variables: [.init(name: "count", initial: .int(0))],
            actions: [], invariants: []).compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let module = try program.renderModule()
        #expect(module.renderedModuleSource.contains("Next == FALSE\n"))
        #expect(module.configuration.checkDeadlock)
        let formal = try compilation.productExport()
        #expect(formal.tlaBundle.tla.contains("Next == FALSE\n"))
        #expect(formal.checksDeadlock)
    }

    @Test("unsupported typed module closures fail explicitly without a source-rendering fallback")
    func rejectsUnsupportedClosure() throws {
        let compilation = try TLASpec(name: "UnsupportedClosure",
            variables: [.init(name: "count", initial: .int(0))], formalParameters: [.init("Base")],
            actions: [], invariants: []).compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        do {
            _ = try program.renderModule()
            Issue.record("Export accepted an unresolved module closure")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedGeneratedValueShape)
            #expect(diagnostic.path == "export.UnsupportedClosure")
        }
        // The machine of the authored struct whose stored state is `count`.
        var surface = GeneratedSurface(typeName: "UnsupportedClosure")
        surface.authoredStruct = GeneratedSurface.AuthoredStruct(inputs: [], state: ["count"], actions: [:])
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
        let renderer = TLAEmitter(moduleName: "ResolvedCalls", reservedNames: [], layout: program.layout,
            bindings: .init(binders: program.binderNames), operators: .init(),
            actions: program.behavior.actions, functions: program.functions)
        let function = try #require(program.functions.first)
        let parameter = try renderer.binderName(#require(function.parameters.first?.binder))
        #expect(try renderer.resolvedFunctionDefinitions() == [
            "RECURSIVE __ResolvedCalls_resolvedFunction0(_)",
            "__ResolvedCalls_resolvedFunction0(\(parameter)) == (\(parameter) + 1)"
        ])
        let action = try #require(program.behavior.actions.first).body
        guard case .assign(_, let value) = action else {
            Issue.record("Expected the resolved increment assignment")
            return
        }
        #expect(try renderer.state(value) == "__ResolvedCalls_resolvedFunction0(count)")

        let helper = "__SwiftTLACheckedCall0"
        let call = "\(helper)([site |-> 0, operands |-> <<>>, value |-> count])"
        let result = "\(helper)Result"
        let write = "(LET \(result) == \(call) IN IF \(result).site = 0 THEN (count' = \(result).value) ELSE FALSE)"
        #expect(try renderer.action(action) == write)

        let source = try program.renderModule().renderedModuleSource
        let lines = source.split(separator: "\n")
        // The module export names the only instance of the module's own definition after the author.
        #expect(lines.contains { $0 == "Increment(\(parameter)) == (\(parameter) + 1)" })
        #expect(!source.contains("__ResolvedCalls_resolvedFunction"))
        #expect(lines.contains { $0 == "advance == \(write)" })
        #expect(lines.contains { $0 == "LOCAL \(helper)(\(helper)Cell3) == (LET RECURSIVE \(helper)Fn0(_)" })
        #expect(lines.contains { $0 == "    IN \(helper)Fn0(\(helper)Cell3))" })

        let input = "\(helper)Cell0"
        let left = "\(helper)Cell1", right = "\(helper)Cell2"
        let definition = try #require(lines.first { $0.hasPrefix("    \(helper)Fn0(") })
        #expect(definition.hasPrefix("    \(helper)Fn0(\(input)) == (LET \(left) == \(input) IN IF \(left).site = 0 "
            + "THEN (LET \(right) == [site |-> 0, operands |-> <<>>, value |-> 1] IN IF \(right).site = 0 THEN (IF "))
        #expect(definition.contains("THEN (IF SwiftAddOK(\(left).value, \(right).value) THEN "))
        #expect(lines.contains { $0.hasPrefix("LOCAL SwiftAddOK(lhs, rhs) == ") })
        #expect(definition.hasSuffix(" THEN [site |-> 0, operands |-> <<>>, value |-> (\(left).value + \(right).value)] "
            + "ELSE [site |-> 1, operands |-> <<\(left).value, \(right).value>>]) ELSE \(right)) ELSE \(left))"))
        #expect(lines.contains { $0 == "__SwiftTLAOverflowFailure0 == ~((\(call).site # 1))" })
        #expect(lines.contains { $0 == "__SwiftTLAOverflowOperands0 == \(call).operands" })
        #expect(lines.contains(#"__SwiftTLAOverflowOperation0 == "addition""#))

        // The machine of the authored struct: `count` is its stored state, `advance` its @Action method.
        var surface = GeneratedSurface(typeName: "ResolvedCalls")
        surface.authoredStruct = GeneratedSurface.AuthoredStruct(inputs: [], state: ["count"], actions: ["advance": .init(labels: [])])
        var native = SwiftEmitter(model: try MacroCompilation(program: program, surface: surface))
        let members = try native.machineMembers().map(\.description).joined(separator: "\n")
        #expect(!members.contains("public static func render("))
        #expect(!members.contains(".compile("))
    }

    @Test("recursive calls remain references and function domain guards remain explicit")
    func preservesRecursiveCallsAndGuards() throws {
        let compilation = try TLASpec(name: "RecursiveCalls", variables: [
            .init(name: "__RecursiveCalls_resolvedFunction0", initial: .int(0))
        ], actions: [], invariants: []).compile()
        let binder = BinderID(ordinal: 0)
        let argument = IRExpr(operation: .boundValue(binder), resultType: .int, children: [])
        let zero = IRExpr(operation: .value(.integer(0)), resultType: .int, children: [])
        let recursive = IRExpr(operation: .call(.init(ordinal: 0)), resultType: .int, children: [argument])
        let domain = IRExpr(operation: .greaterOrEqual, resultType: .bool, children: [argument, zero])
        let renderer = TLAEmitter(moduleName: "RecursiveCalls",
            reservedNames: ["__RecursiveCalls_resolvedFunction0_"], layout: compilation.layout,
            bindings: .init(binders: [binder: "input"]), operators: .init(), actions: compilation.semantics.behavior.actions,
            functions: [.init(signature: .init(formals: [(binder, .int)]), resultType: .int, body: recursive, domainGuard: domain)])
        #expect(try renderer.resolvedFunctionDefinitions() == [
            "RECURSIVE __RecursiveCalls_resolvedFunction0__(_)",
            "__RecursiveCalls_resolvedFunction0__(input) == CASE (input >= 0) -> (__RecursiveCalls_resolvedFunction0__(input))"
        ])
        #expect(throws: CompilationDiagnostic.self) {
            try renderer.state(.init(operation: .call(.init(ordinal: 0)), resultType: .int, children: []))
        }
        #expect(throws: CompilationDiagnostic.self) {
            try renderer.state(.init(operation: .call(.init(ordinal: 99)), resultType: .int, children: [zero]))
        }
    }
}
