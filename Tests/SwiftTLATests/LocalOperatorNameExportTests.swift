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

    @Test("two local operators with one name and different text keep the name with a numeric suffix")
    func suffixesRepeatedLocalName() throws {
        let source = try source(named: "Repeated", assigning: .add(
            .letIn([increment("Step", by: 1)], call("Step", .int(1))),
            .letIn([increment("Step", by: 2)], call("Step", .int(1)))))
        #expect(source.contains("\nRECURSIVE Step(_), Step_1(_)\n"
            + "Step(number) == (number + 1)\n"
            + "Step_1(number) == (number + 2)\n"))
        #expect(source.contains("\nadvance == count' = (Step(1) + Step_1(1))\n"))
        #expect(!source.contains("resolvedFunction"))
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
                "\nRECURSIVE Outer(_)\nOuter(input) == (LET Inner(n) == (n + input) IN Inner(1))\n"))
            #expect(!text.contains("resolvedFunction"))
        }
    }

    // A local (LET) operator written directly in a root expression: an invariant, an action or the initial
    // condition. A root is written into several definitions (the step, its failure predicates, guards), so its
    // locals are written as top-level definitions under the author's local name.
    private func rootLines(_ specification: TLASpec) throws -> [Substring] {
        try specification.compile().productExport().tlaBundle.root.tla.split(separator: "\n")
    }

    @Test("an invariant that declares a local operator exports it under the local's name")
    func invariantLocalOperatorExports() throws {
        let local = StateExpr.letIn([LocalOperator("item", body: .bool(true))], .variable("item"))
        let module = try rootLines(TLASpec(name: "InvariantLocal", variables: [.init(name: "count", initial: .int(0))],
            actions: [.init(name: "advance", body: .assign(.named("count"), .int(1)))],
            invariants: [.init(name: "Check", body: .and(local, .lessOrEqual(.variable("count"), .int(1))))]))
        #expect(module.contains("item == TRUE"))
        #expect(module.contains("Check == (IF item THEN (count <= 1) ELSE FALSE)"))
    }

    @Test("two locals of one name in one root keep the name with a numeric suffix")
    func siblingLocalsKeepDistinctNames() throws {
        let local = StateExpr.letIn([LocalOperator("item", body: .bool(true))], .variable("item"))
        let other = StateExpr.letIn([LocalOperator("item", body: .lessOrEqual(.variable("count"), .int(1)))],
            .variable("item"))
        let module = try rootLines(TLASpec(name: "SiblingLocals", variables: [.init(name: "count", initial: .int(0))],
            actions: [.init(name: "advance", body: .assign(.named("count"), .int(1)))],
            invariants: [.init(name: "Check", body: .and(local, other))]))
        #expect(module.contains("item == TRUE"))
        #expect(module.contains("item_1 == (count <= 1)"))
        #expect(module.contains("Check == ((IF item THEN item_1 ELSE FALSE)) /\\ (count = count)"))
        #expect(!module.contains { $0.contains("resolvedFunction") })
    }

    @Test("locals in an action and in an initial value are called by the local's name")
    func actionAndInitialLocals() throws {
        let step = StateExpr.letIn([LocalOperator("AddOne", parameters: ["n"], body: .add(.variable("n"), .int(1)))],
            .operatorApplication(.reference("AddOne", arity: 1), [.value(.variable("count"))]))
        let start = StateExpr.letIn([LocalOperator("Start", body: .int(2))], .variable("Start"))
        let module = try rootLines(TLASpec(name: "ActionLocal",
            variables: [.init(name: "count", initialization: .expression(start), origin: .source)],
            actions: [.init(name: "advance", body: .assign(.named("count"), step))], invariants: []))
        #expect(module.contains("Start == 2"))
        #expect(module.contains("AddOne(n) == (n + 1)"))
        #expect(module.contains("advance == count' = AddOne(count)"))
        #expect(module.contains("Init == count = Start"))
    }
}
