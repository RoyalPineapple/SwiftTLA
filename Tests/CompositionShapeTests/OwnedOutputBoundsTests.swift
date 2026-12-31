@testable import SwiftTLA
import Testing

struct OwnedOutputBoundsTests {
    @Test("An owned copy must wait for the real shared inbox of its enclosing holder")
    func nestedRoomBeforeAddingCopy() throws {
        typealias Machine = _CheckedSubject<WO_OC_NNS>
        let ids = MemberID<M_NNS>.pool(2)
        var machine = try #require(Machine.initialMachines(copies: ["p.ms": 2]).first)
        try machine.step(.add(id: ids[1]))
        let waiting = machine.snapshot
        #expect(try !machine.isEnabled(.add(id: ids[0])))
        var offered = 0
        try machine.visitLive(.add(id: ids[0]), inputOnly: true) { _ in offered += 1; return true }
        #expect(offered == 0)
        #expect(machine.snapshot == waiting)
        #expect(throws: ModelCompositionError.invalidInboxPath([0, 100])) {
            _ = try machine.admits(demand: LinkSlots([], nested: [.init([0, 100], 1)]),
                                   on: machine.wires, from: waiting.models)
        }
        try machine.step(._inside_p(.deliver_self__send_svc))
        try machine.step(.add(id: ids[0]))
        let result = try machine._systemModelForStep()
        #expect(result.sentIDs == Set(ids))
        #expect(result.p.heard == Set(ids))
    }

    @Test func aCopiedHoldersOwnTurnKeepsItsPhysicalOutputBound() throws {
        let ids = MemberID<M_PON>.pool(2)
        var panel = P_WL_OC_PON()
        for id in ids {
            let added = panel._apply(.add(id: id))
            try #require(added)
        }
        let turns = panel._turnList
        try #require(turns.count == 2)
        #expect(turns.map(\.copy) == [1, 2])
        for turn in turns {
            // M_PON owns Bell, but finish belongs to M_PON's own part.
            let site = try #require(turn.inner.first)
            #expect(site.box == 0 && site.inner.isEmpty)
            #expect(P_WL_OC_PON._sends(turn) == LinkSlots([1]))
        }
        // Removing the holder's own box is an unsupported site. An ordinal match
        // alone cannot establish its bound, even for the first copy.
        let first = turns[0]
        let short = _OwnedTurn(number: first.number, box: first.box, turn: first.turn, copy: first.copy)
        let incomplete = P_WL_OC_PON._sends(short)
        #expect(incomplete[0] == LinkSlots.uncountable)
        let system = try _CheckedSubject<H8>(configuredWith: .init())
        #expect(try system.admits(demand: .none, on: system.wires, from: system.snapshot.models))
        #expect(throws: ModelCompositionError.exceededQueueBound) {
            _ = try system.admits(demand: incomplete, on: system.wires, from: system.snapshot.models)
        }
        let answered = panel._take(turns[1])
        #expect(answered)
        #expect(panel.heard == [ids[1]])
        #expect(panel._said.count == 1)
    }

    @Test func aMixedMembersFinishReservesOnlyItsHoldersOutput() throws {
        var machine = try _CheckedSubject<T_O1_POS>(configuredWith: .init())
        try machine.step(.ring)
        let queues = machine.snapshot.queues
        try #require(queues.flatMap(\.pending).count == 1)
        var top = try machine._systemModelForStep()
        var turns: [T_O1_POS._Turn] = []
        top._turns { turns.append($0) }
        let finish = try #require(turns.first { T_O1_POS._linkedName($0) == "m_finish" })
        #expect(T_O1_POS._ownedAction(finish) == ._inside_m(._inside_self(.finish)))
        let missingChild = _OwnedTurn(number: finish.number, box: finish.box, turn: finish.turn)
        #expect(T_O1_POS._sends(missingChild)[0] == LinkSlots.uncountable)
        #expect(T_O1_POS._ownedAction(missingChild) == nil)
        let declined = top._take(missingChild)
        #expect(!declined && !top.heard && top._said.isEmpty)
        // Releasing the owned member sends one message through its handler.
        // The ping already in the service door needs no more space.
        #expect(T_O1_POS._sends(finish) == LinkSlots([1, 0]))
        let completed = try #require(try machine.steps().first { $0.action == ._inside_m(._inside_self(.finish)) })
        #expect(try completed.successor._systemModelForStep().heard)
        #expect(completed.outputs.map(\.baseName) == ["heard"])
        #expect(completed.successor.snapshot.queues == queues)
    }

    @Test func aSuppliedLinkAloneStillHasAnOwnerTurn() throws {
        var machine = try _CheckedSubject<T_O1_PNS>(configuredWith: .init())
        try machine.step(.ring)
        let root = try machine._systemModelForStep()
        let finish = try #require(root._turnList.first)
        #expect(T_O1_PNS._ownedAction(finish) == ._inside_m(._inside_self(.finish)))
        #expect(T_O1_PNS._sends(finish) == LinkSlots([1, 0]))
        let bare = _OwnedTurn(number: finish.number, box: finish.box, turn: finish.turn)
        #expect(T_O1_PNS._sends(bare)[0] == LinkSlots.uncountable)
        #expect(T_O1_PNS._ownedAction(bare) == nil)
    }

    @Test func aLaterTurnFitsInAPartiallyOccupiedMailbox() throws {
        var driver = SearchDriver()
        let start = _CheckedSubject<SearchDriver>.Action.start
        #expect(SearchDriver._sends(start).sendsNothing)
        let started = driver._apply(start)
        #expect(started)
        var turns: [SearchDriver._Turn] = []
        driver._turns { turns.append($0) }
        let turn = try #require(turns.first { SearchDriver._sends($0)[0] > 0 })
        let sends = SearchDriver._sends(turn)[0]
        #expect(sends == 1)
        #expect(AdmissionRules.hasRoom(queued: 1, adding: sends, reserved: 0, capacity: 2))
        let restarted = driver._take(turn)
        #expect(restarted)
        #expect(driver._said.isEmpty)
        let finished = driver._take(turn)
        #expect(finished)
        #expect(driver._said.count == 1)
    }
}
