import PortTestScope
import SwiftTLA
import Testing
import UpstreamPorts

@Suite(PublishedPortsScope())
struct SpanningTreeCorpusConfigurationTests {
    @Test func graphInputsObeyThePublishedAssumptions() throws {
        func accepts(root: FormalString = "west", bound: Int = 2,
                     edges: Set<Set<FormalString>> = [["east", "west"]]) throws -> Bool {
            let machine = try APSpanTreeModel.Machine.makeMachine(configuration: .init(
                nodes: ["east", "west"], root: root, maxCardinality: bound, edges: edges))
            return try machine.assumptionsHold()
        }

        #expect(try accepts())
        #expect(try !accepts(root: "north"))
        #expect(try !accepts(bound: 1))
        #expect(try !accepts(edges: [["west"]]))
        #expect(try !accepts(edges: [["west", "north"]]))
    }
}
