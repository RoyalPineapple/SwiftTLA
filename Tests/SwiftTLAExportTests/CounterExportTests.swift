import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import TLAPlusParser
import TLAPlusSyntax
import Testing

/// The whole path for one small model: checked model in, module and configuration out.
@Suite struct CounterExportTests {
    static let at = SourceSpan(file: "Counter.swift", utf8: 0..<0)

    /// `static let limit = 5`, `var count = 0`, `var steps = 0`, and
    ///
    ///     @Action mutating func add(@In(1...3) amount: Int) throws {
    ///         try #when(count + amount <= Self.limit)
    ///         count += amount
    ///         if count == Self.limit { steps = 0 } else { steps += 1 }
    ///     }
    ///     @Action @Fair mutating func reset() throws { try #when(count == Self.limit); count = 0 }
    static func counter(withSteps: Bool) throws -> Model {
        let at = Self.at
        let limit = Expr.constant(ConstantID(0), .int, at: at)
        let count = Expr.field(FieldID(0), .int, at: at)
        let steps = Expr.field(FieldID(1), .int, at: at)
        let amount = Expr.parameter(ParameterID(0), .int, at: at)
        let sum = try Expr.apply(.intAdd, [count, amount], at: at)
        var fields: [Model.Field] = [.init(name: Name("count"), type: .int, start: .value(.int(0, at: at)), span: at)]
        var body: [Stmt] = [
            .when(try .apply(.intLessOrEqual, [sum, limit], at: at), at),
            .assign(FieldID(0), sum, at),
        ]
        var actions: [Model.Action] = []
        if withSteps {
            fields.append(.init(name: Name("steps"), type: .int, start: .value(.int(0, at: at)), span: at))
            body.append(
                .branch(
                    try .apply(.equal, [count, limit], at: at),
                    then: [.assign(FieldID(1), .int(0, at: at), at)],
                    else: [.assign(FieldID(1), try .apply(.intAdd, [steps, .int(1, at: at)], at: at), at)], at))
            actions.append(
                .init(
                    name: Name("reset"), parameters: [], fairness: .weak,
                    body: [.when(try .apply(.equal, [count, limit], at: at), at), .assign(FieldID(0), .int(0, at: at), at)],
                    span: at))
        }
        let range = try Expr.apply(.closedRange, [.int(1, at: at), .int(3, at: at)], at: at)
        actions.insert(
            .init(
                name: Name("add"),
                parameters: [.init(name: Name("amount"), type: .int, domain: .members(range), span: at)],
                fairness: .none, body: body, span: at), at: 0)
        return try Model(
            name: Name("Counter"), span: at,
            constants: [.init(name: Name("limit"), value: .int(5, at: at), span: at)],
            fields: fields, locals: [], actions: actions,
            claims: [
                .init(name: Name("bounded"), role: .invariant, condition: try .apply(.intLessOrEqual, [count, limit], at: at), span: at)
            ])
    }

    @Test func counterReadsLikeHandWrittenTLA() throws {
        let exported = try Self.counter(withSteps: false).exported()
        #expect(exported.tla == """
            ---- MODULE Counter ----
            EXTENDS Integers

            VARIABLE count

            limit == 5

            Init == count = 0

            add(amount) ==
                /\\ count + amount <= limit
                /\\ count' = count + amount

            Next == \\E amount \\in 1..3 : add(amount)

            Spec == Init /\\ [][Next]_count

            bounded == count <= limit

            TypeOK == count \\in Int
            ====

            """)
        #expect(exported.configuration == """
            SPECIFICATION Spec
            INVARIANT bounded
            INVARIANT TypeOK
            CHECK_DEADLOCK FALSE

            """)
    }

    @Test func aLaterStatementSeesAnEarlierAssignment() throws {
        let exported = try Self.counter(withSteps: true).exported()
        // `if count == limit` runs after `count += amount`, so it reads the new count.
        #expect(exported.tla.contains(
            "/\\ IF count + amount = limit THEN count' = count + amount /\\ steps' = 0 "
                + "ELSE count' = count + amount /\\ steps' = steps + 1"))
        #expect(exported.tla.contains("UNCHANGED steps"))
        #expect(exported.tla.contains("Spec == Init /\\ [][Next]_vars /\\ WF_vars(reset)"))
    }

    @Test(arguments: [false, true]) func theModuleParses(withSteps: Bool) throws {
        let exported = try Self.counter(withSteps: withSteps).exported()
        let tree = Parser.parse(source: exported.tla)
        #expect(!tree.hasError, "\(exported.tla)")
        #expect(tree.description == exported.tla)
    }

    /// The committed modules under `Goldens/` are what SANY and TLC are run on. Set
    /// `SWIFTTLA_RECORD_GOLDENS=1` to rewrite them after an intended change, and read the diff.
    @Test(arguments: [false, true]) func theModuleMatchesItsGoldenFile(withSteps: Bool) throws {
        let exported = try Self.counter(withSteps: withSteps).exported()
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Goldens").appendingPathComponent(withSteps ? "CounterWithSteps" : "Counter")
        let module = folder.appendingPathComponent("Counter.tla"), configuration = folder.appendingPathComponent("Counter.cfg")
        if ProcessInfo.processInfo.environment["SWIFTTLA_RECORD_GOLDENS"] == "1" {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try exported.tla.write(to: module, atomically: true, encoding: .utf8)
            try exported.configuration.write(to: configuration, atomically: true, encoding: .utf8)
        }
        #expect(try String(contentsOf: module, encoding: .utf8) == exported.tla)
        #expect(try String(contentsOf: configuration, encoding: .utf8) == exported.configuration)
    }

    @Test func anOperationThatNeedsTheDefinednessPassStopsTheExport() throws {
        let at = Self.at
        let quotient = try Expr.apply(.intDivide, [.int(6, at: at), .int(2, at: at)], at: at)
        let model = try Model(
            name: Name("Divides"), span: at, constants: [.init(name: Name("half"), value: quotient, span: at)],
            fields: [], locals: [], actions: [], claims: [])
        #expect(throws: ExportDefect.self) { try model.exported() }
    }
}
