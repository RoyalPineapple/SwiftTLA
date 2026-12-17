import Foundation
import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

/// A definition with an operator parameter is exported as its author wrote it: one definition with `op(_, _)` in
/// its header and `op(...)` where the body calls it, and a `LAMBDA` or an operator name at each call. The type
/// checker and the Swift emitter still specialise it once per callback; the exported text holds no such copy.
///
/// The expected text in this suite is written by hand from the models declared here.
@Suite("Operator parameters export as written")
struct OperatorParameterExportTests {
    static func program(_ spec: TLASpec) throws -> IRProgram {
        try IRProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
    }

    static func lambda(_ body: StateExpr) -> FormalOperator { .lambda(.init(parameters: ["x", "y"], body: body)) }

    /// `ApplyTo(op(_, _), a, b) == op(a, b)`, called with two LAMBDAs (one reads a state variable) and a name.
    static var applyTo: TLASpec {
        let apply = FormalOperatorDefinition(name: "ApplyTo",
            parameters: [.operator("op", arity: 2), .value("a", typeName: nil), .value("b", typeName: nil)],
            body: .operatorApplication(.reference("op", arity: 2), [.value(.variable("a")), .value(.variable("b"))]))
        let plus = FormalOperatorDefinition(name: "Plus",
            parameters: [.value("p", typeName: nil), .value("q", typeName: nil)], body: .add(.variable("p"), .variable("q")))
        func call(_ op: FormalOperator, _ a: StateExpr, _ b: StateExpr) -> StateExpr {
            .operatorApplication(.reference("ApplyTo", arity: 3), [.operator(op), .value(a), .value(b)])
        }
        return TLASpec(name: "OperatorParameter",
            variables: [.init(name: "count", initial: .int(0)), .init(name: "other", initial: .int(1))],
            actions: [
                .init(name: "advance", body: .and(
                    .assign(.named("count"), call(lambda(.add(.variable("x"), .variable("y"))), .variable("count"), .int(1))),
                    .assign(.named("other"), call(lambda(.multiply(.variable("x"), .variable("other"))), .variable("other"), .int(2))))),
                .init(name: "byName", body: .and(
                    .assign(.named("count"), call(.reference("Plus", arity: 2), .variable("count"), .int(3))),
                    .assign(.named("other"), .variable("other")))),
            ],
            invariants: [], formalOperatorDefinitions: [apply, plus])
    }

    /// The KeyValueStore `Util` module's `ReduceSet`: a LET RECURSIVE local that calls the operator parameter.
    static var reduceSet: TLASpec {
        let reduce = FormalOperatorDefinition(name: "ReduceSet",
            parameters: [.operator("op", arity: 2), .value("set", typeName: nil), .value("base", typeName: nil)],
            body: .letIn([LocalOperator("iter", parameters: ["s"], body: .ifThenElse(
                .equal(.variable("s"), .setLiteral([])), .variable("base"),
                .letValue("x", .choose(.variable("s"), "x", .bool(true)),
                    .operatorApplication(.reference("op", arity: 2), [
                        .value(.variable("x")),
                        .value(.recursiveCall("iter", [.setDifference(.variable("s"), .setLiteral([.variable("x")]))])),
                    ]))))],
                .recursiveCall("iter", [.variable("set")])))
        func call(_ op: FormalOperator, _ set: StateExpr, _ base: StateExpr) -> StateExpr {
            .operatorApplication(.reference("ReduceSet", arity: 3), [.operator(op), .value(set), .value(base)])
        }
        return TLASpec(name: "Reduce", variables: [.init(name: "count", initial: .int(0))],
            actions: [.init(name: "advance", body: .assign(.named("count"), .add(
                call(lambda(.add(.variable("x"), .variable("y"))), .setLiteral([.int(1), .int(2)]), .variable("count")),
                call(lambda(.multiply(.variable("x"), .variable("y"))), .setLiteral([.int(3)]), .int(1)))))],
            invariants: [], formalOperatorDefinitions: [reduce])
    }

    private static func checkedCall(_ ordinal: Int, values: [String], captures: [String] = []) -> String {
        let inputs = values.map { "[site |-> 0, operands |-> <<>>, value |-> \($0)]" } + captures
        return "__SwiftTLACheckedCall\(ordinal)(\(inputs.joined(separator: ", ")))"
    }

    private static func checkedWrite(_ ordinal: Int, _ target: String, call: String) -> String {
        let result = "__SwiftTLACheckedCall\(ordinal)Result"
        return "(LET \(result) == \(call) IN IF \(result).site = 0 THEN (\(target)' = \(result).value) ELSE FALSE)"
    }

    @Test("a state-reading callback guards its assignment and reports its own multiplication operands")
    func stateReadingCallbackRetainsOverflowOperands() throws {
        let source = try Self.program(Self.applyTo).renderModule().renderedModuleSource
        let lines = source.split(separator: "\n")
        let advance = try #require(lines.first { $0.hasPrefix("advance == ") })
        let call = Self.checkedCall(2, values: ["other", "2"], captures: ["other"])
        #expect(advance.hasSuffix(" /\\ \(Self.checkedWrite(2, "other", call: call)))"))
        #expect(lines.contains {
            $0.hasPrefix("LOCAL __SwiftTLACheckedCall2(") && $0.contains(", __SwiftTLACheckedCall2State1) == ")
        })
        let callback = try #require(lines.first { $0.hasPrefix("    __SwiftTLACheckedCall2Fn3(") })
        #expect(callback.contains("[site |-> 0, operands |-> <<>>, value |-> __SwiftTLACheckedCall2State1]"))
        #expect(callback.contains("value |-> (__SwiftTLACheckedCall2Cell4.value * __SwiftTLACheckedCall2Cell5.value)]"
            + " ELSE [site |-> 1, operands |-> <<__SwiftTLACheckedCall2Cell4.value, __SwiftTLACheckedCall2Cell5.value>>]"))
        let first = Self.checkedWrite(0, "count", call: Self.checkedCall(0, values: ["count", "1"]))
        #expect(lines.contains { $0 == "__SwiftTLAOverflowFailure0_1 == ((ENABLED (\(first))) /\\ ~((\(call).site # 1)))" })
        #expect(lines.contains { $0 == "__SwiftTLAOverflowOperands0_1 == \(call).operands" })
        #expect(lines.contains(#"__SwiftTLAOverflowOperation0_1 == "multiplication""#))
    }

    @Test("a definition with an operator parameter is written once and checked calls preserve their callbacks")
    func definitionWrittenOnce() throws {
        let source = try Self.program(Self.applyTo).renderModule().renderedModuleSource
        #expect(source.contains("\nRECURSIVE Plus(_, _)\nApplyTo(op(_, _), a, b) == op(a, b)\nPlus(p, q) == (p + q)\n"))
        let lambda = Self.checkedWrite(0, "count", call: Self.checkedCall(0, values: ["count", "1"]))
        let captured = Self.checkedWrite(2, "other", call: Self.checkedCall(2, values: ["other", "2"], captures: ["other"]))
        let named = Self.checkedWrite(4, "count", call: Self.checkedCall(4, values: ["count", "3"]))
        #expect(source.contains("\nadvance == (\(lambda) /\\ \(captured))\n"))
        #expect(source.contains("\nbyName == (\(named) /\\ other' = other)\n"))
        for (entry, operation) in [(0, "+"), (2, "*"), (4, "+")] {
            let prefix = "__SwiftTLACheckedCall\(entry)"
            let callee = "\(prefix)Fn\(entry + 1)"
            let forwarded = "\(prefix)Cell0, \(prefix)Cell1"
            #expect(source.contains("\n    \(prefix)Fn\(entry)(\(forwarded)) == \(callee)(\(forwarded))\n"))
            let operands = "\(prefix)Cell4.value \(operation) \(prefix)Cell5.value"
            #expect(source.split(separator: "\n").contains {
                $0.hasPrefix("    \(callee)(") && $0.contains("value |-> (\(operands))")
            })
        }
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("a local operator that calls the operator parameter stays in the definition's LET")
    func localStaysInPlace() throws {
        let source = try Self.program(Self.reduceSet).renderModule().renderedModuleSource
        let choice = "(LET __Reduce_choiceCandidates0 == {x \\in s : TRUE} IN (CHOOSE x \\in __Reduce_choiceCandidates0 : "
            + "(\\A __Reduce_choiceOther1 \\in __Reduce_choiceCandidates0 : x <= __Reduce_choiceOther1)))"
        #expect(source.contains("\nReduceSet(op(_, _), set, base) == (LET RECURSIVE iter(_)\n"
            + "     iter(s) == (IF (s = {}) THEN base ELSE (LET x == \(choice) IN op(x, iter((s \\ {x}))))) IN iter(set))\n"))
        let left = "ReduceSet(LAMBDA x, y : (x + y), {1, 2}, count)"
        let right = "ReduceSet(LAMBDA x, y : (x * y), {3}, 1)"
        let leftCheck = Self.checkedCall(0, values: ["{1, 2}", "count"])
        let rightCheck = Self.checkedCall(3, values: ["{3}", "1"])
        let action = try #require(source.split(separator: "\n").first { $0.hasPrefix("advance == ") })
        #expect(action.hasPrefix("advance == (IF (IF (\(leftCheck).site # 1) THEN (IF (\(leftCheck).site # 2) "
            + "THEN (IF (\(rightCheck).site # 1) THEN (IF (\(rightCheck).site # 2) THEN "))
        #expect(action.hasSuffix(" THEN count' = (\(left) + \(right)) ELSE FALSE)"))
        #expect(source.contains("\n__SwiftTLAOverflowOperands0_2 == <<\(left), \(right)>>\n"))
        #expect(!source.contains("RECURSIVE ReduceSet"))
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("an imported library operator keeps its operator parameters, forwarded calls and LAMBDAs in both modules")
    func importedLibraryAsWritten() throws {
        let count = Var<Int>("count")
        func fold(_ op: FormalOperator) -> Expr<Int> {
            Expr<Int>(.operatorApplication(.reference("FoldFunctionOnSet", arity: 4), [
                .operator(op), .value(.int(0)), .value(.tupleLiteral([.int(2), .int(3)])),
                .value(.setLiteral([.int(1), .int(2)])),
            ]))
        }
        let spec = TLASpec("ImportedFold") {
            Import(FunctionsModule.module)
            Variable(count, 0)
            Algorithm("ImportedFold") {
                Do(TestControlLabel.advance) {
                    Assign(count, to: fold(Self.lambda(.add(.variable("x"), .variable("y"))))
                        + fold(Self.lambda(.multiply(.variable("x"), .variable("y")))))
                }
            }
        }
        let program = try Self.program(spec)
        let locals = try #require(program.operatorParameters).localNames
        #expect(locals.keys.contains { id in
            let signature = program[id].signature
            return locals[id] == "iter" && !signature.lexicalCaptures.isEmpty && !signature.callbackCaptures.isEmpty
        })
        let module = try program.renderModule()
        let plusCal = try #require(try program.renderAuthoredPlusCal(declarations: module)).text
        // The module extends Functions, which declares these names, so the root's typed copies take a suffix. The
        // typed copy of `CHOOSE x \in s : TRUE` is the least member, as the generated Swift chooses.
        let least = "(LET __ImportedFold_choiceCandidates0 == {x \\in s : TRUE} IN (CHOOSE x \\in __ImportedFold_choiceCandidates0 : "
            + "(\\A __ImportedFold_choiceOther1 \\in __ImportedFold_choiceCandidates0 : x <= __ImportedFold_choiceOther1)))"
        for source in [module.renderedModuleSource, plusCal] {
            #expect(source.contains("\nMapThenFoldSet_1(op(_, _), base, f(_), choose(_), S) == (LET RECURSIVE iter(_)\n"
                + "     iter(s) == (IF (s = {}) THEN base ELSE (LET x == choose(s) IN op(f(x), iter((s \\ {x}))))) IN iter(S))\n"))
            #expect(source.contains("\nFoldFunctionOnSet_1(op(_, _), base, fun, indices) == "
                + "MapThenFoldSet_1(op, base, LAMBDA i : fun[i], LAMBDA s : \(least), indices)\n"))
            #expect(source.contains("(FoldFunctionOnSet_1(LAMBDA x, y : (x + y), 0, <<2, 3>>, {1, 2})"
                + " + FoldFunctionOnSet_1(LAMBDA x, y : (x * y), 0, <<2, 3>>, {1, 2}))"))
            #expect(!source.contains("FoldFunctionOnSet_2"))
            #expect(!source.contains("resolvedFunction"))
        }
    }
}
