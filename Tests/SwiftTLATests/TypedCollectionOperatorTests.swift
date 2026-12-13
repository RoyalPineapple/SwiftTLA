@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
@testable import SwiftTLA
@testable import UpstreamParity
import SwiftTLAMacros
import SwiftParser
import SwiftSyntax
import Testing
import Foundation

private func parseExpression(_ source: String) throws -> ExprSyntax {
    try #require(Parser.parse(source: source).statements.first?.item.as(ExprSyntax.self))
}

private struct DecodedLiteral: FormalCollectionElement {
    let number: Int
    let decodingID = UUID()
    let invalid: Bool

    init(_ number: Int, invalid: Bool = false) {
        self.number = number
        self.invalid = invalid
    }

    init?(formalValue: TLAValue) {
        guard case .int(let number) = formalValue else { return nil }
        self.init(number, invalid: number < 0)
    }

    static func equal(_ lhs: Self, _ rhs: Self) -> Bool { lhs.number == rhs.number }
    static func hash(_ value: Self, into hasher: inout Hasher) { hasher.combine(value.number) }

    static var defaultValue: Self { Self(0) }
    var tlaValue: TLAValue { .int(number) }
    var sourceIssue: SourceModelIssue? {
        invalid ? .finiteDomainValue(type: "DecodedLiteral", value: String(number)) : nil
    }
}

private enum InvalidLiteralDomain: String, CaseIterable, FiniteTLAValueDomain {
    case first
    case second

    static var defaultValue: Self { .first }
    static let finiteValues = allCases
}

private enum EmptyFiniteDomain: String, FiniteTLAValueDomain {
    case placeholder

    static var defaultValue: Self { .placeholder }
    static let finiteValues: [Self] = []
}

private enum DuplicateFiniteDomain: String, FiniteTLAValueDomain {
    case first

    static var defaultValue: Self { .first }
    static let finiteValues: [Self] = [.first, .first]
}

private enum PartialFiniteDomain: String, FiniteTLAValueDomain {
    case first
    case second

    static var defaultValue: Self { .first }
    static let finiteValues: [Self] = [.first]
}

@TLAModel
private enum TypedCollectionGeneratedModel {
    struct State {
        var values: Set<Int>
        var empty: [Int] = [Int]()
    }

    enum Action: String, CaseIterable, Sendable {
        case keepEvenSquares
        case emptyMembership
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TypedCollectionGeneratedModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                values: .value(IntRange(1, through: 4)))
            let typedCollectionGeneratedModel = Algorithm(label: "TypedCollectionGeneratedModel") {
                Do(Action.keepEvenSquares) {
                    Assign(state.values, to:
                        state.values.expr
                            .filtering { value in value.expr % 2 == 0 }
                            .mapping { value in value.expr * value.expr }
                    )
                }
                Do(Action.emptyMembership) {
                    Guard(state.empty.contains(1 / state.empty.count))
                }
            }
            typedCollectionGeneratedModel
        }
    }
}

@TLAModel
private enum TypedQuantifierGeneratedModel {
    struct State {
        var result: Bool = false
        var members: Set<Int>
        var divisors: [Int]
    }

    enum Action: String, CaseIterable, Sendable {
        case findEven
        case allPositive
        case emptyAll
        case emptyAny
        case updateMembers
        case falseBeforeError
        case firstError
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TypedQuantifierGeneratedModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                members: .value(Set<Int>()),
                divisors: .value([1, 0, -1, 1]))
            let typedQuantifierGeneratedModel = Algorithm(label: "TypedQuantifierGeneratedModel") {
                Do(Action.findEven) {
                    Assign(state.result, to: IntRange(1, through: 4).contains { value in
                        value.expr % 2 == 0
                    })
                }
                Do(Action.allPositive) {
                    Assign(state.result, to: IntRange(1, through: 4).allSatisfy { value in
                        value.expr > 0
                    })
                }
                Do(Action.emptyAll) {
                    Assign(state.result, to: IntRange(2, through: 1).allSatisfy { value in value.expr < 0 })
                }
                Do(Action.emptyAny) {
                    Assign(state.result, to: IntRange(2, through: 1).contains(where: { value in value.expr >= 0 }))
                }
                Do(Action.updateMembers) {
                    // A step of an Algorithm assigns `members` once, as a PlusCal label does.
                    state.members.set(state.members.inserting(1).union(IntRange(1, through: 5).filter({ $0 <= 3 }))
                        .removing(2).removing(4))
                    state.result.set(state.members.count == 2 && state.members.contains(1) && state.members.contains(3)
                        && state.divisors.count(where: { $0 == 1 }) == 2)
                }
                Do(Action.falseBeforeError) {
                    state.result.set(state.divisors.allSatisfy { divisor in 1.modulo(divisor.expr) != 0 })
                }
                Do(Action.firstError) {
                    state.result.set(state.divisors.allSatisfy { divisor in 1.modulo(divisor.expr) == 0 })
                }
            }
            typedQuantifierGeneratedModel
        }
    }
}

@TLAModel
private enum ZeroBasedSequenceGeneratedModel {
    struct State {
        var input: ZeroBasedSequence<Int>
        var table: ZeroBasedSequence<Int>
    }

    enum Action: String, CaseIterable, Sendable {
        case writeFirst
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ZeroBasedSequenceGeneratedModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                input: .oneOf(ZeroBasedSequences(
                    of: SetExpr<Int>.literal(0, 1),
                    lengths: 1...2
                )),
                table: .value(ZeroBasedSequence<Int>.filled(
                    length: State.initial(\.input).count * 2 + 1,
                    with: -1
                )))
            let zeroBasedSequenceGeneratedModel = Algorithm(label: "ZeroBasedSequenceGeneratedModel") {
                Do(Action.writeFirst) {
                    Assign(state.table, to: state.table.updating(0, to: state.input[0]))
                }
            }
            zeroBasedSequenceGeneratedModel
        }
    }
}

@TLAModel
private enum ContextualCollectionModel {
    enum Key: String, CaseIterable, FiniteTLAValueDomain {
        case first = "key-first", second = "key-second"
        static var defaultValue: Self { .first }
        static let finiteValues = allCases
    }
    enum Entry: String, CaseIterable, FiniteTLAValueDomain {
        case first = "entry-first", second = "entry-second"
        static var defaultValue: Self { .first }
        static let finiteValues = allCases
    }

    struct State {
        var table: [Key: Entry]
        var selected: Entry
    }

    enum Action: String, CaseIterable, Sendable {
        case update
        case read
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ContextualCollectionModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                table: .value([Key.first: Entry.first, Key.second: Entry.first]),
                selected: .value(Entry.first))
            let contextualCollectionModel = Algorithm(label: "ContextualCollectionModel") {

                Do(Action.update, when: state.selected == .first) {
                    Assign(state.table, to: state.table.updating(Key.first, to: If(state.table[Key.first] == Entry.first, then: Entry.second, else: state.table[Key.first])))
                }
                Do(Action.read) {
                    Assign(state.selected, to: state.table.updating(Key.second, to: Entry.second)[Key.first])
                }
            }
            contextualCollectionModel
        }
    }
}

@TLAModel
private enum FoldGeneratedModel {
    struct State {
        var values: [Int]
        var total: Int = 0
        var function: [Int: Int]
        var functionTotal: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case fold
        case sumFunction
        case maskedFailure
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FoldGeneratedModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                values: .value([1, 2, 2, 3]),
                function: .value([0: 2, 1: -3, 2: 4]))
            Import(FunctionsModule.module)
            let foldGeneratedModel = Algorithm(label: "FoldGeneratedModel") {
                Do(Action.fold) {
                    Assign(state.total, to: Fold(state.values.expr, startingWith: 4) { element, accumulated in
                        element - accumulated
                    })
                }
                Do(Action.sumFunction) {
                    Assign(state.functionTotal, to: Sum(state.function, over: IntRange(0, through: 2)))
                }
                Do(Action.maskedFailure) {
                    Assign(state.total, to: Fold(TupleExpr<Int>.literal(1, 0), startingWith: 4) { element, accumulated in
                        1 / element
                    })
                }
            }
            foldGeneratedModel
        }
    }
}

@Suite(.serialized) struct TypedCollectionOperatorTests {
    @Test("Collection values retain typed elements without decoding them again")
    func collectionElementsDecodeOnce() throws {
        let tuple = try #require(TupleExpr<DecodedLiteral>(formalValue: .tuple([.int(1), .int(2)])))
        let tupleIDs = tuple.elements.map(\.decodingID)
        #expect(tuple.elements.map(\.decodingID) == tupleIDs)
        #expect(tuple.tlaValue == .tuple([.int(1), .int(2)]))

        let first = DecodedLiteral(1)
        let set = SetExpr(first, DecodedLiteral(1), DecodedLiteral(2))
        #expect(set.elements.count == 2)
        #expect(set.elements.contains { $0.decodingID == first.decodingID })
        let decoded = try #require(SetExpr<DecodedLiteral>(formalValue: .set([.int(1), .int(2)])))
        let setIDs = Set(decoded.elements.map(\.decodingID))
        #expect(Set(decoded.elements.map(\.decodingID)) == setIDs)
        #expect(Set([set, decoded]).count == 1)
        #expect(set.tlaValue == .set([.int(1), .int(2)]))
    }

    @Test("Invalid modeled values fail through every constant-expression boundary")
    func invalidValuesCannotLoseTheirDiagnostics() throws {
        let invalid = DecodedLiteral(1, invalid: true)
        let expressions: [StateExpr] = [
            invalid.stateExpr,
            invalid.expr.raw,
            SetExpr(DecodedLiteral(1), invalid).stateExpr,
            SetExpr<DecodedLiteral>.literal(invalid).raw,
            TupleExpr<DecodedLiteral>.literal(invalid).raw,
            Pair(first: invalid, second: 1).stateExpr,
            Pair<DecodedLiteral, Int>.literal(invalid, 1).raw,
            ZeroBasedSequence<DecodedLiteral>.literal(invalid).raw,
            ZeroBasedSequence<DecodedLiteral>.filled(length: 1.expr, with: invalid).raw,
            PartialFunction<PartialFiniteDomain, DecodedLiteral>.literal((.first, invalid)).raw,
            Function<PartialFiniteDomain, DecodedLiteral>.literal(
                (.first, invalid), (.second, DecodedLiteral(2))
            ).raw,
            SetExpr<DecodedLiteral>().expr.removing(invalid).raw,
            Function<DuplicateFiniteDomain, Int>().stateExpr
        ]
        for expression in expressions {
            let specification = TLASpec(name: "InvalidValue", variables: [
                .init(name: "value", initialization: .expression(expression), origin: .source)
            ], actions: [], invariants: [])
            #expect(throws: CompilationDiagnostic.self) { try specification.compile() }
        }
        #expect(SetExpr<DecodedLiteral>(formalValue: .set([.int(-1)])) == nil)
        #expect(TupleExpr<DecodedLiteral>(formalValue: .tuple([.int(-1)])) == nil)
        #expect(Pair<DecodedLiteral, Int>(formalValue: .tuple([.int(-1), .int(1)])) == nil)
    }

    @Test("Function and zero-based sequence reads retain decoded values")
    func indexedValuesDecodeOnce() throws {
        let raw: TLAValue = .function([.string("first"): .int(1)])
        let total = try #require(Function<PartialFiniteDomain, DecodedLiteral>(formalValue: raw))
        let partial = try #require(PartialFunction<PartialFiniteDomain, DecodedLiteral>(formalValue: raw))
        let totalValue = try #require(total[.first])
        let partialValue = try #require(partial[.first])
        #expect(total[.first]?.decodingID == totalValue.decodingID)
        #expect(partial[.first]?.decodingID == partialValue.decodingID)
        #expect(total[.second] == nil)
        #expect(partial[.second] == nil)
        #expect(total.tlaValue == raw)
        #expect(partial.tlaValue == raw)
        let anotherTotal = try #require(Function<PartialFiniteDomain, DecodedLiteral>(formalValue: raw))
        let anotherPartial = try #require(PartialFunction<PartialFiniteDomain, DecodedLiteral>(formalValue: raw))
        #expect(Set([total, anotherTotal]).count == 1)
        #expect(Set([partial, anotherPartial]).count == 1)

        let sequenceValue: TLAValue = .function([.int(0): .int(1), .int(1): .int(2)])
        let sequence = try #require(ZeroBasedSequence<DecodedLiteral>(formalValue: sequenceValue))
        let first = try #require(sequence.element(at: 0))
        #expect(sequence.element(at: 0)?.decodingID == first.decodingID)
        #expect(sequence.element(at: 1)?.number == 2)
        #expect(sequence.element(at: -1) == nil)
        #expect(sequence.element(at: 2) == nil)
        #expect(sequence.tlaValue == sequenceValue)
        let anotherSequence = try #require(ZeroBasedSequence<DecodedLiteral>(formalValue: sequenceValue))
        #expect(Set([sequence, anotherSequence]).count == 1)
    }

    @Test("Indexed values reject invalid decoded members and malformed domains")
    func indexedValuesRejectInvalidData() {
        let invalid: TLAValue = .function([.string("first"): .int(-1)])
        #expect(Function<PartialFiniteDomain, DecodedLiteral>(formalValue: invalid) == nil)
        #expect(PartialFunction<PartialFiniteDomain, DecodedLiteral>(formalValue: invalid) == nil)
        let malformedSequences: [TLAValue] = [
            .function([.int(0): .int(-1)]),
            .function([.int(-1): .int(1)]),
            .function([.int(1): .int(1)]),
            .function([.int(0): .int(1), .int(2): .int(2)]),
            .function([.string("0"): .int(1)]),
            .function([.int(0): .bool(true)])
        ]
        for value in malformedSequences {
            #expect(ZeroBasedSequence<DecodedLiteral>(formalValue: value) == nil)
        }
        #expect(ZeroBasedSequence<DecodedLiteral>(formalValue: .function([:])) != nil)
    }

    @Test("Swift sets reject invalid members and colliding formal identities")
    func rejectsInvalidAndCollidingSetMembers() throws {
        func check<Value: TLAValueType & Hashable>(_ valid: Value, _ invalid: Value) throws {
            #expect(valid.tlaValue == invalid.tlaValue)
            #expect(valid.sourceIssue == nil)
            #expect(invalid.sourceIssue != nil)
            #expect(valid != invalid)
            for members in [Set([valid, invalid]), Set([invalid, valid])] {
                #expect(members.count == 2)
                #expect(members.filter { $0.sourceIssue != nil }.count == 1)
                let expression = StateExpr.setLiteral(members.map(\.stateExpr))
                let specification = TLASpec(name: "InvalidSetMember", variables: [
                    .init(name: "value", initialization: .expression(expression), origin: .source)
                ], actions: [], invariants: [])
                #expect(throws: CompilationDiagnostic.self) { try specification.compile() }
            }
        }
        try check(SetExpr(DecodedLiteral(1)), SetExpr(DecodedLiteral(1, invalid: true)))
        try check(Pair(first: DecodedLiteral(1), second: 2),
                  Pair(first: DecodedLiteral(1, invalid: true), second: 2))

        try check(Triple(first: 0, second: DecodedLiteral(1), third: 2),
                  Triple(first: 0, second: DecodedLiteral(1, invalid: true), third: 2))
        try check(Quadruple(first: 0, second: 1, third: DecodedLiteral(2), fourth: 3),
                  Quadruple(first: 0, second: 1, third: DecodedLiteral(2, invalid: true), fourth: 3))
        try check(Quintuple(first: 0, second: 1, third: 2, fourth: 3, fifth: DecodedLiteral(4)),
                  Quintuple(first: 0, second: 1, third: 2, fourth: 3, fifth: DecodedLiteral(4, invalid: true)))

        let valid: FormalDictionary<Int, DecodedLiteral> = [0: DecodedLiteral(1)]
        let invalid: FormalDictionary<Int, DecodedLiteral> = [0: DecodedLiteral(1, invalid: true)]
        try check(Pair(first: Pair(first: valid, second: 2), second: 3),
                  Pair(first: Pair(first: invalid, second: 2), second: 3))

        let members: Set<CollidingFunctionKey> = [.first, .second]
        #expect(members.count == 2)
        let specification = TLASpec(name: "CollidingMembers", variables: [
            .init(name: "members", initialization: .expression(members.stateExpr), origin: .source)
        ], actions: [], invariants: [])
        do {
            _ = try specification.compile()
            Issue.record("Distinct Swift members with one formal value must fail compilation")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidFormalDeclaration)
            #expect(diagnostic.actual.contains("distinct Swift members have the same formal value"))
        }
    }

    @Test("Native collection access uses contextual enum keys and values")
    func contextualCollectionAccessExecutesNatively() throws {
        var machine = try ContextualCollectionModel.Machine.makeMachine()
        try machine.send(.update)
        #expect(machine.state.table[.first] == .second)
        #expect(machine.state.table[.second] == .first)
        try machine.send(.read)
        #expect(machine.state.selected == .second)
    }

    @Test("Constants preserve validation failures even when unused")
    func invalidConstantsFailCompilation() throws {
        let constants = [
            Constant("invalid", DecodedLiteral(1, invalid: true)),
            Constant("invalid", Pair(first: DecodedLiteral(1, invalid: true), second: 2)),
            Constant("invalid", SetExpr(DecodedLiteral(1), DecodedLiteral(1, invalid: true)))
        ]
        for constant in constants {
            let specification = TLASpec(name: "InvalidConstant", variables: [],
                                        constants: [constant], actions: [], invariants: [])
            do {
                _ = try specification.compile()
                Issue.record("Compilation accepted an invalid constant")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "constants.invalid")
            }
        }
        let valid = TLASpec(name: "ValidConstant", variables: [],
                            constants: [Constant("valid", DecodedLiteral(1))], actions: [], invariants: [])
        _ = try valid.compile()
    }

    @Test("concrete functions and pairs preserve typed values and fail closed")
    func concreteTypedValuesFailClosed() throws {
        let function = try #require(Function<PartialFiniteDomain, Int>(formalValue: .function([
            .string("first"): .int(7)
        ])))
        #expect(function[.first] == 7)
        #expect(function[.second] == nil)
        #expect(function.tlaValue == .function([.string("first"): .int(7)]))

        let duplicateDomain = Function<DuplicateFiniteDomain, Int>()
        #expect(duplicateDomain[.first] == 0)
        #expect(duplicateDomain.sourceIssue != nil)
        #expect(Function<DuplicateFiniteDomain, Int>(formalValue: .function([
            .string("first"): .int(1)
        ])) == nil)
        #expect(Function<EmptyFiniteDomain, Int>(formalValue: .function([:])) == nil)
        #expect(Function<PartialFiniteDomain, Int>(formalValue: .function([
            .string("first"): .bool(true)
        ])) == nil)

        let pair = Pair(first: 3, second: true)
        let decoded = try #require(Pair<Int, Bool>(formalValue: .tuple([.int(3), .bool(true)])))
        #expect(decoded.first == 3)
        #expect(decoded.second)
        #expect(pair == decoded)
        #expect(Set([pair, decoded]).count == 1)
        #expect(Pair<Int, Bool>(formalValue: .tuple([.int(3)])) == nil)
        #expect(Pair<Int, Bool>(formalValue: .tuple([.bool(true), .int(3)])) == nil)
    }

    @Test("invalid typed literals and bounded sequences fail during compilation")
    func invalidTypedValuesFailDuringCompilation() throws {
        let invalidExpressions: [(StateExpr, CompilationDiagnostic.Code)] = [
            (
                Function<InvalidLiteralDomain, Int>.literal((.first, 0), (.first, 1)).raw,
                .invalidTypedFunctionLiteral
            ),
            (
                ZeroBasedSequences(of: SetExpr<Int>.literal(1), lengths: -1...1).raw,
                .invalidSequenceLength
            ),
            (
                Function<EmptyFiniteDomain, Int>.literal((.placeholder, Expr<Int>(.value(.int(0))))).raw,
                .invalidFiniteDomain
            ),
            (
                Function<DuplicateFiniteDomain, Int>.literal((.first, 0)).raw,
                .invalidFiniteDomain
            )
        ]

        for (expression, expectedCode) in invalidExpressions {
            let specification = TLASpec(
                name: "InvalidTypedValue",
                variables: [],
                actions: [],
                invariants: [.init(name: "TypeOK", body: expression)]
            )
            do {
                _ = try specification.compile()
                Issue.record("Expected typed source validation to fail")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == expectedCode)
            } catch {
                Issue.record("Expected CompilationDiagnostic, got \(error)")
            }
        }

        let invalidFiniteDomainValue = TLASpec(
            name: "InvalidFiniteDomainValue",
            variables: [NamedVar(
                name: "lookup",
                initial: .function([PartialFiniteDomain.first.tlaValue: .int(0)])
            )],
            actions: [],
            invariants: [.init(
                name: "TypeOK",
                body: Expr<Function<PartialFiniteDomain, Int>>(.variable("lookup"))[.second].raw
            )]
        )
        do {
            _ = try invalidFiniteDomainValue.compile()
            Issue.record("Expected finite-domain value validation to fail")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidFiniteDomainValue)
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }

    @Test("Integer ranges accept typed and literal endpoints and preserve empty ranges")
    func integerRangeEndpoints() throws {
        func range(_ lower: some TypedExpression<Int>, _ upper: some TypedExpression<Int>) -> Expr<Set<Int>> {
            IntRange(lower, through: upper)
        }
        let ranges = [
            IntRange(1, through: 3),
            IntRange(Expr<Int>(1), through: 3),
            IntRange(1, through: Expr<Int>(3)),
            range(Expr<Int>(1), Expr<Int>(3))
        ]
        for expression in ranges {
            #expect(try compiledValue(expression.raw) == .set([.int(1), .int(2), .int(3)]))
            #expect(try compiledValue((expression == Set<Int>([1, 2, 3])).stateExpr) == .bool(true))
        }
        #expect(try compiledValue(range(Expr<Int>(3), Expr<Int>(1)).raw) == .set([]))
    }

    @Test("typed interval, filter, map, and dynamic tuple access evaluate")
    func typedOperatorsEvaluate() throws {
        let values = IntRange(1, through: 4)
        let evenValues = values.filtering { value in value.expr % 2 == 0 }
        let squares: Expr<Set<Int>> = evenValues.mapping { value in value.expr * value.expr }
        let expanded = squares.union(SetExpr<Int>.literal(25))
        let sequence = TupleExpr<Int>.literal(3, 5, 7)

        #expect(try compiledValue(values.raw) == TLAValue.set([.int(1), .int(2), .int(3), .int(4)]))
        #expect(try compiledValue(evenValues.raw) == TLAValue.set([.int(2), .int(4)]))
        #expect(try compiledValue(squares.raw) == TLAValue.set([.int(4), .int(16)]))
        #expect(try compiledValue(expanded.raw) == TLAValue.set([.int(4), .int(16), .int(25)]))
        #expect(try compiledValue(sequence.at(Expr<Int>(.int(2))).raw) == .int(5))
    }

    @Test("source parser preserves typed collection operators")
    func parserPreservesTypedOperators() throws {
        let source = "IntRange(1, through: 4).filtering { value in value.expr % 2 == 0 }.mapping { value in value.expr * value.expr }.union(SetExpr<Int>.literal(25))"
        let syntax = try parseExpression(source)
        let parsed = SpecParser.decodeStateExpr(syntax)

        let values = IntRange(1, through: 4)
        let built = values.filtering { value in value.expr % 2 == 0 }
            .mapping { value in value.expr * value.expr }
            .union(SetExpr<Int>.literal(25))

        guard let parsed else {
            Issue.record("The typed collection expression did not parse")
            return
        }

        let parsedSpecification = canonicalTestSpec(
            variables: [],
            actions: [("evaluate", .guard_(parsed), [])],
            invariants: []
        )
        let builtSpecification = canonicalTestSpec(
            variables: [],
            actions: [("evaluate", .guard_(built.raw), [])],
            invariants: []
        )
        #expect(try parsedSpecification.compile().identity == builtSpecification.compile().identity)
    }

    @Test("typed collection operators execute in a generated machine")
    func generatedMachineUsesTypedCollectionOperators() throws {

        var machine = try TypedCollectionGeneratedModel.Machine.makeMachine()
        let transitionBefore = machine.state
        try machine.send(.keepEvenSquares)

        #expect(transitionBefore.values == [1, 2, 3, 4])
        #expect(machine.state.values == [4, 16])
        #expect(throws: NativeMachineEvaluationError.divisionByZero) { try machine.send(.emptyMembership) }
        #expect(try compiledFixture(TypedCollectionGeneratedModel.self, in: "TypedCollectionOperatorTests.swift").render().tlaBundle.tla.contains("keepEvenSquares"))
    }

    @Test("typed conditional values parse without losing their result type")
    func typedConditionalValueParses() throws {
        let source = "If(true, then: 1, else: 2)"
        let syntax = try parseExpression(source)

        #expect(
            SpecParser.decodeStateExpr(syntax)
                == .ifThenElse(.value(.bool(true)), .value(.int(1)), .value(.int(2)))
        )
    }

    @Test("formal folds evaluate, emit TLC syntax, and survive parser fidelity")
    func foldFunctionIsFormalAndRoundTrips() throws {
        let values = TupleExpr<Int>.literal(1, 2, 3)
        let built = Fold(values, startingWith: 0) { element, accumulated in
            element + accumulated
        }
        let source = "Fold(TupleExpr<Int>.literal(1, 2, 3), startingWith: 0) { element, accumulated in element + accumulated }"
        let syntax = try parseExpression(source)
        let parsed = try #require(SpecParser.decodeStateExpr(syntax))

        #expect(try compiledValue(built.raw) == .int(6))
        #expect(try canonicalTestSpec(
            variables: [], actions: [("fold", .guard_(built.raw), [])], invariants: []
        ).compile().identity == canonicalTestSpec(
            variables: [], actions: [("fold", .guard_(parsed), [])], invariants: []
        ).compile().identity)

        let ordered = StateExpr.foldFunction(
            FormalLambda(
                parameters: ["element", "accumulated"],
                body: .subtract(.variable("element"), .variable("accumulated"))
            ),
            initial: .int(4),
            sequence: .tupleLiteral([.int(1), .int(2), .int(2), .int(3)])
        )
        #expect(try compiledValue(ordered) == .int(2))
    }

    @Test("Sequence membership finds a value at any position and evaluates the argument on an empty sequence")
    func sequenceContainsValue() throws {
        let queue = Expr<[Int]>(.variable("__element"))
        let request = Expr<Int>(.variable("__index"))
        for values in [[], [3, 5, 3]] {
            for sought in [3, 5, 7] {
                let ordinary = values.contains(sought)
                #expect(try compiledValue(queue.contains(request).stateExpr, values: [
                    ("__element", .tuple(values.map(TLAValue.int))), ("__index", .int(sought))
                ]) == .bool(ordinary))
            }
        }
        let invalid = Expr<Int>(.integerDivide(.int(1), .int(0)))
        #expect(throws: EvalError.divisionByZero) {
            try compiledValue(Expr<[Int]>(.tupleLiteral([])).contains(invalid).stateExpr)
        }
        let invalidQueue = Expr<[Int]>(.tuplePrefix(.tupleLiteral([]), .int(1)))
        #expect(throws: EvalError.indexOutOfBounds(1, 0)) {
            try compiledValue(invalidQueue.contains(invalid).stateExpr)
        }
    }

    @Test("Sequence prefixes preserve position and render as SubSeq")
    func sequencePrefixIsPositional() throws {
        let values = TupleExpr<Int>.literal(2, 1, 2)
        let cases: [(Int, [Int])] = [(-2, []), (0, []), (1, [2]), (2, [2, 1]), (3, [2, 1, 2])]
        for (length, expected) in cases {
            let prefix = values.prefix(length: length)
            #expect(try compiledValue(prefix.stateExpr) == .tuple(expected.map(TLAValue.int)))
        }
        #expect(throws: EvalError.indexOutOfBounds(4, 3)) {
            try compiledValue(values.prefix(length: 4).stateExpr)
        }

        let source = "TupleExpr<Int>.literal(2, 1, 2).prefix(length: 2)"
        let parsed = try #require(SpecParser.decodeStateExpr(try parseExpression(source)))
        let built = values.prefix(length: 2).stateExpr
        #expect(parsed == built)
        let rendered = try canonicalTestSpec(
            variables: [], actions: [("prefix", .guard_(.equal(built, .tupleLiteral([.int(2), .int(1)]))), [])],
            invariants: []
        ).compile().productExport().tlaBundle.tla
        #expect(rendered.contains("Init == TRUE"))
        #expect(!rendered.contains("VARIABLES "))
        #expect(rendered.contains("SubSeq(<<2, 1, 2>>, 1, 2)"))
    }

    @Test("Sequence folds process duplicate positions from right to left")
    func generatedMachineFoldsEveryPositionFromTheRight() throws {
        var machine = try FoldGeneratedModel.Machine.makeMachine()
        try machine.send(.fold)
        #expect(machine.state.total == 2)

        let rendered = try compiledFixture(FoldGeneratedModel.self, in: "TypedCollectionOperatorTests.swift").render()
        let formalAction = try #require(rendered.tlaBundle.tla.split(whereSeparator: \.isNewline)
            .first { $0.hasPrefix("fold == ") })
        #expect(formalAction.contains("value |-> (element - accumulated)"))
        #expect(!formalAction.contains("FoldRight("))
        let plusCal = try rendered.plusCalBundle().root.tla
        let use = try #require(plusCal.range(of: "FoldRight(LAMBDA element, accumulated : (element - accumulated), values, 4)"))
        let declaration = try #require(plusCal.range(of: "LOCAL FoldRight("))
        #expect(declaration.lowerBound < use.lowerBound)
        #expect(plusCal.components(separatedBy: "LOCAL FoldRight(").count == 2)
        #expect(rendered.tlaBundle.imports.map(\.name) == ["Folds", "Functions"])

        try machine.send(.sumFunction)
        let before = try machine.formalProjection(of: machine.snapshot)
        do {
            try machine.send(.maskedFailure)
            Issue.record("The ignored accumulator hid a reached fold failure")
            return
        } catch let failure as NativeMachineEvaluationError {
            guard failure == .divisionByZero else { throw failure }
        }
        #expect(try machine.formalProjection(of: machine.snapshot) == before)
        let entry = before.entries.map { "  /\\ \($0.token) = \($0.value)" }
        let isolatedEntry = (["FoldFailureEntry =="] + entry).joined(separator: "\n")
        Attachment.record(Array(isolatedEntry.utf8), named: "FoldFailureEntry.txt")

        let bundle = try compiledFixture(FoldGeneratedModel.self, in: "TypedCollectionOperatorTests.swift").render().tlaBundle
        let isolated = bundle.tla.split(separator: "\n")
        let diagnostics = isolated.filter {
            $0.hasPrefix("__SwiftTLADivisionByZeroFailure") && $0.contains(#"pc = "maskedFailure""#)
        }
        try #require(diagnostics.count == 1)
        let diagnostic = try #require(diagnostics.first)
        #expect(diagnostic.contains("_foldObservation_suffix"))
        #expect(diagnostic.contains("site |-> 1"))
        let action = try #require(isolated.first { $0.hasPrefix("maskedFailure == ") })
        #expect(action.contains("_foldObservation_suffix"))
        for file in bundle.files {
            Attachment.record(Array(file.tla.utf8), named: "\(file.name).tla")
            if let cfg = file.cfg {
                Attachment.record(Array(cfg.utf8), named: "\(file.name).cfg")
            }
        }
    }

    @Test("generated integer-function sums agree with the imported formal operator")
    func generatedMachineSumsFunctionValues() throws {
        var machine = try FoldGeneratedModel.Machine.makeMachine()
        let bundle = try compiledFixture(FoldGeneratedModel.self, in: "TypedCollectionOperatorTests.swift").render().tlaBundle
        #expect(bundle.tla.contains("SumFunctionOnSet("))
        #expect(bundle.imports.map(\.name) == ["Folds", "Functions"])
        try machine.send(.fold)
        try machine.send(.sumFunction)
        #expect(machine.state.functionTotal == 3)
    }


    @Test("bounded sequence domains and terminal predicates parse as formal expressions")
    func boundedSequencesAndFinishedParse() throws {
        let sequenceSource = "Sequences(of: SetExpr<Int>.literal(0, 1), lengths: 0...2)"
        let sequenceSyntax = try parseExpression(sequenceSource)
        let sortedSource = "SortedSequences(of: SetExpr<Int>.literal(0, 1, 2), lengths: 0...2)"
        let sortedSyntax = try parseExpression(sortedSource)
        let terminalSource = "(!Finished()) || i == f.count + 1"
        let terminalSyntax = try parseExpression(terminalSource)

        let sequences = Sequences(of: SetExpr<Int>.literal(0, 1), lengths: 0...2)
        let sortedSequences = SortedSequences(of: SetExpr<Int>.literal(0, 1, 2), lengths: 0...2)
        let parsed = try #require(SpecParser.decodeStateExpr(sequenceSyntax))
        let parsedSorted = try #require(SpecParser.decodeStateExpr(sortedSyntax))

        #expect(try compiledValue(sequences.raw) == .set([
            .tuple([]), .tuple([.int(0)]), .tuple([.int(1)]),
            .tuple([.int(0), .int(0)]), .tuple([.int(0), .int(1)]),
            .tuple([.int(1), .int(0)]), .tuple([.int(1), .int(1)])
        ]))
        #expect(parsed == sequences.raw)
        #expect(parsedSorted == sortedSequences.raw)
        #expect(try compiledValue(sortedSequences.raw) == .set([
            .tuple([]),
            .tuple([.int(0)]), .tuple([.int(1)]), .tuple([.int(2)]),
            .tuple([.int(0), .int(0)]), .tuple([.int(0), .int(1)]), .tuple([.int(0), .int(2)]),
            .tuple([.int(1), .int(1)]), .tuple([.int(1), .int(2)]), .tuple([.int(2), .int(2)])
        ]))
        #expect(SpecParser.decodeStateExpr(terminalSyntax) != nil)
    }

    @Test("zero-based sequence domains and indexed updates survive both paths")
    func zeroBasedSequencesSurviveThePipeline() throws {
        let source = "ZeroBasedSequences(of: SetExpr<Int>.literal(0, 1), lengths: 0...2)"
        let syntax = try parseExpression(source)
        let parsed = try #require(SpecParser.decodeStateExpr(syntax))
        let sequences = ZeroBasedSequences(of: SetExpr<Int>.literal(0, 1), lengths: 0...2)

        #expect(parsed == sequences.raw)
        #expect(try compiledValue(sequences.raw) == .set([
            .function([:]),
            .function([.int(0): .int(0)]),
            .function([.int(0): .int(1)]),
            .function([.int(0): .int(0), .int(1): .int(0)]),
            .function([.int(0): .int(0), .int(1): .int(1)]),
            .function([.int(0): .int(1), .int(1): .int(0)]),
            .function([.int(0): .int(1), .int(1): .int(1)])
        ]))

        let empty = ZeroBasedSequence<Int>.literal()
        #expect(try compiledValue(empty.raw) == .function([:]))
        let emptySpec = TLASpec("EmptyZeroBasedSequence") {
            let sequence = Var<ZeroBasedSequence<Int>>("sequence")
            Variable(sequence, empty)
        }
        #expect(try emptySpec.compile().productExport().tlaBundle.tla.contains("[__tla_fn_0 \\in {} |-> TRUE]"))

        let input = try ZeroBasedSequence<Int>(_validatingOffsets: [0: 0])
        let table = try ZeroBasedSequence<Int>(_validatingOffsets: [0: -1, 1: -1, 2: -1])
        var machine = try ZeroBasedSequenceGeneratedModel.Machine.makeMachine(
            .init(input: input, table: table)
        )
        try machine.send(.writeFirst)
        let tableValue = try #require(machine.state.table.element(at: 0))
        let inputValue = try #require(machine.state.input.element(at: 0))
        #expect(tableValue == inputValue)
        #expect(try compiledFixture(ZeroBasedSequenceGeneratedModel.self, in: "TypedCollectionOperatorTests.swift").render().tlaBundle.tla.contains("0.."))
    }

    @Test("configured Swift-set subsets preserve type and exclude the empty set")
    func configuredSwiftSetSubsetsPreserveType() throws {
        let scenarios = try NonEmptySubsetSelectionModel.Machine.validationScenarios()
        #expect(scenarios.count == 2)
        let expected: [Set<Set<Int>>] = [
            [Set([1]), Set([2]), Set([1, 2])],
            [Set([1]), Set([2]), Set([3]), Set([1, 2]), Set([1, 3]), Set([2, 3]), Set([1, 2, 3])]
        ]
        let rendered = try scenarios.map { try compiledFixture(NonEmptySubsetSelectionModel.self, in: "../../Sources/UpstreamParity/ValidationModels/NonEmptySubsetSelection.swift").render(validation: $0) }
        #expect(rendered[0].tlaBundle.tla == rendered[1].tlaBundle.tla)
        #expect(rendered[0].tlaBundle.cfg.contains("CONSTANT members = {1, 2}"))
        #expect(rendered[1].tlaBundle.cfg.contains("CONSTANT members = {1, 2, 3}"))
        for (scenario, values) in zip(scenarios, expected) {
            let initial = try scenario.initialMachines()
            let selected: Set<Set<Int>> = Set(initial.map(\.state.selectedKeys))
            #expect(selected == values)
        }
        #expect(rendered[0].tlaBundle.tla.contains("SUBSET"))
    }

    @Test("typed bounded quantifiers parse, evaluate, and generate")
    func typedQuantifiersSurviveThePipeline() throws {
        let hasEven = Exists(in: IntRange(1, through: 4)) { value in
            value.expr % 2 == 0
        }
        let everyPositive = ForAll(in: IntRange(1, through: 4)) { value in
            value.expr > 0
        }
        #expect(try compiledValue(hasEven.raw) == .bool(true))
        #expect(try compiledValue(everyPositive.raw) == .bool(true))

        for (values, expected) in [([], true), ([4, 4], true), ([4, 4, -2], false)] {
            let everyPositive = values.expr.allSatisfy { element in element.expr > 0 }
            #expect(try compiledValue(everyPositive.raw) == .bool(expected))
        }

        let nativeCount = [1, 0, -1, 1].count(where: { $0 == 1 })
        #expect(nativeCount == 2)

        var machine = try TypedQuantifierGeneratedModel.Machine.makeMachine()
        try machine.send(.findEven)
        #expect(machine.state.result)
        try machine.send(.allPositive)
        #expect(machine.state.result)
        try machine.send(.emptyAll)
        #expect(machine.state.result)
        try machine.send(.emptyAny)
        #expect(!machine.state.result)
        try machine.send(.updateMembers)
        #expect(machine.state.result)
        try machine.send(.falseBeforeError)
        #expect(!machine.state.result)
        let beforeFailure = machine.state
        #expect(throws: NativeMachineEvaluationError.divisionByZero) { try machine.send(.firstError) }
        #expect(machine.state == beforeFailure)
        #expect(try compiledFixture(TypedQuantifierGeneratedModel.self, in: "TypedCollectionOperatorTests.swift").render().tlaBundle.tla.contains("\\E"))
    }
}


private enum StringEncodedMember: String, TLAValueType {
    case first
    static var defaultValue: Self { .first }
}

private enum ModelValueEncodedMember: String, TLAValueType {
    case first
    static var defaultValue: Self { .first }
    var tlaValue: TLAValue { .constant(rawValue) }
}

extension TypedCollectionOperatorTests {
    @Test("raw enum decoding preserves its declared formal encoding")
    func enumDecodingPreservesEncoding() {
        #expect(StringEncodedMember(formalValue: .string("first")) == .first)
        #expect(StringEncodedMember(formalValue: .constant("first")) == nil)
        #expect(ModelValueEncodedMember(formalValue: .constant("first")) == .first)
        #expect(ModelValueEncodedMember(formalValue: .string("first")) == nil)
        #expect(ModelValueEncodedMember(formalValue: .constant("missing")) == nil)
        #expect(ModelValueEncodedMember(formalValue: .int(1)) == nil)
    }
}
