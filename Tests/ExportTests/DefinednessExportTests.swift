import Foundation
import SwiftTLACheckedModel
@testable import SwiftTLAExport
import TLAPlusParser
import Testing

/// Swift traps where TLA+ has no opinion: a zero divisor, an index outside an array. The export
/// writes the condition for "Swift would not trap" as an invariant, so TLC reports the state
/// where the Swift machine would crash.
@Suite struct DefinednessExportTests {
    static let at = SourceSpan(file: "Divider.swift", utf8: 0..<0)

    /// The gate lets a member call's checks run before an earlier call only when that call cannot
    /// trap (`Op.canTrap`); the export writes a definedness condition for each operation that can.
    /// One list, read twice: they must name the same operations.
    @Test(arguments: Op.allCases) func trappingOperationsHaveADefinednessCondition(_ op: Op) {
        #expect(op.canTrap == (op.rule.definedWhen != nil))
    }

    /// `var count = 7`, `var last = 0`, and
    ///
    ///     @Action mutating func divide(@In(-2...2) by: Int) throws {
    ///         try #when(by != 0 && count / by > -10)      // only when `guarded`
    ///         last = count % by
    ///         count = count / by
    ///     }
    ///     @Invariant var truncates: Bool { -7 / 2 == -3 && -7 % 2 == -1 && 7 / -2 == -3 && 7 % -2 == 1 }
    static func divider(guarded: Bool) throws -> Model {
        let at = Self.at
        func int(_ value: Int) -> Expr { .int(value, at: at) }
        func apply(_ op: Op, _ operands: Expr...) throws -> Expr { try .apply(op, operands, at: at) }
        let count = Expr.field(FieldID(0), .int, at: at)
        let by = Expr.parameter(ParameterID(0), .int, at: at)
        var body: [Stmt] = []
        if guarded {
            body.append(
                .when(try apply(.and, apply(.notEqual, by, int(0)), apply(.intGreater, apply(.intDivide, count, by), int(-10))), at))
        }
        body.append(.assign(FieldID(1), try apply(.intRemainder, count, by), at))
        body.append(.assign(FieldID(0), try apply(.intDivide, count, by), at))
        let facts: [(Op, Int, Int, Int)] = [(.intDivide, -7, 2, -3), (.intRemainder, -7, 2, -1), (.intDivide, 7, -2, -3), (.intRemainder, 7, -2, 1)]
        var truncates = Expr.bool(true, at: at)
        for (op, left, right, expected) in facts.reversed() {
            truncates = try apply(.and, apply(.equal, apply(op, int(left), int(right)), int(expected)), truncates)
        }
        return try Model(
            name: Name("Divider"), span: at, constants: [],
            fields: [
                .init(name: Name("count"), type: .int, start: .value(int(7)), span: at),
                .init(name: Name("last"), type: .int, start: .value(int(0)), span: at),
            ],
            locals: [],
            actions: [
                .init(
                    name: Name("divide"),
                    parameters: [.init(name: Name("by"), type: .int, domain: .members(try apply(.closedRange, int(-2), int(2))), span: at)],
                    fairness: .none, body: body, span: at)
            ],
            claims: [.init(name: Name("truncates"), role: .invariant, condition: truncates, span: at)])
    }

    @Test func aTrapBecomesAnInvariantUnderTheTestsSwiftMakesFirst() throws {
        let exported = try Self.divider(guarded: true).exported()
        // The guard's right side divides only when its left side held; the statements after the
        // guard run only when the guard let the step through.
        #expect(exported.tla.contains(
            "divide_defined == \\A by \\in -2..2 : (by /= 0 => by /= 0) "
                + "/\\ (by /= 0 /\\ SwiftDiv(count, by) > -10 => by /= 0 /\\ by /= 0)"), "\(exported.tla)")
        #expect(exported.configuration.contains("INVARIANT divide_defined\n"))
    }

    @Test func withoutTheGuardTheConditionIsBare() throws {
        let exported = try Self.divider(guarded: false).exported()
        #expect(exported.tla.contains("divide_defined == \\A by \\in -2..2 : by /= 0 /\\ by /= 0"), "\(exported.tla)")
    }

    @Test func divisionGoesThroughThePreludeOnce() throws {
        let exported = try Self.divider(guarded: true).exported()
        #expect(exported.tla.contains("SwiftAbs(n) == IF n < 0 THEN -n ELSE n"))
        #expect(exported.tla.components(separatedBy: "SwiftDiv(a, b) ==").count == 2)
        #expect(exported.tla.contains("SwiftRem(a, b) == a - b * SwiftDiv(a, b)"))
        // A model that never divides carries none of it.
        #expect(!(try CounterExportTests.counter(withSteps: true).exported().tla.contains("Swift")))
    }

    @Test func aConstantLiteralDivisorStillNeedsNoSpecialCase() throws {
        // `truncates` divides by literals. Its condition is written like any other, not folded.
        let exported = try Self.divider(guarded: true).exported()
        #expect(exported.tla.contains("truncates_defined =="))
        #expect(exported.configuration.contains("INVARIANT truncates_defined\nINVARIANT truncates\n"))
    }

    @Test func aSubscriptCountsFromOneAndMustBeInRange() throws {
        let at = Self.at
        let items = Expr.field(FieldID(0), .array(.int), at: at)
        let index = Expr.parameter(ParameterID(0), .int, at: at)
        let model = try Model(
            name: Name("Picks"), span: at, constants: [],
            fields: [
                .init(name: Name("items"), type: .array(.int), start: .value(try .arrayLiteral([.int(7, at: at)], of: .int, at: at)), span: at),
                .init(name: Name("picked"), type: .int, start: .value(.int(0, at: at)), span: at),
            ],
            locals: [],
            actions: [
                .init(
                    name: Name("pick"),
                    parameters: [.init(name: Name("index"), type: .int, domain: .members(try .apply(.closedRange, [.int(0, at: at), .int(3, at: at)], at: at)), span: at)],
                    fairness: .none, body: [.assign(FieldID(1), try .apply(.arraySubscript, [items, index], at: at), at)], span: at)
            ],
            claims: [])
        let exported = try model.exported()
        #expect(exported.tla.contains("/\\ picked' = items[index + 1]"), "\(exported.tla)")
        #expect(exported.tla.contains("pick_defined == \\A index \\in 0..3 : index \\in 0..Len(items) - 1"))
    }

    @Test(arguments: [false, true]) func theModuleParsesAndMatchesItsGoldenFile(guarded: Bool) throws {
        let exported = try Self.divider(guarded: guarded).exported()
        let tree = Parser.parse(source: exported.tla)
        #expect(!tree.hasError, "\(exported.tla)")
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Goldens").appendingPathComponent(guarded ? "Divider" : "DividerUnguarded")
        let module = folder.appendingPathComponent("Divider.tla"), configuration = folder.appendingPathComponent("Divider.cfg")
        if ProcessInfo.processInfo.environment["SWIFTTLA_RECORD_GOLDENS"] == "1" {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try exported.tla.write(to: module, atomically: true, encoding: .utf8)
            try exported.configuration.write(to: configuration, atomically: true, encoding: .utf8)
        }
        #expect(try String(contentsOf: module, encoding: .utf8) == exported.tla)
        #expect(try String(contentsOf: configuration, encoding: .utf8) == exported.configuration)
    }
}
