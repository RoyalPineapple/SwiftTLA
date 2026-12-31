@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
@testable import SwiftTLA
@testable import UpstreamParity
import SwiftTLAMacros
import SwiftTLAExport
import SwiftParser
import SwiftSyntax
import ModelRunSupport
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

@Suite(.serialized) struct TypedCollectionOperatorTests {
    private func export(_ declaration: String) throws -> String {
        let source = try String(contentsOf: testSourceFile("TypedCollectionOperatorFixtures.swift"), encoding: .utf8)
        return try checkedModel(source: source, declaration: declaration).exported().tla
    }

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

    @Test("Native collection access uses contextual enum keys and values")
    func contextualCollectionAccessExecutesNatively() throws {
        var machine = try ContextualCollectionModel(configuredWith: .init())
        try machine.send(.update)
        #expect(machine.table[.first] == .second)
        #expect(machine.table[.second] == .first)
        try machine.send(.read)
        #expect(machine.selected == .second)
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

    @Test("typed collection operators execute in a generated machine")
    func generatedMachineUsesTypedCollectionOperators() throws {
        var machine = try TypedCollectionGeneratedModel(configuredWith: .init())
        let transitionBefore = machine
        try machine.send(.keepEvenSquares)

        #expect(transitionBefore.values == [1, 2, 3, 4])
        #expect(machine.values == [4, 16])
        #expect(try export("TypedCollectionGeneratedModel").contains("keepEvenSquares"))
    }

    @Test("Sequence folds process duplicate positions from right to left")
    func generatedMachineFoldsEveryPositionFromTheRight() throws {
        var machine = try FoldGeneratedModel(configuredWith: .init())
        try machine.send(.fold)
        #expect(machine.total == 2)

        let rendered = try export("FoldGeneratedModel")
        #expect(rendered.contains("total' = SwiftSequenceFold0(values, 4)"))
        #expect(rendered.contains("LET accumulated == SwiftSequenceFold0(SubSeq(items, 2, Len(items)), seed) IN element - accumulated"))
        #expect(!rendered.contains("FoldRight("))
    }

    @Test("configured Swift-set subsets preserve type and exclude the empty set")
    func configuredSwiftSetSubsetsPreserveType() throws {
        let scenarios = try NonEmptySubsetSelectionModel.scenarios()
        #expect(scenarios.count == 2)
        let expected: [Set<Set<Int>>] = [
            [Set([1]), Set([2]), Set([1, 2])],
            [Set([1]), Set([2]), Set([3]), Set([1, 2]), Set([1, 3]), Set([2, 3]), Set([1, 2, 3])]
        ]
        let rendered = try scenarios.map { try checkedScenario($0, in: "../../Sources/UpstreamParity/ValidationModels/NonEmptySubsetSelection.swift") }
        #expect(rendered[0].tlaBundle.tla == rendered[1].tlaBundle.tla)
        #expect(rendered[0].tlaBundle.cfg.contains("CONSTANT members = {1, 2}"))
        #expect(rendered[1].tlaBundle.cfg.contains("CONSTANT members = {1, 2, 3}"))
        for (scenario, values) in zip(scenarios, expected) {
            let initial = try scenario.initialMachines()
            let selected: Set<Set<Int>> = Set(initial.map(\.selectedKeys))
            #expect(selected == values)
        }
        #expect(rendered[0].tlaBundle.tla.contains("SUBSET"))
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

// A division by zero in the author's method stops the program, as it does in the app.
#if os(macOS) || os(Linux)
extension TypedCollectionOperatorTests {
    @Test("a membership test, a quantifier or a fold that divides by zero stops the process")
    func divisionByZeroStops() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try TypedCollectionGeneratedModel(configuredWith: .init())
            try atTrap { try machine.send(.emptyMembership) }
        })
        expectTrap(.remainder, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try TypedQuantifierGeneratedModel(configuredWith: .init())
            try atTrap { try machine.send(.firstError) }
        })
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try FoldGeneratedModel(configuredWith: .init())
            try atTrap { try machine.send(.maskedFailure) }
        })
    }
}
#endif
