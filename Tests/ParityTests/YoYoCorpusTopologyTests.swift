import PortTestScope
import SwiftTLA
import ModelRunSupport
import Testing
@testable import UpstreamPorts

@Suite(PublishedPortsScope())
struct YoYoCorpusTopologyTests {
    @Test("self-loops cannot connect two distinct nodes")
    func requiresAnEdgeAcrossTheCut() throws {
        let disconnected: Set<Set<Int>> = [[2], [9]]
        let connected = disconnected.union([[2, 9]])
        for (edges, expected) in [(disconnected, false), (connected, true)] {
            let pruning = ModelRun(YoYoPruningModel(nodes: [2, 9], edges: edges))
            let unpruned = ModelRun(YoYoNoPruningModel(nodes: [2, 9], edges: edges))
            #expect(try pruning.assumptionsHold() == expected)
            #expect(try unpruned.assumptionsHold() == expected)
        }
    }
}
