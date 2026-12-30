import SwiftTLA
import SwiftTLAExport
import Testing

struct ProcedureCaseCollisionTests {
    @Test("Declared inputs reserve their Swift names before procedure and termination cases are generated")
    func collisionPreservesActions() throws {
        typealias Worker = ProcedureCaseCollisionWorker
        typealias Machine = Worker
        typealias Action = Worker.Action
        var machine = try Machine(configuredWith: .init())
        let actions: [Action] = [.begin, .procedure_Measure_done_2, .finish,
                                 .procedure_Measure_done, .Terminating, .Terminating_3]
        #expect(Set(Action.allCases) == Set(actions))
        #expect(Set(Action.allCases.map(\.rawValue)).count == actions.count)
        #expect(Action(rawValue: "Manual") == .procedure_Measure_done)
        #expect(Action(rawValue: "Terminating_2") == .Terminating)
        #expect(try actions.map { try machine.formalCall(for: $0).name } ==
                ["begin", "done", "finish", "Manual", "Terminating_2", "Terminating"])
        let checked = try CheckedTurn(machine: Machine.self, in: "ProcedureCaseCollisionFixtures.swift")
        let names = checked.exported.identifiers
        #expect(Dictionary(uniqueKeysWithValues: names.actions.map { ($0.key.text, $0.value) }) == [
            "begin": "begin", "done": "update", "finish": "finish",
            "Manual": "procedure_Measure_done", "Terminating_2": "Terminating"
        ])
        #expect(names.terminating?.text == "Terminating")
        #expect(Machine._inputNames == ["procedure_Measure_done": "Manual", "Terminating": "Terminating_2"])
        #expect(try Machine._systemFormalCall(for: .procedure_Measure_done).name == "Manual")
        #expect(try Machine._systemFormalCall(for: .Terminating).name == "Terminating_2")
        for action in [Action.procedure_Measure_done_2, .Terminating_3] {
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "\(action) is a step inside the model, not an input")) {
                _ = try Machine._systemFormalCall(for: action)
            }
        }

        let rows: [(action: Action, position: Worker.Position, value: Int)] = [
            (.begin, .update, 1), (.procedure_Measure_done_2, .finish, 2), (.finish, .finished, 3)
        ]
        for row in rows {
            #expect(try machine.enabledActions() == [row.action])
            let before = machine.snapshot
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "\(row.action) is a step inside the model, not an input")) {
                try machine.send(row.action)
            }
            #expect(machine.snapshot == before)
            try machine.step(row.action)
            #expect(machine.value == row.value)
            #expect(try machine._systemModel().position == row.position)
        }

        #expect(try Set(machine.enabledActions()) == [.procedure_Measure_done, .Terminating_3])
        let finished = machine.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "Terminating_3 is a step inside the model, not an input")) {
            try machine.send(.Terminating_3)
        }
        #expect(machine.snapshot == finished)
        try machine.step(.Terminating_3)
        #expect(machine.snapshot == finished)
        try machine.send(.procedure_Measure_done)
        #expect(machine.value == 4)
        #expect(try Set(machine.enabledActions()) == [.Terminating, .Terminating_3])
        try machine.send(.Terminating)
        #expect(machine.value == 5)
        #expect(try machine.enabledActions() == [.Terminating_3])
        let end = machine.snapshot
        try machine.step(.Terminating_3)
        #expect(machine.snapshot == end)
    }
}
