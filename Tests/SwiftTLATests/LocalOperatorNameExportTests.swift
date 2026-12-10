import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

/// The expected text in this suite is written by hand from the models declared here.
struct LocalOperatorNameExportTests {
    private func call(_ name: String, _ argument: StateExpr) -> StateExpr {
        .operatorApplication(.reference(name, arity: 1), [.value(argument)])
    }

    /// One integer variable `count` and one action `advance` that assigns `value` to it.
    private func source(
        named module: String, assigning value: StateExpr,
        definitions: [FormalOperatorDefinition] = [], invariants: [NamedStatePredicate] = []
    ) throws -> String {
        let spec = TLASpec(name: module, variables: [.init(name: "count", initial: .int(0))],
            actions: [.init(name: "advance", body: .assign(.named("count"), value))],
            invariants: invariants, formalOperatorDefinitions: definitions)
        return try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
            .renderModule().renderedModuleSource
    }

    private func increment(_ name: String, by amount: Int) -> LocalOperator {
        LocalOperator(name, parameters: ["number"], body: .add(.variable("number"), .int(amount)))
    }

    @Test("a local operator is exported as a definition with the author's local name")
    func exportsLocalOperatorName() throws {
        let source = try source(named: "LocalName", assigning: .letIn([
            LocalOperator("AddCount", parameters: ["number"], body: .add(.variable("number"), .variable("count")))
        ], call("AddCount", .int(41))))
        #expect(source.contains("\nRECURSIVE AddCount(_)\nAddCount(number) == (number + count)\n"))
        #expect(source.contains("\nadvance == count' = AddCount(41)\n"))
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("a local operator takes the value it captures as a parameter after its own")
    func passesCapturedValue() throws {
        let scale = FormalOperatorDefinition(name: "Scale", parameters: [.value("factor", typeName: "Int")],
            body: .letIn([
                LocalOperator("Times", parameters: ["n"], body: .multiply(.variable("n"), .variable("factor")))
            ], call("Times", .int(2))))
        let source = try source(named: "Captured", assigning: call("Scale", .variable("count")), definitions: [scale])
        #expect(source.contains(
            "\nRECURSIVE Scale(_), Times(_, _)\nScale(factor) == Times(2, factor)\nTimes(n, factor) == (n * factor)\n"))
        #expect(source.contains("\nadvance == count' = Scale(count)\n"))
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("a recursive local operator calls itself under its local name")
    func exportsRecursiveLocalOperator() throws {
        let down = LocalOperator("Down", parameters: ["number"], domain: .integerRange(.int(0), .int(4)),
            body: .ifThenElse(.equal(.variable("number"), .int(0)), .int(0),
                .recursiveCall("Down", [.subtract(.variable("number"), .int(1))])))
        let source = try source(named: "Recursive", assigning: .letIn([down], .recursiveCall("Down", [.int(4)])))
        #expect(source.contains("\nRECURSIVE Down(_)\n"
            + "Down(number) == CASE (number \\in 0..4) -> ((IF (number = 0) THEN 0 ELSE Down((number - 1))))\n"))
        #expect(source.contains("\nadvance == count' = Down(4)\n"))
    }

    @Test("a local name that a bound variable elsewhere also has keeps the generated name")
    func keepsGeneratedNameBesideBoundVariable() throws {
        // `item` is a local operator in the action and a quantified variable in the invariant.
        let small = NamedStatePredicate(name: "Small",
            body: .forAll(.setLiteral([.int(1), .int(2)]), "item", .lessThan(.variable("item"), .int(9))))
        let source = try source(named: "Bound",
            assigning: .letIn([increment("item", by: 1)], call("item", .int(41))), invariants: [small])
        #expect(source.contains("\nRECURSIVE __Bound_resolvedFunction0(_)\n__Bound_resolvedFunction0(number) == (number + 1)\n"))
        #expect(source.contains("\nadvance == count' = __Bound_resolvedFunction0(41)\n"))
        #expect(source.contains("(\\A item \\in {1, 2} : (item < 9))"))
        #expect(!source.contains("item("))
    }

    @Test("two local operators with one name and one text are exported as one definition")
    func mergesEqualLocalOperators() throws {
        let source = try source(named: "Twins", assigning: .add(
            .letIn([increment("Step", by: 1)], call("Step", .int(1))),
            .letIn([increment("Step", by: 1)], call("Step", .int(2)))))
        #expect(source.contains("\nRECURSIVE Step(_)\nStep(number) == (number + 1)\n"))
        #expect(source.contains("\nadvance == count' = (Step(1) + Step(2))\n"))
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("two local operators with one name and different text keep their generated names")
    func keepsGeneratedNamesForRepeatedLocalName() throws {
        let source = try source(named: "Repeated", assigning: .add(
            .letIn([increment("Step", by: 1)], call("Step", .int(1))),
            .letIn([increment("Step", by: 2)], call("Step", .int(1)))))
        #expect(source.contains("\nRECURSIVE __Repeated_resolvedFunction0(_), __Repeated_resolvedFunction1(_)\n"
            + "__Repeated_resolvedFunction0(number) == (number + 1)\n"
            + "__Repeated_resolvedFunction1(number) == (number + 2)\n"))
        #expect(source.contains("\nadvance == count' = (__Repeated_resolvedFunction0(1) + __Repeated_resolvedFunction1(1))\n"))
        #expect(!source.contains("Step"))
    }

    @Test("a local name that the module declares keeps the generated name")
    func keepsGeneratedNameBesideDeclaration() throws {
        // The action is declared as `advance`.
        let source = try source(named: "Declared",
            assigning: .letIn([increment("advance", by: 1)], call("advance", .int(41))))
        #expect(source.contains("\nRECURSIVE __Declared_resolvedFunction0(_)\n"))
        #expect(source.contains("== count' = __Declared_resolvedFunction0(41)\n"))
        #expect(!source.contains("advance("))
    }

    @Test("a model with an algorithm uses the local name in both modules")
    func exportsLocalNameBesideAnAlgorithm() throws {
        let count = Var<Int>("count")
        let spec = TLASpec("LocalSteps") {
            Variable(count, 0)
            FormalDefinition("Outer", parameters: [.value("input", typeName: "Int")], body: StateExpr.letIn([
                LocalOperator("Inner", parameters: ["n"], body: .add(.variable("n"), .variable("input")))
            ], call("Inner", .int(1))))
            Algorithm("LocalSteps") {
                Do(TestControlLabel.advance) { Assign(count, to: FormalCall(as: Int.self, "Outer", count)) }
            }
        }
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        let module = try program.renderModule()
        let plusCal = try #require(try program.renderAuthoredPlusCal(declarations: module))
        for text in [module.renderedModuleSource, plusCal] {
            #expect(text.contains(
                "\nRECURSIVE Outer(_), Inner(_, _)\nOuter(input) == Inner(1, input)\nInner(n, input) == (n + input)\n"))
            #expect(!text.contains("resolvedFunction"))
        }
    }
}
