@testable import SwiftTLA
import Testing

/// A step reserves room for what its owned members' handlers send, on `#check`'s search and the composer alike: both
/// find the 10 states of TLC's graph of H8's export (soundness/review-710/H8-main.md), not 11.
@Suite("A step reserves room for the sends of its owned members' handlers")
struct RoomForHandlerSendsTests {
    @Test func checkFindsTLCsStates() throws {
        let graph = try CompiledShape(H8.Subject.self, "H8").graph(nil)
        #expect(graph.states.count == 10, "#check: \(graph.states.count) states, TLC 10")
    }

    /// H8 holds a link and an owned member, a holder the composer does not take yet (`notComposable`, as the T_OC
    /// shapes). When it does, it must find TLC's 10 states.
    @Test func composerFindsTLCsStates() throws {
        let inputs = [false, true].map { H8.Subject.Action.go(f: $0) }
        try withKnownIssue("The composer does not compose a holder of links and owned members yet") {
            let graph = try ComposedCase("H8") { (H8(), inputs) }.graph().get()
            #expect(graph.states.count == 10, "composer: \(graph.states.count) states, TLC 10")
        } matching: { issue in
            (issue.error as? ComposerGap) == .notComposable
        }
    }

    /// A delivered step reserves the gate's count on its receiver's links too, so `#check` refuses no message TLC accepts.
    @Test func deliveredStepFindsTLCsStates() throws {
        let graph = try CompiledShape(D8_Top.Subject.self, "D8_Top").graph(nil)
        #expect(graph.states.count == 22, "#check: \(graph.states.count) states, TLC 22")
    }

    /// The check finds every claim of D8 held, as TLC does: a delivered `go` is taken, whatever its handler sends.
    @Test func deliveredStepIsNeverRefused() throws {
        // D8 stops after two kicks, which TLC's configuration does not call a deadlock either.
        let claims = ModelChecks(properties: Set(D8_Top.Subject.Property.allCases), checkDeadlock: false)
        let result = try ReachabilityGraph.check(initialMachines: D8_Top.Subject.initialMachines(), maximumStates: 1_000,
                                                 checking: claims)
        if case .counterexample(let witness) = result { Issue.record("#check: \(witness.violations), TLC: no error") }
    }

    /// A step named with backticks finds its count: start, `repeat` with a ping waiting, the ping taken.
    @Test func backtickedStepFindsItsCount() throws {
        let graph = try CompiledShape(H8_Repeat.Subject.self, "H8_Repeat").graph(nil)
        #expect(graph.states.count == 3, "#check: \(graph.states.count) states")
    }

    @Test func anEmptyWireCannotAdmitAnOversizedReservation() throws {
        let start = try UndersizedHandler.Subject.makeMachine()
        #expect(try !start.isEnabled(.quiet))
        #expect(try start.successors().isEmpty)
        #expect(try start._systemModel().worker.count == 0)
    }

    /// The quiet turn needs two slots. Only draining the first ping can free both.
    @Test func memberCallingTurnWaitsForRoom() throws {
        let start = try #require(try HandlerTurnReservation.Subject.initialMachines().first)
        let full = try #require(try start.successors().first).machine
        #expect(try full._systemModel().worker.count == 1)
        let moves = try full.successors()
        try #require(moves.count == 1)
        let drained = moves[0].machine
        #expect(try drained._systemModel().worker.count == 1)
        let next = try drained.successors()
        try #require(next.count == 1)
        #expect(try next[0].machine._systemModel().worker.count == 2)
        #expect(try next[0].machine.successors().isEmpty)
    }
}
