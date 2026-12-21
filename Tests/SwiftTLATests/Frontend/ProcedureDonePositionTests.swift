import SwiftTLA
import SwiftTLAMacros
@TLAModel
struct DoneWorker {
    private(set) var value = 0
    @Process private static func run() async throws {
        try await begin()
        try await measure()
        try await finish()
    }
    @Step private mutating func begin() { value = 1 }
    @TLAName("Measure") private mutating func measure() async throws {
        try await update()
    }
    @TLAName("Done") @Step private mutating func update() { value = 2 }
    @Step private mutating func finish() { value = 3 }
}

import Testing

struct ProcedureDonePositionTests {
    @Test func aProcedureStepNamedDoneDoesNotFinishItsCaller() throws {
        typealias Machine = DoneWorker.Machine
        var machine = try Machine.makeMachine()
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        let stack = try #require(TLAStateProjection.Token(validating: "stack"))
        var locations: Set<TLAValue> = []

        func check(position: DoneWorker.Position, value: Int, action: Machine.Action, depth: Int) throws {
            #expect(try machine._systemModel().position == position)
            #expect(machine.state.value == value)
            #expect(machine._hasUnfinishedProcess == (position != .finished))
            #expect(try machine.enabledActions() == [action])
            let projection = try machine.formalProjection(of: machine.snapshot)
            let location = try #require(projection.value(for: pc))
            #expect(locations.insert(location).inserted)
            guard case .tuple(let frames)? = projection.value(for: stack) else {
                Issue.record("Expected the saved procedure frames")
                return
            }
            #expect(frames.count == depth)
        }

        try check(position: .begin, value: 0, action: .begin, depth: 0)
        try machine.step(.begin)
        try check(position: .update, value: 1, action: .procedure_Measure_Done, depth: 1)
        try machine.step(.procedure_Measure_Done)
        try check(position: .finish, value: 2, action: .finish, depth: 0)
        try machine.step(.finish)
        try check(position: .finished, value: 3, action: .Terminating, depth: 0)

        let finished = machine.snapshot
        #expect(locations.count == 4)
        #expect(try machine.successor(for: .Terminating, matching: finished)?.snapshot == finished)
        try machine.step(.Terminating)
        #expect(machine.snapshot == finished)
    }
}
