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

    /// H8 holds a link and an owned member, a holder the composer does not take yet (`notComposable`, as the T_OC
    /// shapes). When it does, it must find TLC's 10 states.
    @Test func composerFindsTLCsStates() throws {
        let inputs = [false, true].map { H8.Machine.Action.go(f: $0) }
        withKnownIssue("The composer does not compose a holder of links and owned members yet") {
            let graph = try ComposedCase("H8") { (H8(), inputs) }.graph().get()
            #expect(graph.states.count == 10, "composer: \(graph.states.count) states, TLC 10")
        }
    }

    /// A delivered step reserves the gate's count on its receiver's links too, so `#check` refuses no message TLC accepts.
    @Test func deliveredStepFindsTLCsStates() throws {
        let graph = try CompiledShape(D8_Top.Machine.self, "D8_Top").graph(nil)
        #expect(graph.states.count == 22, "#check: \(graph.states.count) states, TLC 22")
    }
}
