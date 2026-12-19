import PortTestScope
import PortRegistry
@testable import UpstreamPorts
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct UpstreamParityTests {
    @Test("two-process Lock generated machine explores its complete bounded graph")
    func lockGeneratedGraph() throws {
        let scenario = try #require(LockChecks.scenarios.map(\.request).first)
        let run = try NativeScenarioRun(scenario, maximumStates: 100)
        try run.validateExpectations()
        let graph = try #require(run.native.graph)
        #expect(graph.isComplete)
        #expect(graph.graph.initialStateKeys.count == 1)
        #expect(graph.graph.states.count == 12)
        #expect(graph.graph.edges.count == 20)
        #expect(run.native.checks.properties == ["TypeOK": .satisfied, "LockInv": .satisfied])
        #expect(run.native.checks.deadlock == .satisfied)
    }

    @Test("HourClock TLA+ module is TLC-shaped")
    func hourClockTLA() throws {
        let tla = try compiledFixture(HourClockModel.self, in: "../../Ports/Sources/UpstreamPorts/SpecifyingSystems/HourClock/HourClock.swift").render().tlaBundle.tla
        #expect(tla.contains("MODULE HourClock"))
        #expect(tla.contains("hr \\in"))
        #expect(tla.contains("HCnxt"))
        #expect(tla.contains("Spec =="))
    }

    @Test("DieHard actions match upstream names")
    func dieHardNames() throws {
        let tla = try compiledFixture(DieHardModel.self, in: "../../Ports/Sources/UpstreamPorts/DieHard/DieHard.swift").render().tlaBundle.tla
        for name in ["FillSmallJug", "FillBigJug", "EmptySmallJug", "EmptyBigJug", "SmallToBig", "BigToSmall", "TypeOK", "NotSolved"] {
            #expect(tla.contains(name), "missing \(name)")
        }
    }

    @Test("Channel application transitions and complete checking agree for every upstream configuration")
    func channelGraphParity() throws {
        struct Edge: Hashable {
            let source: ChannelModel.Machine.Snapshot
            let action: ChannelModel.Machine.Action
            let target: ChannelModel.Machine.Snapshot
        }
        for scenario in ChannelChecks.scenarios.map(\.request) {
            let configuration = scenario.configuration
            let exploration = try scenario.explore(maximumStates: 100)
            let count = configuration.dataValues.count
            #expect(exploration.initialStates.count == 2 * count)
            #expect(exploration.initialStates.allSatisfy { $0.state.chan.ack == $0.state.chan.rdy })
            let checkedEdges = Set(exploration.transitions.flatMap { source, transitions in
                transitions.map { Edge(source: source, action: $0.action, target: $0.target) }
            })
            var pending = try scenario.initialMachines()
            #expect(Set(pending.map(\.snapshot)) == exploration.initialStates)
            #expect(throws: GeneratedMachineError.ambiguousInitialState) {
                try ChannelModel.Machine.makeMachine(configuration: configuration)
            }
            let datum = try #require(configuration.dataValues.first)
            #expect(throws: GeneratedMachineError.invalidInitialState) {
                try ChannelModel.Machine.makeMachine(.init(chan: .init(ack: 1, rdy: 0, val: datum)),
                    configuration: configuration)
            }
            let actions = configuration.dataValues.map { ChannelModel.Machine.Action.send(d: $0) } + [.receive]
            var states: Set<ChannelModel.Machine.Snapshot> = []
            var edges: Set<Edge> = []
            while let machine = pending.popLast() {
                guard states.insert(machine.snapshot).inserted else { continue }
                try #require(states.count <= 4 * count)
                #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
                let enabled = try Set(machine.enabledActions())
                for action in actions {
                    let successors = try machine.successors(for: action)
                    #expect(try machine.isEnabled(action) == !successors.isEmpty)
                    #expect(enabled.contains(action) == !successors.isEmpty)
                    var next = machine
                    guard let successor = successors.first else {
                        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try next.send(action) }
                        #expect(next.state == machine.state)
                        continue
                    }
                    try #require(successors.count == 1)
                    let transitionBefore = next.state
                    try next.send(action)
                    #expect(transitionBefore == machine.state)
                    #expect(next.state == successor.state)
                    edges.insert(Edge(source: machine.snapshot, action: action, target: next.snapshot))
                    pending.append(next)
                }
            }
            #expect(states == Set(exploration.transitions.keys))
            #expect(edges == checkedEdges)
            #expect(states.count == 4 * count)
            #expect(edges.count == 2 * count * (count + 1))
        }
    }

    @Test("AsynchInterface application transitions and complete checking agree for every upstream configuration")
    func asynchInterfaceGraphParity() throws {
        struct Edge: Hashable {
            let source: AsynchInterfaceModel.Machine.Snapshot
            let action: AsynchInterfaceModel.Machine.Action
            let target: AsynchInterfaceModel.Machine.Snapshot
        }
        for scenario in AsynchInterfaceChecks.scenarios.map(\.request) {
            let configuration = scenario.configuration
            let exploration = try scenario.explore(maximumStates: 100)
            let count = configuration.dataValues.count
            #expect(exploration.initialStates.count == 2 * count)
            #expect(exploration.initialStates.allSatisfy { $0.state.acknowledged == $0.state.ready })
            let checkedEdges = Set(exploration.transitions.flatMap { source, transitions in
                transitions.map { Edge(source: source, action: $0.action, target: $0.target) }
            })
            var pending = try scenario.initialMachines()
            #expect(Set(pending.map(\.snapshot)) == exploration.initialStates)
            #expect(throws: GeneratedMachineError.ambiguousInitialState) {
                try AsynchInterfaceModel.Machine.makeMachine(configuration: configuration)
            }
            let datum = try #require(configuration.dataValues.first)
            #expect(throws: GeneratedMachineError.invalidInitialState) {
                try AsynchInterfaceModel.Machine.makeMachine(.init(value: datum, ready: 0, acknowledged: 1),
                    configuration: configuration)
            }
            var states: Set<AsynchInterfaceModel.Machine.Snapshot> = []
            var edges: Set<Edge> = []
            let actions: [AsynchInterfaceModel.Machine.Action] = [.send, .receive]
            while let machine = pending.popLast() {
                guard states.insert(machine.snapshot).inserted else { continue }
                try #require(states.count <= 4 * count)
                #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
                let enabled = try Set(machine.enabledActions())
                for action in actions {
                    let candidates = try machine.successors(for: action)
                    #expect(try machine.isEnabled(action) == !candidates.isEmpty)
                    #expect(enabled.contains(action) == !candidates.isEmpty)
                    var sent = machine
                    switch candidates.count {
                    case 0:
                        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try sent.send(action) }
                        #expect(sent.snapshot == machine.snapshot)
                    case 1:
                        let transitionBefore = sent.state
                        try sent.send(action)
                        #expect(transitionBefore == machine.state)
                        #expect(sent.state == candidates[0].state)
                        #expect(sent.snapshot == candidates[0].snapshot)
                    default:
                        #expect(throws: GeneratedMachineError.ambiguousAction) { try sent.send(action) }
                        #expect(sent.snapshot == machine.snapshot)
                    }
                    for candidate in candidates {
                        edges.insert(Edge(source: machine.snapshot, action: action, target: candidate.snapshot))
                    }
                    pending.append(contentsOf: candidates)
                }
            }
            #expect(states == Set(exploration.transitions.keys))
            #expect(edges == checkedEdges)
            #expect(states.count == 4 * count)
            #expect(edges.count == 2 * count * (count + 1))
        }
    }

    @Test("configured Dijkstra populations preserve complete initial domains and the three-process graph")
    func dijkstraConfiguredPopulations() throws {
        let owner = try #require(TLAStateProjection.Token(validating: "k"))
        let firstFlag = try #require(TLAStateProjection.Token(validating: "b"))
        let secondFlag = try #require(TLAStateProjection.Token(validating: "c"))
        let control = try #require(TLAStateProjection.Token(validating: "pc"))
        let temporary = try #require(TLAStateProjection.Token(validating: "temp"))
        for population in [
            Set<DijkstraMutexModel.Process>([.one, .two, .three]),
            Set<DijkstraMutexModel.Process>([.one, .two, .three, .four]),
        ] {
            let initial = try DijkstraMutexModel.Machine.initialMachines(
                configuration: DijkstraMutexModel.Configuration(processes: .init(population)))
            let members = Set(population.map(\.tlaValue))
            let flags = TLAValue.function(Dictionary(uniqueKeysWithValues: members.map { ($0, TLAValue.bool(true)) }))
            let controls = TLAValue.function(Dictionary(uniqueKeysWithValues: members.map { ($0, TLAValue.string("Li0")) }))
            let initialTemporary = TLAValue.function(Dictionary(uniqueKeysWithValues: members.map {
                ($0, TLAValue.constant("defaultInitValue"))
            }))
            #expect(initial.count == population.count)
            for machine in initial {
                let state = try machine.formalProjection(of: machine.snapshot)
                try #require(state.value(for: owner).map(members.contains) == true)
                #expect(state.value(for: firstFlag) == flags)
                #expect(state.value(for: secondFlag) == flags)
                #expect(state.value(for: control) == controls)
                #expect(state.value(for: temporary) == initialTemporary)
            }
        }
        let initial = try DijkstraMutexModel.Machine.initialMachines(
            configuration: DijkstraMutexModel.Configuration(processes: [.one, .two, .three]))
        let graph = try ReachabilityGraph(
            initialMachines: initial,
            maximumStates: 100_000,
            checking: ModelChecks(properties: [.MutualExclusion])
        )
        #expect(graph.transitions.count == 90_882)
        #expect(graph.safetyViolations.isEmpty)
    }

    @Test("four-process Dijkstra scenario selects generated Spec, MutualExclusion, and deadlock")
    func dijkstraSafetyScenario() throws {
        #expect(try modelValidationScenarios().contains {
            $0.id == "dijkstra-mutex-0" && $0.scenario.name == "Safety4Processors"
        })
        let scenario = DijkstraMutexChecks.fourProcessSafety.request
        #expect(scenario.name == "Safety4Processors")
        #expect(scenario.configuration.processes == [.one, .two, .three, .four])
        #expect(scenario.behavior == .specification)
        #expect(scenario.checking.properties == [.MutualExclusion])
        #expect(scenario.checking.checkDeadlock)
        #expect(Set(DijkstraMutexModel.Machine.Property.allCases) ==
            [.MutualExclusion, .DeadlockFree, .StarvationFree, .DeadlockFreedom])

        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.checkNames == ["MutualExclusion"])
        #expect(rendered.checksDeadlock)
        #expect(rendered.tlaBundle.root.tla.contains("DeadlockFree == (\\A __binder_4_1_27_0_4_0_1_0_s0 \\in Proc :"))
        #expect(rendered.tlaBundle.root.tla.contains("StarvationFree == (\\A __binder_4_1_28_0_4_0_1_0_s0 \\in Proc :"))
        #expect(rendered.tlaBundle.root.tla.contains("DeadlockFreedom == (\\A __binder_4_1_29_0_4_0_1_0_s0 \\in Proc :"))
        let module = rendered.tlaBundle.root.tla
        let profileStart = try #require(module.range(of: "SwiftTLAProfile0 =="))
        let fairness = module[..<profileStart.lowerBound].split(separator: "\n").filter { $0.contains("WF_") }
        #expect(fairness.count == 1)
        let obligation = try #require(fairness.first)
        #expect(obligation.contains("\\A _process \\in Proc : WF_"))
        #expect(obligation.contains("Li0(_process)"))
        #expect(obligation.contains("ncs(_process)"))
        let configuration = try #require(rendered.tlaBundle.root.cfg)
        #expect(configuration.contains("SPECIFICATION Spec"))
        #expect(configuration.contains("INVARIANT MutualExclusion"))
        #expect(!configuration.contains("PROPERTY DeadlockFreedom"))
    }

    @Test("three-process Dijkstra liveness selects the published fairness profile and checks")
    func dijkstraLivenessScenario() throws {
        #expect(try modelValidationScenarios().contains {
            $0.id == "dijkstra-mutex-1" && $0.scenario.name == "Liveness3Processors"
        })
        let scenario = DijkstraMutexChecks.threeProcessLiveness.request
        #expect(scenario.configuration.processes == [.one, .two, .three])
        #expect(scenario.behavior == .specification)
        #expect(scenario.checking.properties == [.MutualExclusion, .DeadlockFreedom])
        #expect(scenario.checking.checkDeadlock)

        let rendered = try renderCorpusValidation(scenario)
        #expect(Set(rendered.checkNames) == ["MutualExclusion", "DeadlockFreedom"])
        let configuration = try #require(rendered.tlaBundle.root.cfg)
        #expect(configuration.contains("SPECIFICATION SwiftTLAProfile0"))
        #expect(configuration.contains("INVARIANT MutualExclusion"))
        #expect(configuration.contains("PROPERTY DeadlockFreedom"))
        let module = rendered.tlaBundle.root.tla
        let profile = try #require(module.components(separatedBy: "SwiftTLAProfile0 ==").last)
        let obligation = try #require(profile.split(separator: "\n").first { $0.contains("WF_") })
        #expect(obligation.contains("Li0(_process)"))
        #expect(!obligation.contains("ncs(_process)"))

        let plusCal = try rendered.plusCalBundle()
        #expect(plusCal.root.tla.contains("ncs:-"))
        #expect(plusCal.cfg.hasPrefix("SPECIFICATION Spec\n"))
        let bundledSpec = try #require(plusCal.root.tla.range(of: "\nSpec ==\n"))
        let end = try #require(plusCal.root.tla.range(of: "\\* END TRANSLATION"))
        try #require(bundledSpec.upperBound < end.lowerBound)
        let bundledObligation = try #require(plusCal.root.tla[bundledSpec.upperBound..<end.lowerBound]
            .split(separator: "\n").first { $0.contains("WF_") })
        #expect(bundledObligation == obligation)

        let graphBundle = try rendered.plusCalBundle(checking: [], checkDeadlock: false)
        #expect(graphBundle.tla == plusCal.tla)
        #expect(graphBundle.cfg.hasPrefix("SPECIFICATION Spec\nCHECK_DEADLOCK FALSE\n"))
        #expect(graphBundle.cfg.contains("CONSTANT Proc = {p1, p2, p3}\n"))
        #expect(!graphBundle.cfg.contains("INVARIANT MutualExclusion"))
        #expect(!graphBundle.cfg.contains("PROPERTY DeadlockFreedom"))
    }

    @Test("three-process Dijkstra generated checker completes its selected liveness")
    func dijkstraGeneratedLivenessCompletes() throws {
        let scenario = DijkstraMutexChecks.threeProcessLiveness.request
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try NativeValidationRunner.run(
            scenario: scenario, caseID: "dijkstra-mutex-1", maximumStates: 100_000, to: directory)
        #expect(report.graphComplete)
        #expect(report.initialStates == 3)
        #expect(report.states == 90_882)
        #expect(report.edges == 282_807)
        #expect(report.properties["MutualExclusion"] == .satisfied)
        #expect(report.properties["DeadlockFreedom"] == .satisfied)
        #expect(report.deadlock == .satisfied)
    }

    @Test("bounded Consensus fixture retains terminal deadlocks and temporal progress")
    func consensusGeneratedChecking() throws {
        let scenario = try #require(ConsensusChecks.scenarios.map(\.request).first)
        let published = try scenario.explore(maximumStates: 100)
        #expect(published.safetyViolations.isEmpty)
        #expect(published.temporalResults[.Success]?.status == .satisfied)
        let graph = try ReachabilityGraph(initialMachines: scenario.initialMachines(), maximumStates: 100)
        #expect(graph.transitions.count == 4)
        #expect(graph.safetyViolations.count == 3)
        #expect(graph.safetyViolations.values.allSatisfy { $0 == [.deadlock] })
        #expect(graph.temporalResults[.Success]?.status == .satisfied)
    }

    @Test("Reachable bounded source port checks its generated machine")
    func reachableBoundedPort() throws {
        let graph = try ReachabilityGraph(
            initialMachines: ReachableModel.Machine.initialMachines(configuration: .init(nodes: [.n1, .n2, .n3, .n4], start: .n1)),
            maximumStates: 50_000
        )
        #expect(graph.transitions.count == 8)
        #expect(graph.safetyViolations.isEmpty)
    }

    @Test("Parallel Reachable bounded source port checks its generated machine")
    func parallelReachableBoundedPort() throws {
        let scenario = ParallelReachableChecks.upstream.request
        let graph = try ReachabilityGraph(
            initialMachines: scenario.initialMachines(),
            maximumStates: 50_000
        )
        #expect(graph.transitions.count == 393)
        #expect(graph.safetyViolations.isEmpty)
    }

}
