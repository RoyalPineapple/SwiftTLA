@testable import SwiftTLACheckedModel
import Testing

/// The model for
///
///     @TLAModel struct Counter {
///         static let limit = 5
///         private(set) var count = 0
///         @Action mutating func add(@In(1...3) amount: Int) throws {
///             try #when(count + amount <= Self.limit)
///             count += amount
///         }
///         @Invariant var bounded: Bool { count <= Self.limit }
///     }
///
/// built by hand, as the gate will build it.
@Suite struct CounterModelTests {
    static let at = SourceSpan(file: "Counter.swift", utf8: 0..<0)
    static let limit = ConstantID(0), count = FieldID(0), amount = ParameterID(0)

    static func counter(assigning value: Expr? = nil) throws -> Model {
        let at = Self.at
        let sum = try Expr.apply(.intAdd, [.field(count, .int, at: at), .parameter(amount, .int, at: at)], at: at)
        return try Model(
            name: Name("Counter"), span: at,
            constants: [.init(name: Name("limit"), value: .int(5, at: at), span: at)],
            fields: [.init(name: Name("count"), type: .int, start: .value(.int(0, at: at)), span: at)],
            locals: [],
            actions: [
                .init(
                    name: Name("add"),
                    parameters: [
                        .init(name: Name("amount"), type: .int,
                            domain: .members(try .apply(.closedRange, [.int(1, at: at), .int(3, at: at)], at: at)), span: at)
                    ],
                    fairness: .none,
                    body: [
                        .when(try .apply(.intLessOrEqual, [sum, .constant(limit, .int, at: at)], at: at), at),
                        .assign(count, value ?? sum, at)
                    ],
                    span: at)
            ],
            claims: [
                .init(name: Name("bounded"), role: .invariant,
                    condition: try .apply(.intLessOrEqual, [.field(count, .int, at: at), .constant(limit, .int, at: at)], at: at), span: at)
            ])
    }

    @Test func dumpReadsLikeTheSource() throws {
        #expect(try Self.counter().dump == """
            model Counter
            constant limit: int = 5
            field count: int = 0
            action add(amount: int in closedRange(1, 3))
              when intLessOrEqual(intAdd(count, amount), limit)
              assign count = intAdd(count, amount)
            invariant bounded = intLessOrEqual(count, limit)

            """)
    }

    @Test func anIllTypedApplicationCannotBeBuilt() {
        let at = Self.at
        #expect(throws: Expr.Malformed.self) { try Expr.apply(.intAdd, [.int(1, at: at), .bool(true, at: at)], at: at) }
        #expect(throws: Expr.Malformed.self) { try Expr.apply(.not, [.int(1, at: at)], at: at) }
        #expect(throws: Expr.Malformed.self) { try Expr.conditional(.int(1, at: at), .int(1, at: at), .int(2, at: at), at: at) }
    }

    @Test func aModelWhosePartsDisagreeCannotBeBuilt() {
        // The field is int; a bool cannot be assigned to it.
        #expect(throws: Expr.Malformed.self) { try Self.counter(assigning: .bool(true, at: Self.at)) }
        // A reference that claims the wrong type for its declaration.
        #expect(throws: Expr.Malformed.self) { try Self.counter(assigning: .field(Self.count, .string, at: Self.at)) }
    }

    /// `if count > 0 { let step = count }; count = step`: the `let` is bound in one arm, so the read after the `if`
    /// names nothing. A read inside the arm builds.
    static func branching(readingAfter: Bool) throws -> Model {
        let at = Self.at
        let step = LocalID(0)
        let read = Stmt.assign(count, .local(step, .int, at: at), at)
        let positive = try Expr.apply(.intLess, [.int(0, at: at), .field(count, .int, at: at)], at: at)
        let arm: [Stmt] = [.local(step, .field(count, .int, at: at), at)] + (readingAfter ? [] : [read])
        return try Model(
            name: Name("Counter"), span: at, constants: [],
            fields: [.init(name: Name("count"), type: .int, start: .value(.int(0, at: at)), span: at)],
            locals: [.init(name: Name("step"), type: .int, span: at)],
            actions: [.init(name: Name("add"), parameters: [], fairness: .none,
                body: [.branch(positive, then: arm, else: [], at)] + (readingAfter ? [read] : []), span: at)],
            claims: [])
    }

    @Test func aLocalIsReadOnlyWhereItIsBound() {
        #expect(throws: Never.self) { try Self.branching(readingAfter: false) }
        #expect(throws: Expr.Malformed.self) { try Self.branching(readingAfter: true) }
    }

    @Test func everyOperationHasATypingRule() {
        // Each operation accepts at least one of these operand lists, so no row is dead.
        let samples: [[ModelType]] = [
            [], [.int, .int], [.int], [.bool, .bool], [.bool], [.set(.int), .int], [.set(.int), .set(.int)], [.set(.int)],
            [.array(.int)], [.array(.int), .int], [.array(.int), .int, .int], [.optional(.int)],
            [.totalMap(.int, .bool), .int, .bool], [.totalMap(.bool, .int), .set(.bool)],
            [.range(.closed)], [.range(.halfOpen)], [.array(.array(.int))], [.set(.set(.int))],
            [.array(.int), .array(.int)], [.dictionary(.int, .bool)], [.dictionary(.int, .bool), .int], [.dictionary(.int, .bool), .int, .bool]
        ]
        for op in Op.allCases {
            #expect(samples.contains { op.resultType(for: $0) != nil }, "\(op.rawValue) accepts nothing")
        }
    }
}
