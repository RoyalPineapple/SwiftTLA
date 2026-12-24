import Testing
import SwiftTLA
import SwiftTLAExport

struct SelectedInitialStateTests {
    @Test("a finite set initializes every generated state and remains explicit in TLA")
    func enumeratesFiniteSetInitialStates() throws {
        typealias Machine = FiniteSetInitialStateModel.Machine
        #expect(try Machine.makeMachine(.init(value: 2)).state.value == 2)
        #expect(throws: GeneratedMachineError.invalidInitialState) { try Machine.makeMachine(.init(value: 4)) }
        // With no start given, the machine starts from one of the starts the check takes.
        #expect([1, 2, 3].contains(try Machine.makeMachine().state.value))
        let scenario = CheckRequest<Machine>("allStarts", checking: [.TypeOK])
        let initial = try scenario.initialMachines()
        let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 3)
        #expect(Set(initial.map { $0.state.value }) == [1, 2, 3])
        #expect(graph.initialStates.count == 3)
        #expect(graph.transitions.count == 3)
        // A model without steps is checked on its starts. A start has no next step to wait for, so it is no deadlock.
        #expect(!FiniteSetInitialStateModel.Machine.checksDeadlock)
        #expect(graph.safetyViolations.isEmpty)
        let bundle = try CheckedTurn(machine: FiniteSetInitialStateModel.Machine.self, in: "SelectedInitialStateFixtures.swift").exported
        #expect(!bundle.checks.checksDeadlock)
        #expect(bundle.tla.contains("value \\in {1, 2, 3}"))
        // The export of a model without steps: no next step, and no deadlock check.
        #expect(bundle.tla.split(separator: "\n").contains("Next == FALSE"), "\(bundle.tla)")
        #expect(bundle.configuration.split(separator: "\n").contains("CHECK_DEADLOCK FALSE"), "\(bundle.configuration)")
    }

    @Test("Closed integer initialization retains a symbolic domain in TLA export")
    func exportsClosedIntegerDomain() throws {
        let tla = try CheckedTurn(machine: SelectedInitialStateModel.Machine.self, in: "SelectedInitialStateFixtures.swift").exported.tla
        // Init gives the domain. TypeOK checks the type in every state.
        let lines = tla.split(separator: "\n")
        let initial = try #require(lines.firstIndex { $0.hasPrefix("Init ==") }, "\(tla)")
        let domainLine = lines[initial...].first { $0.contains("value \\in") }
        #expect(domainLine == "    /\\ value \\in 0..100000")
        #expect(lines.contains("    /\\ value \\in Int"), "\(tla)")
    }

    @Test("Selected initialization preserves dependent values and domains")
    func validatesDependentInitialization() throws {
        let initial = SelectedInitialStateModel.State(value: 100_000, copy: 100_001, neighbor: 100_001)
        var machine = try SelectedInitialStateModel.Machine.makeMachine(initial)
        #expect(machine.state == initial)
        try machine.step(.advance)
        #expect(machine.state.value == 100_001)

        for invalid in [
            SelectedInitialStateModel.State(value: -1, copy: 0, neighbor: 0),
            .init(value: 100_001, copy: 100_002, neighbor: 100_001),
            .init(value: 7, copy: 7, neighbor: 8),
            .init(value: 7, copy: 8, neighbor: 9)
        ] {
            #expect(throws: GeneratedMachineError.invalidInitialState) {
                try SelectedInitialStateModel.Machine.makeMachine(invalid)
            }
        }
    }
}
