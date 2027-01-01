@testable import SwiftTLA
import Testing

/// A step reserves room for what its owned members' handlers send, output case by output case, so `#check` finds the
/// states of TLC's graph of H8's export (soundness/room-count-pins-741/): `go` reserves one slot, not one for each output.
@Suite("A step reserves room for the sends of its owned members' handlers")
struct RoomForHandlerSendsTests {
    /// The two alternative destinations resolve to one FIFO. The following
    /// unconditional send makes the bound two, neither one nor three.
    @Test func carriedHandlerNeedsExactlyTwoPhysicalSlots() throws {
        typealias Subject = _CheckedSubject<H8_Aliased>
        let drain = 1, receive = 2, heard = 3, emit = 4
        func take(_ state: Subject, _ site: Int) throws -> Subject {
            let steps = try state.siteBindings(site)
            guard steps.count == 1, let step = steps.first else {
                throw Unfinished(description: "Expected one binding at site \(site), found \(steps.count)")
            }
            return step.member
        }
        let start = try Subject(configuredWith: .init())
        let sent = try #require(try start.successors().first).machine
        let pending = try take(take(sent, receive), emit)
        #expect(pending.snapshot.physicalQueues[0].count == 2)
        #expect(try pending.siteBindings(heard).isEmpty)
        let first = try take(take(pending, drain), heard)
        #expect(first.snapshot.physicalQueues[0].count == 3)
        let blocked = try take(first, drain)
        #expect(try blocked.siteBindings(heard).isEmpty)
        let second = try take(take(blocked, drain), heard)
        #expect(second.snapshot.physicalQueues[0].count == 3)
        let settled = try take(take(take(second, drain), drain), drain)
        #expect(try settled.successors().isEmpty)
    }

    @Test func checkFindsTLCsStates() throws {
        let graph = try CompiledShape(_CheckedSubject<H8>.self, "H8").graph(nil)
        #expect(graph.states.count == 12, "#check: \(graph.states.count) states, TLC 12")
    }

    /// A delivered step reserves the gate's count on its receiver's links too, so `#check` refuses no message TLC accepts.
    @Test func deliveredStepFindsTLCsStates() throws {
        let graph = try CompiledShape(_CheckedSubject<D8_Top>.self, "D8_Top").graph(nil)
        #expect(graph.states.count == 24, "#check: \(graph.states.count) states, TLC 24")
    }

    /// The check finds every claim of D8 held, as TLC does: a delivered `go` is taken, whatever its handler sends.
    @Test func deliveredStepIsNeverRefused() throws {
        // D8 stops after two kicks, which TLC's configuration does not call a deadlock either.
        let claims = ModelChecks(properties: Set(_CheckedSubject<D8_Top>.Property.allCases), checkDeadlock: false)
        let result = try ReachabilityGraph.check(initialMachines: _CheckedSubject<D8_Top>.initialMachines(), maximumStates: 1_000,
                                                 checking: claims)
        if case .counterexample(let witness) = result { Issue.record("#check: \(witness.violations), TLC: no error") }
    }

    /// A step named with backticks finds its count: start, `repeat` with a ping waiting, the ping taken.
    @Test func backtickedStepFindsItsCount() throws {
        let graph = try CompiledShape(_CheckedSubject<H8_Repeat>.self, "H8_Repeat").graph(nil)
        #expect(graph.states.count == 3, "#check: \(graph.states.count) states")
    }

    /// The call says `a` and `c`, and the handler sends for neither, so it needs no room on a link that holds one.
    @Test func aCallWhoseOutputsSendNothingNeedsNoRoom() throws {
        let start = try _CheckedSubject<QuietHandler>(configuredWith: .init())
        #expect(try start.isEnabled(.quiet))
        let steps = try start.successors()
        try #require(steps.count == 1)
        #expect(try steps[0].machine._systemModel().worker.count == 1)
    }

    /// The first turn sends one ping. The quiet turn sends none, so it runs at once, beside the ping's delivery.
    @Test func memberCallingTurnWaitsOnlyForWhatItSends() throws {
        let start = try #require(try _CheckedSubject<HandlerTurnReservation>.initialMachines().first)
        let full = try #require(try start.successors().first).machine
        #expect(try full._systemModel().worker.count == 1)
        let moves = try full.successors()
        #expect(moves.count == 2)
        let counts = try moves.map { try $0.machine._systemModel().worker.count }.sorted()
        #expect(counts == [1, 2])
    }
}
