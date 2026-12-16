import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct ConfiguredCounterExecutionTests {
    @Test("configuration changes TLC bindings without rewriting the transition module")
    func exportsConfigurations() throws {
        let two = try compiledFixture(ConfiguredCounter.self, in: "../../Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift").render(configuration: ConfiguredCounter.Configuration(limit: 2, stopAtLimit: true))
        let four = try compiledFixture(ConfiguredCounter.self, in: "../../Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift").render(configuration: ConfiguredCounter.Configuration(limit: 4, stopAtLimit: false))
        #expect(two.tlaBundle.tla == four.tlaBundle.tla)
        #expect(two.tlaBundle.tla.contains("CONSTANTS limit, stopAtLimit"))
        #expect(two.tlaBundle.tla.contains("ASSUME limit \\in 1..100"))
        #expect(two.tlaBundle.cfg.contains("CONSTANT limit = 2"))
        #expect(four.tlaBundle.cfg.contains("CONSTANT limit = 4"))
        #expect(two.tlaBundle.cfg.contains("CONSTANT stopAtLimit = TRUE"))
        #expect(four.tlaBundle.cfg.contains("CONSTANT stopAtLimit = FALSE"))
        #expect(two.checkNames == ["OrderedCopy", "Bounded", "AtLimit", "__pcal_assert_0"])
        #expect(two.tlaBundle.cfg.contains("INVARIANT __pcal_assert_0"))
        #expect(two.reachabilityNames == ["AtLimit"])
        #expect(two.checksDeadlock && four.checksDeadlock)
        #expect(two.actions.contains { $0.sourceName == "advance" })
        try two.tlaBundle.validateDeclaredClosure()
        try four.tlaBundle.validateDeclaredClosure()
    }

    @Test("configurations share generated types and preserve ordered execution")
    func executesConfigurations() throws {
        for limit in [2, 4] {
            let configuration = try ConfiguredCounter.Configuration(limit: limit, stopAtLimit: true)
            var machine = try ConfiguredCounter.Machine.makeMachine(configuration: configuration)
            #expect(machine.state.value == 0)
            #expect(machine.state.previous == 0)
            #expect(machine.state.copied == 0)
            for value in 1...limit {
                let before = machine.state
                let transitionBefore = machine.state
                try machine.send(.advance(process: .only))
                #expect(transitionBefore == before)
                let expected = try projection([
                    ("value", .int(value)), ("previous", .int(value - 1)), ("copied", .int(value)),
                    ("pc", .function([.string("only"): .string(value == limit ? "Done" : "advance")]))
                ])
                #expect(try machine.formalProjection(of: machine.snapshot) == expected)
            }
            #expect(try !machine.isEnabled(.advance(process: .only)))
            #expect(try machine.enabledActions() == [.Terminating])
            #expect(machine.configuration == configuration)
            let graph = try ReachabilityGraph(initialMachines: ConfiguredCounter.Machine.initialMachines(configuration: configuration), maximumStates: 10)
            #expect(graph.safetyViolations.isEmpty)
            #expect(graph.transitions.count == limit + 1)
        }
    }

    @Test("an unfinished bounded counter reports deadlock without truncating exploration")
    func retainsDeadlock() throws {
        let configuration = try ConfiguredCounter.Configuration(limit: 3, stopAtLimit: false)
        let graph = try ReachabilityGraph(initialMachines: ConfiguredCounter.Machine.initialMachines(configuration: configuration), maximumStates: 10)
        #expect(graph.transitions.count == 4)
        #expect(graph.safetyViolations.count == 1)
        let state = try #require(graph.safetyViolations.keys.first)
        #expect(state.state.value == 3)
        #expect(graph.safetyViolations[state] == [.deadlock])
        #expect(try graph.trace(to: state).count == 4)
    }

    @Test("configuration domains reject invalid values and exploration rejects mixed configurations")
    func rejectsInvalidConfigurations() throws {
        #expect(throws: GeneratedMachineStateDiagnostic.self) {
            try ConfiguredCounter.Configuration(limit: 101, stopAtLimit: true)
        }
        let two = try ConfiguredCounter.Configuration(limit: 2, stopAtLimit: true)
        let four = try ConfiguredCounter.Configuration(limit: 4, stopAtLimit: true)
        let machines = try ConfiguredCounter.Machine.initialMachines(configuration: two) + ConfiguredCounter.Machine.initialMachines(configuration: four)
        #expect(throws: ExplorationError.configurationMismatch) {
            try ReachabilityGraph(initialMachines: machines, maximumStates: 10)
        }

        let first = try SymbolicRecordConstructionModel.Configuration(start: .init(value: 1))
        let same = try SymbolicRecordConstructionModel.Configuration(start: .init(value: 1))
        let second = try SymbolicRecordConstructionModel.Configuration(start: .init(value: 2))
        #expect(first.start != second.start)
        #expect(first.start.tlaValue != second.start.tlaValue)
        #expect(first == same)
        #expect(first != second)
        #expect(Set([first, same, second]).count == 2)
        let firstMachine = try SymbolicRecordConstructionModel.Machine.makeMachine(configuration: first)
        let sameMachine = try SymbolicRecordConstructionModel.Machine.makeMachine(configuration: same)
        let secondMachine = try SymbolicRecordConstructionModel.Machine.makeMachine(configuration: second)
        #expect(throws: GeneratedMachineStateDiagnostic.self) {
            try SymbolicRecordConstructionModel.Configuration(start: .init(value: 9))
        }
        #expect(firstMachine.state.packet.payload.value == 1)
        #expect(secondMachine.state.packet.payload.value == 2)
        #expect(firstMachine.hasSameConfiguration(as: sameMachine))
        #expect(!firstMachine.hasSameConfiguration(as: secondMachine))
        let recordMachines = [firstMachine, secondMachine]
        #expect(throws: ExplorationError.configurationMismatch) {
            try ReachabilityGraph(initialMachines: recordMachines, maximumStates: 10)
        }
        #expect(throws: ExplorationError.configurationMismatch) {
            try MachineValidator.run(initialMachines: recordMachines, maximumStates: 10,
                checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
        }
    }
}
