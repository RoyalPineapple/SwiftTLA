import PortTestScope
import PortRegistry
import SwiftTLA
import UpstreamPorts
import Testing
@testable import UpstreamParity

@Suite("Chang-Roberts corpus checking", PublishedPortsScope())
struct ChangRobertsCorpusContractTests {
    @Test("The selected ring configuration controls initial states and liveness checks")
    func configuredRings() throws {
        let scenarios = ChangRobertsChecks.scenarios.map(\.request)
        #expect(scenarios.map(\.name) == ["MCChangRoberts", "APChangRoberts", "TwoNodes"])

        for scenario in scenarios {
            let run = try NativeScenarioRun(scenario, maximumStates: 500)
            try run.validateExpectations()
            guard case .exhausted(let result) = run.native else {
                Issue.record("Expected complete generated-machine exploration for \(scenario.name)")
                continue
            }
            #expect(result.graph.isComplete)
            #expect(result.graph.graph.initialStateKeys.count == (scenario.name == "TwoNodes" ? 4 : 8))
            #expect(result.graph.graph.edgeCount > 0)
            #expect(result.checks.deadlock == nil)
            #expect(result.checks.allSatisfied)
            let expectedChecks: Set<String> = scenario.name != "APChangRoberts"
                ? ["TypeOK", "Correctness", "Liveness"] : ["TypeOK", "Correctness"]
            #expect(Set(result.checks.properties.keys) == expectedChecks)
        }
    }

    @Test("The published n0 and n1 turns advance control and relay one inbox member")
    func preservesRelayAndControl() throws {
        typealias Machine = ChangRobertsModel.Machine
        let configuration = ChangRobertsModel.Configuration(nodeCount: 2, nodeIDs: [1, 2])
        var ring = try #require(try Machine.initialMachines(configuration: configuration).first {
            $0.state.initiators == TotalMap([1: true, 2: false])
        })
        let token = try #require(TLAStateProjection.Token(validating: "pc"))
        let start = try ring.formalProjection(of: ring.snapshot)
        #expect(Set(start.entries.map { $0.token.description }) == ["msgs", "pc", "initiator", "state"])
        #expect(start.value(for: token) == .function([.int(1): .string("n0"), .int(2): .string("n0")]))
        #expect(try ring.formalCall(for: .sendIDIfInitiator(process: 1)) == .init(name: "n0", arguments: [.int(1)]))
        #expect(try ring.formalCall(for: .processIncomingID(process: 2)) == .init(name: "n1", arguments: [.int(2)]))
        try ring.step(.sendIDIfInitiator(process: 1))
        #expect(ring.state.messages == TotalMap([1: [], 2: [1]]))
        let oneStarted = try ring.formalProjection(of: ring.snapshot)
        #expect(oneStarted.value(for: token) == .function([.int(1): .string("n1"), .int(2): .string("n0")]))
        let beforeBlocked = ring.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "The process is not at this step")) { try ring.step(.processIncomingID(process: 2)) }
        #expect(ring.snapshot == beforeBlocked)

        try ring.step(.sendIDIfInitiator(process: 2))
        try ring.step(.processIncomingID(process: 2))
        #expect(ring.state.messages == TotalMap([1: [1], 2: []]))
        #expect(ring.state.status == TotalMap([1: .candidate, 2: .lost]))
        let relayed = try ring.formalProjection(of: ring.snapshot)
        #expect(relayed.value(for: token) == .function([.int(1): .string("n1"), .int(2): .string("n1")]))

        try ring.step(.processIncomingID(process: 1))
        #expect(ring.state.messages == TotalMap([1: [], 2: []]))
        #expect(ring.state.status == TotalMap([1: .won, 2: .lost]))
        #expect(try ring.enabledActions().isEmpty)
    }

    @Test("A one-node initiator receives its own ID without introducing another control turn")
    func selfDeliveryUsesOneTurn() throws {
        typealias Machine = ChangRobertsModel.Machine
        let configuration = ChangRobertsModel.Configuration(nodeCount: 1, nodeIDs: [7])
        var ring = try #require(try Machine.initialMachines(configuration: configuration).first {
            $0.state.initiators == TotalMap([1: true])
        })
        try ring.step(.sendIDIfInitiator(process: 1))
        #expect(ring.state.messages == TotalMap([1: [7]]))
        try ring.step(.processIncomingID(process: 1))
        #expect(ring.state.messages == TotalMap([1: []]))
        #expect(ring.state.status == TotalMap([1: .won]))
        #expect(try ring.enabledActions().isEmpty)
    }
}
