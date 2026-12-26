@testable import SwiftTLA
import Testing

/// The composer's graph of each linked shape is TLC's graph of the shape's export: the same start, the same states and
/// the same edges with the same step names, each state compared value for value in the export's layout.
@Suite("The composer of linked models explores TLC's graph of each linked shape")
struct LinkedCompositionGraphTests {
    /// Every T_L1, WL_L1, WO_L1 and AW shape: each top with each of the fifteen members. The list in
    /// Tests/CompositionShapeTests/shapes.json gives the AW shapes but AW_NNN and AW_PNN the gap
    /// `awaitedActionOfModelWithMembers`, and the shapes with P_O members `ownProcessBesideOwnedMember` (the macro's
    /// gaps, not the composer's); TLC's graphs of their exports are here all the same.
    static let shapes = ["T_L1", "WL_L1", "WO_L1", "AW"].flatMap { top in
        LinkedShapes.variants.keys.sorted().map { "\(top)_\($0)" }
    }

    @Test(arguments: shapes)
    func graphIsTLCs(_ name: String) throws {
        let composition = LinkedShapes.composition(name)
        let explored = try composition.explore()
        let found = HeldGraph(composition, explored)
        let expected = try HeldGraph(golden: name)
        print("\(name): composer \(found.states.count) states, \(found.edges.count) edges; " +
              "TLC \(expected.states.count) states, \(expected.edges.count) edges")
        #expect(found.starts == expected.starts, "\(name): starts differ")
        #expect(found.states.subtracting(expected.states).isEmpty,
                "\(name) only composer: \(found.states.subtracting(expected.states).map { TLAValue.record($0) })")
        #expect(expected.states.subtracting(found.states).isEmpty,
                "\(name) only TLC: \(expected.states.subtracting(found.states).map { TLAValue.record($0) })")
        #expect(found.edges.subtracting(expected.edges).isEmpty,
                "\(name) edges only composer: \(found.edges.subtracting(expected.edges))")
        #expect(expected.edges.subtracting(found.edges).isEmpty,
                "\(name) edges only TLC: \(expected.edges.subtracting(found.edges))")
        // Every shape here settles: no refusal, no overfill, and no message left where nothing can run.
        #expect(explored.unaccepted.isEmpty && explored.overfilled.isEmpty && explored.stuck.isEmpty)
    }

    /// The linked-copies shapes with a TLC graph: each copy is a linked member of its own, from the step that inserts it.
    /// T_LC_Reopen also removes a copy and inserts it again in one step: the copy starts fresh, its mailboxes empty.
    @Test(arguments: ["T_LC_NNN", "WO_LC_NNN", "WL_LC_NNN", "T_LC_Reopen"])
    func copiesGraphIsTLCs(_ name: String) throws {
        let composition = LinkedShapes.copiesComposition(name)
        let explored = try composition.explore()
        let found = HeldGraph(composition, explored)
        let expected = try HeldGraph(golden: name, in: name == "T_LC_Reopen" ? "LinkedCopies" : "CompositionShapes")
        print("\(name): composer \(found.states.count) states, \(found.edges.count) edges; " +
              "TLC \(expected.states.count) states, \(expected.edges.count) edges")
        #expect(found.starts == expected.starts, "\(name): starts differ")
        #expect(found.states.subtracting(expected.states).isEmpty,
                "\(name) only composer: \(found.states.subtracting(expected.states).map { TLAValue.record($0) })")
        #expect(expected.states.subtracting(found.states).isEmpty,
                "\(name) only TLC: \(expected.states.subtracting(found.states).map { TLAValue.record($0) })")
        #expect(found.edges == expected.edges, "\(name): edges differ")
        #expect(explored.unaccepted.isEmpty && explored.overfilled.isEmpty && explored.stuck.isEmpty)
    }
}
