@testable import SwiftTLA
import Testing

/// The comparison that holds the composer to TLC sees a wrong step name and a delivery to the wrong copy, which the
/// unlabelled, id-free comparison (`ShapeGraph.isIsomorphic`) lets through.
@Suite("The strict shape comparison sees a wrong label and a wrong copy")
struct StrictShapeComparisonTests {
    static func linkedCopies() throws -> (composed: ComposedGraph, held: Set<String>) {
        let shape = try #require(composedShapes.first { $0.name == "T_LC_NNN" })
        return (try shape.explored().get(), try #require(try ShapeFiles.golden("T_LC_NNN")))
    }

    @Test func theComposersGraphOfLinkedCopiesMatches() throws {
        let (composed, held) = try Self.linkedCopies()
        let expected = try StrictShapeGraph(held: held, detail: .contents)
        #expect(composed.strict(.contents).mismatch(with: expected) == nil)
        #expect(composed.observed.isIsomorphic(to: try ShapeGraph(held: held)))
    }

    /// One edge named for another step: the same states and edges, so only the labels can tell.
    @Test func aWrongLabelIsSeen() throws {
        let (composed, held) = try Self.linkedCopies()
        var graph = composed.strict(.contents)
        let edge = try #require(graph.edges.first { $0.label == "ms_receive" })
        graph.edges.remove(edge)
        graph.edges.insert(.init(from: edge.from, label: "memberSaid", to: edge.to))
        let expected = try StrictShapeGraph(held: held, detail: .contents)
        #expect(graph.mismatch(with: expected) != nil)
        // The loose comparison has no labels: the same mutation leaves it matching.
        #expect(composed.observed.isIsomorphic(to: try ShapeGraph(held: held)))
    }

    /// A delivery to the wrong copy: after one `ms_receive`, the other copy has rung and holds the answer, while the
    /// first still holds the ring. Dropping the ids, the state reads the same.
    @Test func aDeliveryToTheWrongCopyIsSeen() throws {
        let (composed, held) = try Self.linkedCopies()
        let graph = composed.strict(.contents)
        let ids = graph.ids.sorted()
        try #require(ids.count == 2)
        let swap = [ids[0]: ids[1], ids[1]: ids[0]]
        // A target of a delivery where only one copy has rung: give its record and mailboxes to the other copy.
        let edge = try #require(graph.edges.first { edge in
            edge.label == "ms_receive" && graph.states[edge.to].filter { $0.hasPrefix("rung[") && $0.hasSuffix("=TRUE") }.count == 1
        })
        let moved = graph.states[edge.to].map { entry in
            entry.hasPrefix("heard") ? entry : StrictShapeGraph(states: [[entry]], starts: [], edges: [], ids: graph.ids)
                .renamed(swap).states[0][0]
        }.sorted()
        var mutant = graph
        mutant.states[edge.to] = moved
        #expect(mutant.states[edge.to] != graph.states[edge.to], "the mutation changed nothing")
        let expected = try StrictShapeGraph(held: held, detail: .contents)
        #expect(mutant.mismatch(with: expected) != nil)
        #expect(mutant.renamed(swap).mismatch(with: expected) != nil, "a renaming of ids hides the wrong copy")
        // Without the ids, as the loose comparison reads a state, the mutant's state is the original's.
        func withoutIDs(_ state: [String]) -> [String] {
            state.map { entry in
                var text = entry
                if let open = text.firstIndex(of: "["), let close = text.firstIndex(of: "]"), open < close,
                   text[..<open].allSatisfy({ $0.isLetter || $0 == "_" }) {
                    text.removeSubrange(open...close)
                }
                return text
            }.sorted()
        }
        #expect(withoutIDs(moved) == withoutIDs(graph.states[edge.to]))
    }
}
