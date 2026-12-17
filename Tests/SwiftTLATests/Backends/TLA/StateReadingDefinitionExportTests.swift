import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

/// The expected text in this suite is written by hand from the models declared here.
struct StateReadingDefinitionExportTests {
    private enum Shape {
        /// Only an action calls the definition.
        case action
        /// The initializer of a later variable also calls the definition.
        case initializer
        /// A PlusCal step calls the definition.
        case algorithm
    }

    /// `Successor == count + 1` reads the state variable `count` and takes no argument.
    private func program(_ shape: Shape) throws -> IRProgram {
        let count = Var<Int>("count")
        let limit = Var<Int>("limit")
        let successor: Expr<Int> = FormalCall(as: Int.self, "Successor")
        let spec = TLASpec("Totals") {
            Variable(count, 1)
            if shape == .initializer { Variable(limit, successor) } else { Variable(limit, 3) }
            FormalDefinition("Successor", parameters: [], body: count + 1)
            if shape == .algorithm {
                Algorithm("Totals") { Do(TestControlLabel.advance) { Assign(count, to: successor) } }
            } else {
                SwiftTLA.Action("advance") { count.becomes(successor) }
            }
        }
        return try IRProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
    }

    private func expectCheckedActionReadsCount(_ source: String) {
        #expect(source.contains("\nLOCAL __SwiftTLACheckedCall0(__SwiftTLACheckedCall0State0) == "))
        #expect(source.contains("[site |-> 0, operands |-> <<>>, value |-> __SwiftTLACheckedCall0State0]"))
        #expect(source.contains("\nadvance == ((LET __SwiftTLACheckedCall0Result == __SwiftTLACheckedCall0(count)"
            + " IN IF __SwiftTLACheckedCall0Result.site = 0 THEN (count' = __SwiftTLACheckedCall0Result.value)"
            + " ELSE FALSE) /\\ UNCHANGED limit)\n"))
        #expect(source.contains("\n__SwiftTLAOverflowOperands0 == __SwiftTLACheckedCall0(count).operands\n"))
    }

    @Test("a definition that only actions call reads the state by name")
    func readsStateByName() throws {
        let program = try program(.action)
        #expect(program.functionsReadingStateByName == [ResolvedFunctionID(ordinal: 0)])
        let source = try program.renderModule().renderedModuleSource
        #expect(source.contains("\nRECURSIVE Successor\n"))
        #expect(source.contains("\nSuccessor == (count + 1)\n"))
        expectCheckedActionReadsCount(source)
        #expect(!source.contains("Successor("))
        #expect(!source.contains("__Totals_state"))
    }

    @Test("a definition that an initializer calls keeps the state it reads as a parameter")
    func keepsStateParameterForInitializer() throws {
        let program = try program(.initializer)
        #expect(program.functionsReadingStateByName.isEmpty)
        let source = try program.renderModule().renderedModuleSource
        #expect(source.contains("\nRECURSIVE Successor(_)\n"))
        #expect(source.contains("\nSuccessor(__Totals_state0) == (__Totals_state0 + 1)\n"))
        #expect(source.contains("limit = Successor(count)"))
        expectCheckedActionReadsCount(source)
    }

    @Test("a definition of a model with an algorithm keeps the state it reads as a parameter in both modules")
    func keepsStateParameterBesideAnAlgorithm() throws {
        let program = try program(.algorithm)
        #expect(program.functionsReadingStateByName.isEmpty)
        let module = try program.renderModule()
        let plusCal = try #require(try program.renderAuthoredPlusCal(declarations: module)).text
        for text in [module.renderedModuleSource, plusCal] {
            #expect(text.contains("\nRECURSIVE Successor(_)\n"))
            #expect(text.contains("\nSuccessor(__Totals_state0) == (__Totals_state0 + 1)\n"))
        }
        #expect(plusCal.contains("Successor(count)"))
        let source = module.renderedModuleSource
        #expect(source.contains("\nLOCAL __SwiftTLACheckedCall0(__SwiftTLACheckedCall0State0) == "))
        #expect(source.contains("[site |-> 0, operands |-> <<>>, value |-> __SwiftTLACheckedCall0State0]"))
        #expect(source.contains("\nadvance == (((pc = \"advance\")) = TRUE /\\ "
            + "(LET __SwiftTLACheckedCall0Result == __SwiftTLACheckedCall0(count) "
            + "IN IF __SwiftTLACheckedCall0Result.site = 0 THEN "
            + "(LET __atomic_0 == __SwiftTLACheckedCall0Result.value IN ((TRUE /\\ count' = __atomic_0) "
            + "/\\ (pc' = \"Done\" /\\ UNCHANGED limit))) ELSE FALSE))\n"))
        #expect(source.contains("\n__SwiftTLAOverflowOperands0 == __SwiftTLACheckedCall0(count).operands\n"))
    }

    @Test("a call against substituted state names to a function that reads state by name is refused")
    func refusesSubstitutedCall() throws {
        let compilation = try TLASpec(name: "Mixed", variables: [
            .init(name: "count", initial: .int(0)), .init(name: "limit", initial: .int(3))
        ], actions: [], invariants: []).compile()
        let countRead = IRExpr(operation: .stateVariable(.init(ordinal: 0)), resultType: .int, children: [])
        let limitRead = IRExpr(operation: .stateVariable(.init(ordinal: 1)), resultType: .int, children: [])
        let first = IRExpr(operation: .call(.init(ordinal: 0)), resultType: .int, children: [])
        let second = IRExpr(operation: .call(.init(ordinal: 1)), resultType: .int, children: [])
        var renderer = TLAEmitter(moduleName: "Mixed", reservedNames: [],
            layout: compilation.layout, bindings: .init(), operators: .init(), actions: compilation.semantics.behavior.actions, functions: [
                .init(signature: .init(formals: []), resultType: .int, body: second, domainGuard: nil),
                .init(signature: .init(formals: []), resultType: .int,
                    body: .init(operation: .add, resultType: .int, children: [countRead, first]),
                    domainGuard: .init(operation: .lessThan, resultType: .bool, children: [countRead, limitRead]))
            ])
        renderer.functionNames = [.init(ordinal: 0): "Total"]
        renderer.functionsReadingStateByName = [.init(ordinal: 0), .init(ordinal: 1)]
        #expect(try renderer.resolvedFunctionDefinitions() == [
            "RECURSIVE Total, __Mixed_resolvedFunction1",
            "Total == __Mixed_resolvedFunction1",
            "__Mixed_resolvedFunction1 == CASE (count < limit) -> ((count + Total))"
        ])
        #expect(try renderer.state(first) == "Total")
        // `limit` is the only state that the substitution renames, and both functions read it.
        #expect(throws: CompilationDiagnostic.self) {
            try renderer.state(first, stateNames: [.init(ordinal: 1): "candidate"])
        }
        // A function that takes its state as parameters still accepts the substituted name.
        renderer.functionsReadingStateByName = []
        #expect(try renderer.state(first, stateNames: [.init(ordinal: 1): "candidate"]) == "Total(count, candidate)")
    }
}
