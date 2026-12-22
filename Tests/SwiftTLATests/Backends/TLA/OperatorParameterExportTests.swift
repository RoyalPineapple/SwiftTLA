import SwiftTLACompiler
import Testing

/// Include both ordinary runs and the signed limit so the exported calls must
/// distinguish which arithmetic operation fails, with its operands in source order.
struct OperatorParameterExportTests {
    private func applyTo() throws -> CheckedTurn {
        try CheckedTurn(source: """
            @TLAModel struct OperatorParameter {
                private(set) var count = #anyOf(Set([0, Int.max]))
                private(set) var other = #anyOf(Set([1, Int.max]))
                private static func ApplyTo(_ op: (Int, Int) -> Int, _ a: Int, _ b: Int) -> Int { op(a, b) }
                private static func Plus(_ p: Int, _ q: Int) -> Int { p + q }
                @Action mutating func advance() {
                    count = Self.ApplyTo({ x, y in x + y }, count, 1)
                    other = Self.ApplyTo({ x, y in x * other }, other, 2)
                }
                @Action mutating func byName() { count = Self.ApplyTo(Plus, count, 3) }
            }
            """, declaration: "OperatorParameter")
    }

    private func number(_ value: Int) -> String { ConfiguredInt64.literal(value) }

    @Test("a state-reading callback guards its assignment and reports its own multiplication operands")
    func stateReadingCallbackRetainsOverflowOperands() throws {
        let turn = try applyTo()
        let safety = try turn.safety("advance")
        let first = "ApplyTo_defined(count, \(number(1)))"
        let second = "ApplyTo_2_defined(other, \(number(2)))"
        #expect(try turn.definition(safety) == "\(first) /\\ \(second)")
        #expect(try turn.definition("ApplyTo_2_defined") == "ApplyTo_2_op_defined(a, b)")
        #expect(try turn.definition("ApplyTo_2_op_defined") == "__SwiftIntCanMultiply(argument0, other)")
        let step = try turn.definition("advance")
        #expect(step.hasPrefix("IF \(safety) THEN ") && step.hasSuffix(" ELSE FALSE"))
        #expect(step.contains("other' = ApplyTo_2(other, \(number(2)))"))
        let failure = try turn.definition(turn.failure("advance"))
        #expect(failure.hasPrefix("IF \(first) THEN ApplyTo_2_failure"))
        #expect(failure.contains(" ELSE ApplyTo_failure"))
        #expect(turn.bundle.tla.split(separator: "\n").contains {
            $0.hasPrefix("ApplyTo_2_op_failure") &&
                $0.hasSuffix(#"(argument0, argument1) == <<"integerOverflow.multiplication", <<argument0, other>>>>"#)
        })
        let before = try turn.definition(turn.before("advance"))
        #expect(before.contains("IF \(first) THEN <<ApplyTo(count, \(number(1)))>> ELSE <<>>"))
    }

    @Test("two closures and a named function each have the right checked body")
    func forwardsEachCallback() throws {
        let turn = try applyTo()
        #expect(try turn.definition("ApplyTo") == "ApplyTo_op(a, b)")
        #expect(try turn.definition("ApplyTo_op") == "__SwiftIntAdd(argument0, argument1)")
        #expect(try turn.definition("ApplyTo_2") == "ApplyTo_2_op(a, b)")
        #expect(try turn.definition("ApplyTo_2_op") == "__SwiftIntMultiply(argument0, other)")
        #expect(try turn.definition("ApplyTo_3") == "Plus(a, b)")
        #expect(try turn.definition("Plus") == "__SwiftIntAdd(p, q)")
        #expect(try turn.definition("ApplyTo_3_defined") == "Plus_defined(a, b)")
        #expect(try turn.definition("Plus_defined") == "__SwiftIntCanAdd(p, q)")
        let advance = try turn.definition("advance")
        #expect(advance.contains("count' = ApplyTo(count, \(number(1)))"))
        #expect(advance.contains("other' = ApplyTo_2(other, \(number(2)))"))
        let named = try turn.definition("byName")
        #expect(named.contains("count' = ApplyTo_3(count, \(number(3)))"))
        #expect(named.contains("UNCHANGED other"))
        #expect(!turn.bundle.tla.contains("resolvedFunction"))
    }

    @Test("a recursive local passes its operator parameter through each smaller set")
    func localCallsOperatorParameter() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Reduce {
                private(set) var count = #anyOf(Set([0, Int.max]))
                private static func ReduceSet(_ op: (Int, Int) -> Int, _ set: Set<Int>, _ base: Int) -> Int {
                    func iter(_ s: Set<Int>) -> Int {
                        if s.isEmpty { return base }
                        let x = #choose(from: s) { x in true }
                        return op(x, iter(s.subtracting([x])))
                    }
                    return iter(set)
                }
                @Action mutating func advance() {
                    count = Self.ReduceSet({ x, y in x + y }, Set([1, 2]), count)
                        + Self.ReduceSet({ x, y in x * y }, Set([3]), 1)
                }
            }
            """, declaration: "Reduce")
        for (prefix, operation) in [("ReduceSet", "Add"), ("ReduceSet_2", "Multiply")] {
            #expect(try turn.definition(prefix) == "\(prefix)_iter(set, set, base)")
            #expect(try turn.definition(prefix + "_op") == "__SwiftInt\(operation)(argument0, argument1)")
            #expect(try turn.definition(prefix + "_op_defined") == "__SwiftIntCan\(operation)(argument0, argument1)")
            let recursive = try turn.definition(prefix + "_iter")
            #expect(recursive.hasPrefix("IF s = {} THEN base ELSE LET "))
            #expect(recursive.contains("CHOOSE ") && recursive.contains("__SwiftIntLessEqual("))
            #expect(recursive.contains("IN \(prefix)_op("))
            #expect(recursive.contains("IF Cardinality(s \\ {"))
            #expect(recursive.contains("< Cardinality(s) THEN \(prefix)_iter(s \\ {"))
            let guardBody = try turn.definition(prefix + "_iter_defined")
            #expect(guardBody.contains("/= {}"))
            #expect(guardBody.contains(prefix + "_op_defined("))
        }
        let first = "{\(number(1)), \(number(2))}, count"
        let second = "{\(number(3))}, \(number(1))"
        let operands = "ReduceSet(\(first)), ReduceSet_2(\(second))"
        let safety = try turn.safety("advance")
        #expect(try turn.definition(safety) ==
            "ReduceSet_defined(\(first)) /\\ ReduceSet_2_defined(\(second)) /\\ __SwiftIntCanAdd(\(operands))")
        #expect(try turn.definition("advance") == "IF \(safety) THEN count' = __SwiftIntAdd(\(operands)) ELSE FALSE")
        let failure = try turn.definition(turn.failure("advance"))
        #expect(failure.contains("ReduceSet_defined(\(first))"))
        #expect(failure.contains("ReduceSet_2_defined(\(second))"))
        #expect(failure.contains("<<\"integerOverflow.addition\", <<\(operands)>>>>"))
        #expect(!turn.bundle.tla.contains("resolvedFunction"))
    }
}
