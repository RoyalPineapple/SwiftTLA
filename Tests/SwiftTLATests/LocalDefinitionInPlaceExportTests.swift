import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

/// The expected text in this suite is written by hand from the models declared here.
struct LocalDefinitionInPlaceExportTests {
    private func call(_ name: String, _ arguments: StateExpr...) -> StateExpr {
        .operatorApplication(.reference(name, arity: arguments.count), arguments.map { .value($0) })
    }

    /// One integer variable `count` and one action `advance` that assigns `value` to it.
    private func source(
        named module: String, assigning value: StateExpr, definitions: [FormalOperatorDefinition]
    ) throws -> String {
        let spec = TLASpec(name: module, variables: [.init(name: "count", initial: .int(0))],
            actions: [.init(name: "advance", body: .assign(.named("count"), value))],
            invariants: [], formalOperatorDefinitions: definitions)
        return try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
            .renderModule().renderedModuleSource
    }

    private func definition(
        _ name: String, _ parameters: [String], _ body: StateExpr
    ) -> FormalOperatorDefinition {
        FormalOperatorDefinition(name: name, parameters: parameters.map { .value($0, typeName: "Int") }, body: body)
    }

    @Test("a local operator is written as a LET in the definition that declares it")
    func writesLocalInPlace() throws {
        let atLeast = definition("AtLeast", ["minimum"], .letIn([
            LocalOperator("Raise", parameters: ["n"], body: .ifThenElse(
                .lessThan(.variable("n"), .variable("minimum")), .variable("minimum"), .variable("n")))
        ], call("Raise", .int(2))))
        let source = try source(named: "InPlace", assigning: call("AtLeast", .variable("count")), definitions: [atLeast])
        #expect(source.contains("\nRECURSIVE AtLeast(_)\n"
            + "AtLeast(minimum) == (LET Raise(n) == (IF (n < minimum) THEN minimum ELSE n) IN Raise(2))\n"))
        #expect(source.contains("\nadvance == count' = AtLeast(count)\n"))
        #expect(!source.contains("Raise(n, minimum)"))
    }

    @Test("several locals of one definition share one LET")
    func writesSeveralLocalsInOneLet() throws {
        let both = definition("Both", ["base"], .letIn([
            LocalOperator("Up", parameters: ["n"], body: .add(.variable("n"), .variable("base"))),
            LocalOperator("Down", parameters: ["m"], body: .subtract(.variable("m"), .int(1)))
        ], .add(call("Up", .int(1)), call("Down", .int(2)))))
        let source = try source(named: "Pair", assigning: call("Both", .variable("count")), definitions: [both])
        #expect(source.contains("\nRECURSIVE Both(_)\n"
            + "Both(base) == (LET Up(n) == (n + base)\n     Down(m) == (m - 1) IN (Up(1) + Down(2)))\n"))
    }

    @Test("a local of a local is written in the LET of the local that declares it")
    func writesNestedLocalsInPlace() throws {
        let outer = definition("Outer", ["x"], .letIn([
            LocalOperator("Middle", parameters: ["y"], body: .letIn([
                LocalOperator("Inner", parameters: ["z"], body: .add(.variable("z"), .variable("x")))
            ], call("Inner", .variable("y"))))
        ], call("Middle", .int(3))))
        let source = try source(named: "Nested", assigning: call("Outer", .variable("count")), definitions: [outer])
        #expect(source.contains("\nRECURSIVE Outer(_)\n"
            + "Outer(x) == (LET Middle(y) == (LET Inner(z) == (z + x) IN Inner(y)) IN Middle(3))\n"))
    }

    @Test("a local that calls itself is written as a LET RECURSIVE")
    func writesSelfRecursiveLocalInPlace() throws {
        let down = LocalOperator("Down", parameters: ["number"], domain: .integerRange(.int(0), .int(4)),
            body: .ifThenElse(.equal(.variable("number"), .int(0)), .variable("floor"),
                .recursiveCall("Down", [.subtract(.variable("number"), .int(1))])))
        let start = definition("Start", ["floor"], .letIn([down], .recursiveCall("Down", [.int(4)])))
        let source = try source(named: "Recursive", assigning: call("Start", .variable("count")), definitions: [start])
        #expect(source.contains("\nRECURSIVE Start(_)\nStart(floor) == (LET RECURSIVE Down(_)\n"
            + "     Down(number) == CASE (number \\in 0..4) -> ((IF (number = 0) THEN floor ELSE Down((number - 1))))"
            + " IN Down(4))\n"))
    }

    @Test("two locals that call each other stay top-level definitions")
    func keepsMutuallyRecursiveLocalsLifted() throws {
        let even = LocalOperator("Even", parameters: ["n"], domain: .integerRange(.int(0), .int(4)),
            body: .ifThenElse(.equal(.variable("n"), .int(0)), .bool(true),
                .recursiveCall("Odd", [.subtract(.variable("n"), .int(1))])))
        let odd = LocalOperator("Odd", parameters: ["m"], domain: .integerRange(.int(0), .int(4)),
            body: .ifThenElse(.equal(.variable("m"), .int(0)), .bool(false),
                .recursiveCall("Even", [.subtract(.variable("m"), .int(1))])))
        let parity = definition("Parity", ["unused"], .ifThenElse(.letIn([even, odd], .recursiveCall("Even", [.int(4)])),
            .int(1), .int(0)))
        let source = try source(named: "Mutual", assigning: call("Parity", .variable("count")), definitions: [parity])
        #expect(source.contains("\nRECURSIVE Parity(_), Even(_), Odd(_)\n"))
        #expect(source.contains("\nParity(unused) == (IF Even(4) THEN 1 ELSE 0)\n"))
        #expect(!source.contains("LET RECURSIVE"))
    }

    @Test("a local that captures a value bound inside the definition stays a top-level definition")
    func keepsLocalCapturingInnerBinderLifted() throws {
        let any = definition("AnyAbove", ["x"], .exists(.setLiteral([.int(1), .int(2)]), "y", .letIn([
            LocalOperator("Plus", parameters: ["n"], body: .add(.variable("n"), .variable("y")))
        ], .lessThan(.variable("x"), call("Plus", .int(1))))))
        let source = try source(named: "Inner", assigning: .ifThenElse(call("AnyAbove", .variable("count")),
            .int(1), .int(0)), definitions: [any])
        #expect(source.contains("\nRECURSIVE AnyAbove(_), Plus(_, _)\n"
            + "AnyAbove(x) == (\\E y \\in {1, 2} : (x < Plus(1, y)))\nPlus(n, y) == (n + y)\n"))
    }

    @Test("a local declared in an action stays a top-level definition")
    func keepsActionLocalLifted() throws {
        let source = try source(named: "Root", assigning: .letIn([
            LocalOperator("ChooseCount", parameters: ["number"], body: .ifThenElse(
                .lessThan(.variable("number"), .variable("count")), .variable("count"), .variable("number")))
        ], call("ChooseCount", .int(41))), definitions: [])
        #expect(source.contains("\nRECURSIVE ChooseCount(_)\n"
            + "ChooseCount(number) == (IF (number < count) THEN count ELSE number)\n"))
        #expect(source.contains("\nadvance == count' = ChooseCount(41)\n"))
    }

    @Test("a definition called from two places keeps its local in place")
    func keepsLocalInPlaceForSharedDefinition() throws {
        let outer = definition("Outer", ["x"], .letIn([
            LocalOperator("AtLeastTwo", parameters: ["n"], body: .ifThenElse(
                .lessThan(.variable("n"), .int(2)), .int(2), .variable("n")))
        ], call("AtLeastTwo", .variable("x"))))
        let source = try source(named: "Shared", assigning: .ifThenElse(
            .lessThan(call("Outer", .variable("count")), call("Outer", .int(3))), .int(1), .int(0)), definitions: [outer])
        #expect(source.contains("\nRECURSIVE Outer(_)\n"
            + "Outer(x) == (LET AtLeastTwo(n) == (IF (n < 2) THEN 2 ELSE n) IN AtLeastTwo(x))\n"))
        #expect(source.contains("\nadvance == count' = (IF (Outer(count) < Outer(3)) THEN 1 ELSE 0)\n"))
    }
}
