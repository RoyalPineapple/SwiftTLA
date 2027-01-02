import SwiftTLA
import Testing

struct ProcedureDonePositionTests {
    @Test func aProcedureStepNamedDoneDoesNotFinishItsCaller() throws {
        typealias Machine = DoneWorker
        var machine = try Machine(configuredWith: .init())
        let pc = try #require(TLAStateProjection.Token(validating: "position"))
        var locations: Set<TLAValue> = []

        func check(position: DoneWorker.Position, value: Int, action: Machine.Action) throws {
            #expect(try machine._systemModel().position == position)
            #expect(machine.value == value)
            #expect(machine._hasUnfinishedProcess == (position != .finished))
            #expect(try machine.enabledActions() == [action])
            let projection = try machine.formalProjection(of: machine.snapshot)
            guard let location = projection.value(for: pc) else {
                Issue.record("Expected a program counter at every step")
                return
            }
            #expect(locations.insert(location).inserted)
        }

        try check(position: .begin, value: 0, action: .begin)
        try machine.step(.begin)
        try check(position: .update, value: 1, action: .procedure_Measure_done)
        try machine.step(.procedure_Measure_done)
        try check(position: .finish, value: 2, action: .finish)
        try machine.step(.finish)
        try check(position: .finished, value: 3, action: .Terminating)

        let finished = machine.snapshot
        #expect(locations.count == 4)
        #expect(try machine.successor(for: .Terminating, matching: finished)?.snapshot == finished)
        try machine.step(.Terminating)
        #expect(machine.snapshot == finished)
    }
}
