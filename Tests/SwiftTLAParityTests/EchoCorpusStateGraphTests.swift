import PortTestScope
import PortRegistry
@testable import UpstreamPorts
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct EchoCorpusStateGraphTests {
    @Test("Echo exports the connected-relation assumption with its generated machine")
    func connectedRelationExport() throws {
        let scenario = try EchoChecks.mcEcho.request
        let exported = try compiledFixture(EchoModel.self, in: "../../Ports/Sources/UpstreamPorts/echo/Echo.swift").render(configuration: scenario.configuration).plusCalBundle()
        let assumptions = try #require(exported.root.tla.components(separatedBy: "(*--algorithm").first)
        let recursive = assumptions.split(separator: "\n").filter { $0.hasPrefix("RECURSIVE ") }
        #expect(recursive.contains { $0.contains(" reachable(_, _, _, _)") })
        #expect(assumptions.contains("reachable(reached, nodes, edges, remaining) =="))
        let lastAssumption = try #require(assumptions.components(separatedBy: "ASSUME").last)
        #expect(lastAssumption.contains("reachable("))
        #expect(lastAssumption.contains("\\in Node"))
        #expect(exported.cfg.contains("CONSTANT NoNode = NoNode"))
        #expect(exported.cfg.contains("INVARIANT TypeOK"))
        #expect(exported.cfg.contains("INVARIANT AncestorProperties"))
        #expect(exported.cfg.contains("CHECK_DEADLOCK TRUE"))
    }

    @Test("MCEcho binds its initiator and checks every generated claim over a complete graph")
    func configuredChecking() throws {
        let scenario = try EchoChecks.mcEcho.request
        #expect(scenario.name == "MCEcho")
        #expect(scenario.configuration.nodes == [.a, .b, .c])
        #expect(scenario.configuration.initiator == .a)
        #expect(scenario.configuration.edges.contains(Pair(first: .a, second: .b)))
        #expect(!scenario.configuration.edges.contains(Pair(first: .a, second: .a)))
        let run = try NativeScenarioRun(scenario, maximumStates: 1_000)
        try run.validateExpectations()
        #expect(run.coverage.coversCompleteScenario)
        #expect(run.native.checks.properties["TypeOK"] == .satisfied)
        #expect(run.native.checks.properties["AncestorProperties"] == .satisfied)
        #expect(run.native.checks.properties.keys.filter { $0.hasPrefix("__pcal_assert_") }.count == 2)
        #expect(run.native.checks.properties.values.allSatisfy { $0 == .satisfied })
        #expect(run.native.checks.deadlock == .satisfied)
        let configuredGraph = try #require(run.native.graph?.graph)
        #expect(configuredGraph.states.count == 75)
        let alternate = try ReachabilityGraph(
            initialMachines: EchoModel.Machine.initialMachines(configuration: .init(
                nodes: scenario.configuration.nodes, initiator: .b, edges: scenario.configuration.edges)),
            maximumStates: 1_000
        )
        #expect(alternate.safetyViolations.isEmpty)
        #expect(try CanonicalGraph(alternate) != configuredGraph)
        let chain: Set<Pair<EchoModel.NodeID, EchoModel.NodeID>> = [Pair(first: .a, second: .b), Pair(first: .b, second: .a), Pair(first: .b, second: .c), Pair(first: .c, second: .b)]
        let alternateRelation = try ReachabilityGraph(
            initialMachines: EchoModel.Machine.initialMachines(configuration: .init(
                nodes: scenario.configuration.nodes, initiator: .a, edges: chain)),
            maximumStates: 1_000
        )
        #expect(alternateRelation.safetyViolations.isEmpty)
        #expect(try CanonicalGraph(alternateRelation) != configuredGraph)
    }

    @Test("Echo advances the last receive and completion on separate labeled turns")
    func receiveAndCompletionTurns() throws {
        let configuration = EchoModel.Configuration(nodes: [.a, .b], initiator: .a,
            edges: [Pair(first: .a, second: .b), Pair(first: .b, second: .a)])
        var machine = try #require(EchoModel.Machine.initialMachines(configuration: configuration).first)
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        try machine.step(.startBroadcast(process: .b))
        #expect(try machine.enabledActions() == [.startBroadcast(process: .a)])

        try machine.step(.startBroadcast(process: .a))
        try machine.step(.receiveUntilAllNeighborsReply(process: .b))
        let received = try machine.formalProjection(of: machine.snapshot)
        #expect(received.value(for: pc) == .function([.string("a"): .string("n1"), .string("b"): .string("n1")]))
        #expect(machine.state.inbox[.b]?.isEmpty == true)
        let inboxAfterReceive = machine.state.inbox

        try machine.step(.receiveUntilAllNeighborsReply(process: .b))
        let readyToAcknowledge = try machine.formalProjection(of: machine.snapshot)
        #expect(readyToAcknowledge.value(for: pc) == .function([.string("a"): .string("n1"), .string("b"): .string("n2")]))
        #expect(machine.state.inbox == inboxAfterReceive)
        try machine.step(.acknowledgeParent(process: .b))
        #expect(try machine.enabledActions() == [.receiveUntilAllNeighborsReply(process: .a)])

        try machine.step(.receiveUntilAllNeighborsReply(process: .a))
        try machine.step(.receiveUntilAllNeighborsReply(process: .a))
        try machine.step(.acknowledgeParent(process: .a))
        let completed = try machine.formalProjection(of: machine.snapshot)
        #expect(completed.value(for: pc) == .function([.string("a"): .string("Done"), .string("b"): .string("Done")]))
        let machineActions = try machine.enabledActions()
        let machineTerminal = try #require(machineActions.first)
        #expect(machineActions.count == 1)
        #expect(try machine.formalCall(for: machineTerminal).name == "Terminating")
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
    }

    @Test("Echo initial state preserves the upstream parent sentinel and neighbor domains")
    func initialStateMatchesUpstreamShape() throws {
        let scenario = try EchoChecks.mcEcho.request
        let machine = try #require(EchoModel.Machine.initialMachines(configuration: scenario.configuration).first)
        let state = try machine.formalProjection(of: machine.snapshot)
        let parent = try #require(TLAStateProjection.Token(validating: "parent"))
        let rcvd = try #require(TLAStateProjection.Token(validating: "rcvd"))
        let nbrs = try #require(TLAStateProjection.Token(validating: "nbrs"))
        #expect(state.value(for: parent) == .function([
            .string("a"): .constant("NoNode"),
            .string("b"): .constant("NoNode"),
            .string("c"): .constant("NoNode")
        ]))
        #expect(state.value(for: rcvd) == .function([
            .string("a"): .int(0), .string("b"): .int(0), .string("c"): .int(0)
        ]))
        #expect(state.value(for: nbrs) == .function([
            .string("a"): .set([.string("b"), .string("c")]),
            .string("b"): .set([.string("a"), .string("c")]),
            .string("c"): .set([.string("a"), .string("b")])
        ]))
    }

    @Test("Echo node membership controls its process and communication domains")
    func configuredNodeDomain() throws {
        let configuration = EchoModel.Configuration(nodes: [.a, .b], initiator: .a, edges: [Pair(first: .a, second: .b), Pair(first: .b, second: .a)])
        let machine = try #require(EchoModel.Machine.initialMachines(configuration: configuration).first)
        let state = try machine.formalProjection(of: machine.snapshot)
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        let inbox = try #require(TLAStateProjection.Token(validating: "inbox"))
        let nbrs = try #require(TLAStateProjection.Token(validating: "nbrs"))
        #expect(state.value(for: pc) == .function([.string("a"): .string("n0"), .string("b"): .string("n0")]))
        #expect(state.value(for: inbox) == .function([.string("a"): .set([]), .string("b"): .set([])]))
        #expect(state.value(for: nbrs) == .function([
            .string("a"): .set([.string("b")]), .string("b"): .set([.string("a")])
        ]))
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 1_000)
        #expect(graph.safetyViolations.isEmpty)
    }

    @Test("Echo rejects self-loop, asymmetric, and disconnected relations")
    func rejectsInvalidRelations() throws {
        let scenario = try EchoChecks.mcEcho.request
        var selfLoop = scenario.configuration.edges
        selfLoop.insert(.init(first: .a, second: .a))
        var asymmetric = scenario.configuration.edges
        asymmetric.remove(.init(first: .b, second: .a))
        let disconnected: Set<Pair<EchoModel.NodeID, EchoModel.NodeID>> = [Pair(first: .a, second: .b), Pair(first: .b, second: .a)]
        for edges in [selfLoop, asymmetric, disconnected] {
            let configuration = EchoModel.Configuration(nodes: scenario.configuration.nodes, initiator: .a, edges: edges)
            #expect(throws: ExplorationError.assumptionViolated) {
                try ReachabilityGraph(
                    initialMachines: EchoModel.Machine.initialMachines(configuration: configuration), maximumStates: 100
                )
            }
        }
    }

    @Test("Echo message projection preserves field names and enum wire values")
    func messageProjection() {
        let message = EchoModel.Message(kind: .acknowledgement, sndr: .b)
        #expect(message.tlaValue == .record(["kind": .string("c"), "sndr": .string("b")]))
        #expect(EchoModel.Message(formalValue: message.tlaValue) == message)
        #expect(EchoModel.Message(formalValue: .record([
            "kind": .string("unknown"), "sndr": .string("b")
        ])) == nil)
        #expect(EchoModel.Message(formalValue: .record([
            "kind": .string("c"), "sndr": .string("b"), "extra": .int(1)
        ])) == nil)
    }
}
