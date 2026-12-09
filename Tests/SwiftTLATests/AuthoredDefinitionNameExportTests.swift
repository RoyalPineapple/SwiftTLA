import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

/// Every expected value in this suite was derived by reading the compiler, not by running it: UNCONFIRMED.
struct AuthoredDefinitionNameExportTests {
    private func incrementProgram() throws -> CompiledProgram {
        let increment = FormalOperatorDefinition(name: "Increment", parameters: [.value("input", typeName: "Int")],
            body: .add(.variable("input"), .int(1)))
        let spec = TLASpec(name: "NamedCalls", variables: [.init(name: "count", initial: .int(0))],
            actions: [.init(name: "advance", body: .assign(.named("count"),
                .operatorApplication(.reference("Increment", arity: 1), [.value(.variable("count"))])))],
            invariants: [], formalOperatorDefinitions: [increment])
        return try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
    }

    @Test("a module's own definition with one resolved instance is exported under the author's name")
    func exportsAuthoredDefinitionName() throws {
        let program = try incrementProgram()
        // UNCONFIRMED
        #expect(program.functions.count == 1)
        // UNCONFIRMED
        #expect(program.authoredFunctionNames == [ResolvedFunctionID(ordinal: 0): "Increment"])
        let function = try #require(program.functions.first)
        let binder = try #require(function.parameters.first?.binder)
        let parameter = try #require(program.binderNames[binder])
        let source = try program.renderModule().renderedModuleSource
        // UNCONFIRMED: the three lines below are the generated-name lines with the name replaced.
        #expect(source.contains("RECURSIVE Increment(_)"))
        #expect(source.contains("Increment(\(parameter)) == (\(parameter) + 1)"))
        #expect(source.contains("advance == count' = Increment(count)"))
        #expect(!source.contains("__NamedCalls_resolvedFunction"))
    }

    @Test("naming a definition leaves the checked names of the export unchanged")
    func keepsCheckedNames() throws {
        let module = try incrementProgram().renderModule()
        // UNCONFIRMED: hand-written from the specification above, which declares one action and no property.
        #expect(module.renderedActions == [RenderedAction(sourceName: "advance", arguments: [], renderedName: "advance")])
        #expect(module.symbolicActions.isEmpty)
        #expect(module.configuration.invariants.isEmpty)
        #expect(module.configuration.reachabilityProperties.isEmpty)
        #expect(module.configuration.properties.isEmpty)
        #expect(module.configuration.refinements.isEmpty)
        #expect(module.renderedModuleSource.contains("VARIABLES count\n"))
    }

    @Test("a function without an authored name keeps its generated name beside a named one")
    func mixesAuthoredAndGeneratedNames() throws {
        let compilation = try TLASpec(name: "Mixed", variables: [
            .init(name: "count", initial: .int(0)), .init(name: "limit", initial: .int(3))
        ], actions: [], invariants: []).compile()
        let countRead = CompiledExpression(operation: .stateVariable(.init(ordinal: 0)), resultType: .int, children: [])
        let limitRead = CompiledExpression(operation: .stateVariable(.init(ordinal: 1)), resultType: .int, children: [])
        let first = CompiledExpression(operation: .call(.init(ordinal: 0)), resultType: .int, children: [])
        let second = CompiledExpression(operation: .call(.init(ordinal: 1)), resultType: .int, children: [])
        var renderer = CompiledTLARenderer(moduleName: "Mixed", reservedNames: [],
            layout: compilation.layout, bindings: .init(), operators: .init(), actions: [], functions: [
                .init(parameters: [], resultType: .int, body: second, domainGuard: nil),
                .init(parameters: [], resultType: .int,
                    body: .init(operation: .add, resultType: .int, children: [countRead, first]),
                    domainGuard: .init(operation: .lessThan, resultType: .bool, children: [countRead, limitRead]))
            ])
        renderer.functionNames = [.init(ordinal: 0): "Total"]
        // UNCONFIRMED: the definition and every call of function 0 use the authored name; function 1 does not.
        #expect(try renderer.resolvedFunctionDefinitions() == [
            "RECURSIVE Total(_, _), __Mixed_resolvedFunction1(_, _)",
            "Total(__Mixed_state0, __Mixed_state1) == __Mixed_resolvedFunction1(__Mixed_state0, __Mixed_state1)",
            "__Mixed_resolvedFunction1(__Mixed_state0, __Mixed_state1) == CASE (__Mixed_state0 < __Mixed_state1) -> ((__Mixed_state0 + Total(__Mixed_state0, __Mixed_state1)))"
        ])
        #expect(try renderer.state(first) == "Total(count, limit)")
        #expect(try renderer.state(second) == "__Mixed_resolvedFunction1(count, limit)")
    }
}
