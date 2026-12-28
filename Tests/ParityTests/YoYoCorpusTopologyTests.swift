import PortTestScope
import SwiftTLA
import Testing
import UpstreamPorts

@Suite(PublishedPortsScope())
struct YoYoCorpusTopologyTests {
    @Test("self-loops cannot connect two distinct nodes")
    func requiresAnEdgeAcrossTheCut() throws {
        let disconnected: Set<Set<Int>> = [[2], [9]]
        let connected = disconnected.union([[2, 9]])
        for (edges, expected) in [(disconnected, false), (connected, true)] {
            let pruning = try YoYoPruningModel.Machine.makeMachine(configuration: .init(nodes: [2, 9], edges: edges))
            let unpruned = try YoYoNoPruningModel.Machine.makeMachine(configuration: .init(nodes: [2, 9], edges: edges))
            #expect(try pruning.assumptionsHold() == expected)
            #expect(try unpruned.assumptionsHold() == expected)
        }
    }
}
