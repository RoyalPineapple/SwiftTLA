import PortTestScope
import PortRegistry
import SwiftTLA
import Testing
import UpstreamPorts

@Suite(PublishedPortsScope())
struct TCPActionConstraintTests {
    @Test("SingleActiveOpen excludes an enabled send and keeps an enabled receive at both configured starts")
    func filtersOpenEdges() throws {
        for (scenario, listener, sender) in [
            (TCPChecks.upstream.request, TCPModel.Peer.a, TCPModel.Peer.b),
            (TCPChecks.clientServer.request, TCPModel.Peer.client, TCPModel.Peer.server)
        ] {
            let starts = try scenario.initialMachines()
            #expect(starts.count == 2)
            let initial = try #require(starts.first { $0.state.phase[listener] == .listening })
            #expect(initial.state.phase[sender] == .synSent)
            #expect(initial.state.inbox[listener] == [.syn])
            #expect(initial.state.inbox[sender] == [])

            var sent = initial
            try sent.send(.send(local: listener, remote: sender))
            #expect(sent.state.phase[listener] == .synSent)
            #expect(sent.state.inbox[sender] == [.syn])

            var received = initial
            try received.send(.listen(local: listener, remote: sender))
            #expect(received.state.phase[listener] == .synReceived)
            #expect(received.state.inbox[sender] == [.synAck])

            var context = CheckingContext(registers: try initial.initialCheckingRegisters())
            try context.advanceLevel()
            #expect(try !initial.satisfiesActionConstraint(to: sent, checking: &context))
            #expect(try initial.satisfiesActionConstraint(to: received, checking: &context))
        }
    }
}
