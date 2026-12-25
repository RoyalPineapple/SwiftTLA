import Foundation
@testable import SwiftTLA
import Testing

/// Removing an owned copy that its holder gave a link (soundness review of copies holding members, F3). The composer
/// over the generated conformance, with every step in place, gives TLC's graph of the export (held in
/// Tests/Fixtures/LinkedCopies, recorded by GateTests' LinkedCopiesTLCTests).
@Suite("Removing an owned copy that holds a link gives TLC's graph")
struct OwnedRemovalTests {
    static let shapes: [OwnedShape] = [
        .init(T_OC_CloseNNS._SwiftTLASystem.self, "T_OC_CloseNNS", { T_OC_CloseNNS() }, copies: ["ms": 2], inPlace: true,
              golden: "LinkedCopies"),
        .init(T_OC_ClosePNA._SwiftTLASystem.self, "T_OC_ClosePNA", { T_OC_ClosePNA() }, copies: ["ms": 2], inPlace: true,
              golden: "LinkedCopies"),
    ]

    @Test(arguments: shapes)
    func composedGraphIsTLCs(_ shape: OwnedShape) throws {
        let (found, fallbacks) = try _OwnedHoldingFallbacks.count { try shape.graph() }
        #expect(fallbacks == 0, "\(shape.name) took \(fallbacks) steps on the system machine")
        let expected = try #require(try shape.held().map(ShapeGraph.init(held:)), "no TLC graph for \(shape.name)")
        #expect(found.isIsomorphic(to: expected), """
            \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; \
            TLC \(expected.states.count) states, \(expected.edgeCount) edges
            """)
    }
}
