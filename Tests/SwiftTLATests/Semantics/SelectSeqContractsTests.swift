@testable import SwiftTLACompiler
@testable import SwiftTLA
import Testing

@Suite(.serialized)
struct SelectSeqContractsTests {
    /// The members of `<<3, 2, 2, 1>>` that are at least 2, in order.
    private let selectedAtLeastTwo = StateExpr.sequenceSelect(
        .tupleLiteral([.int(3), .int(2), .int(2), .int(1)]), "item", .greaterOrEqual(.variable("item"), .int(2)))

    @Test("typed selection preserves empty order and duplicate occurrences")
    func typedSelectionPreservesSequenceOccurrences() throws {
        let empty = StateExpr.sequenceSelect(.tupleLiteral([]), "item", .equal(.variable("item"), .int(1)))

        #expect(try compiledValue(empty) == .tuple([]))
        #expect(try compiledValue(selectedAtLeastTwo) == .tuple([.int(3), .int(2), .int(2)]))
    }

    @Test("selection binding shadows outer names and avoids substitution capture")
    func selectionBindingIsStructural() throws {
        let shadowed = StateExpr.letValue(
            "item",
            .int(9),
            .sequenceSelect(
                .tupleLiteral([.int(1), .int(2)]),
                "item",
                .equal(.variable("item"), .int(2))
            )
        )
        let substituted = StateExpr.substituteVariable(
            "target",
            with: .variable("item"),
            in: .sequenceSelect(
                .tupleLiteral([.int(1)]),
                "item",
                .equal(.variable("target"), .variable("item"))
            )
        )

        #expect(shadowed.freeVariableNames.isEmpty)
        #expect(try compiledValue(shadowed) == .tuple([.int(2)]))
        guard case .sequenceSelect(_, let binder, .equal(.variable(let target), .variable(let item))) = substituted else {
            Issue.record("Expected a structurally renamed sequence selection")
            return
        }
        #expect(binder == "item_1")
        #expect(target == "item")
        #expect(item == "item_1")
    }

    @Test("selection rejects a non-sequence and renders direct standard syntax")
    func selectionRejectsInvalidShapesAndRendersDirectly() throws {
        let invalid = StateExpr.sequenceSelect(.int(1), "item", .bool(true))

        do {
            _ = try compiledValue(invalid)
            Issue.record("Expected a non-sequence selection to fail")
        } catch let error as EvalError {
            #expect(error == .expected(.sequence, actual: [.integer(1)]))
        }

        let turn = try CheckedTurn(source: """
            @TLAModel struct SelectSeqContracts {
                private(set) var result = [3, 2, 2, 1].filter { item in item >= 2 }
            }
            """, declaration: "SelectSeqContracts")
        #expect(try turn.definition("Init") == "result = SelectSeq(<<3, 2, 2, 1>>, LAMBDA item : item >= 2)")
    }
}
