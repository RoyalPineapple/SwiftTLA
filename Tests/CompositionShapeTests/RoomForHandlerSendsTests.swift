@testable import SwiftTLA
import Testing

/// A step reserves room for what its owned members' handlers send, on `#check`'s search and the composer alike: both
/// find the 10 states of TLC's graph of H8's export (soundness/review-710/H8-main.md), not 11.
@Suite("A step reserves room for the sends of its owned members' handlers")
struct RoomForHandlerSendsTests {
    @Test func checkFindsTLCsStates() throws {
        let graph = try CompiledShape(H8.Machine.self, "H8").graph(nil)
        #expect(graph.states.count == 10, "#check: \(graph.states.count) states, TLC 10")
    }

    @Test func composerFindsTLCsStates() throws {
        let inputs = [false, true].map { H8.Machine.Action.go(f: $0) }
        let graph = try ComposedCase("H8") { (H8(), inputs) }.graph().get()
        #expect(graph.states.count == 10, "composer: \(graph.states.count) states, TLC 10")
    }
}
