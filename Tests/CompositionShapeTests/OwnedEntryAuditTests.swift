@_spi(Checking) @testable import SwiftTLA
import Testing

struct OwnedEntryAuditTests {
    @Test func nestedStartsAndGraph() throws {
        let starts = try LampRoom.Interleaving.initialMachines()
        let root = try #require(starts.first)
        #expect(starts.count == 1)
        #expect(root.snapshot.owned != nil)
        let moves = try root.successors()
        let move = try #require(moves.first)
        #expect(moves.count == 1)
        #expect(move.action == .flip)
        #expect(try move.machine._liveState.shelf.lamp.on)
        #expect(try move.machine.successors().first?.machine.snapshot == root.snapshot)
    }

    @Test func liveSend() throws {
        var root = try LampRoom.Interleaving.makeMachine()
        _ = try root.send(.flip)
        #expect(try root._liveState.shelf.lamp.on)
    }

    @Test func actorStartupAndSend() async throws {
        let actor = try await LampRoom.Interleaving.Actor()
        try await actor.send(.flip)
        let model = try await actor.model
        #expect(model.shelf.lamp.on)
    }

    @Test func enabledInputs() throws {
        let root = try LampRoom.Interleaving.makeMachine()
        #expect(try root.enabledActions() == [.flip])
    }

    @Test func passiveHolder() throws {
        let machine = try NumberedShelf.Interleaving.makeMachine(configuration: .init(number: 7))
        #expect(machine.snapshot.owned != nil)
        #expect(try machine._liveState.number == 7)
    }

    @Test func settlingExploresStartup() throws {
        let starts = try StartupStore.Interleaving.initialMachines()
        guard case .settles(let longest) = try StartupStore.Interleaving._checkSettling(from: starts, maximumStates: 40) else {
            Issue.record("Expected the startup process to stop")
            return
        }
        #expect(longest >= 1)
    }
}
