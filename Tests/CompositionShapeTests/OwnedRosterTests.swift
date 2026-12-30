@_spi(Checking) @testable import SwiftTLA
import Testing

struct OwnedRosterTests {
    /// Adding a copy rings it. Its process must answer in this send even when
    /// the pre-input roster was empty or all its previous members had finished.
    @Test func eachNewCopyRunsBeforeSendReturns() throws {
        for order in [[1, 2], [2, 1]] {
            let starts = try _CheckedSubject<T_OC_PNN>.initialMachines(copies: ["ms": 2])
            var machine = try #require(starts.first)
            try #require(machine.snapshot.owned != nil)
            var seen = Set<MemberID<M_PNN>>()
            for number in order {
                let id = MemberID<M_PNN>(number: number)
                let events = try machine.send(.add(id: id))
                #expect(events == [.heard])
                seen.insert(id)
                let root = try machine._liveState
                #expect(root.heard == seen)
                #expect(root.ms[id]?._finished == true)
            }
        }
    }
}

extension OwnedRosterTests {
    @Test func replaceMemberWithoutChangingCount() throws {
        let starts = try _CheckedSubject<ReplaceRoster>.initialMachines(copies: ["ms": 2, "standby": 2])
        let first = MemberID<M_PNN>(number: 1)
        let second = MemberID<M_PNN>(number: 2)
        var idle = try #require(starts.first)
        #expect(try !idle._hasUnfinishedProcess)
        guard case .record(let empty) = try idle._liveState._linkedFormal else {
            Issue.record("A holder must expose its empty roster")
            return
        }
        #expect(empty.value(named: "ms") == .tuple([]))
        let inserted = try idle.send(.insert(id: first))
        #expect(inserted.isEmpty)
        // The new copy is waiting for its ring, so it is quiet but unfinished.
        #expect(try idle._hasUnfinishedProcess)
        var replaced = idle
        let replies = try replaced.send(.replace(old: first, new: second))
        #expect(replies == [.answered])
        #expect(try replaced._liveState.heard == [second])
        #expect(try !replaced._hasUnfinishedProcess)
        let after = try replaced._liveState
        guard case .record(let fields) = after._linkedFormal else {
            Issue.record("A holder must expose its live roster")
            return
        }
        #expect(after.ms.isEmpty)
        #expect(after.standby.count == 1)
        let current = try #require(after.standby[second])
        #expect(current._finished)
        #expect(fields.value(named: "ms") == .tuple([]))
        #expect(fields.value(named: "standby") == .function([second.tlaValue: current._linkedFormal]))
        let original = try idle._liveState
        #expect(original.ms[first] != nil && original.standby.isEmpty)
        var removed = idle
        let silent = try removed.send(.remove(id: first))
        #expect(silent.isEmpty)
        #expect(try removed._liveState.ms.isEmpty)
        #expect(try !removed._hasUnfinishedProcess)
        let unchanged = try idle.send(.ring(id: first))
        #expect(unchanged == [.answered])
        #expect(try idle._liveState.heard == [first])
        #expect(try !idle._hasUnfinishedProcess)
    }
}
