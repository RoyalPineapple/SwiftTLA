import UpstreamPorts
import PortRegistry
import Testing
import SwiftTLA
import UpstreamParity

struct PetersonCorpusExecutionTests {
    @Test("the turn holder advances when both Peterson processes are waiting")
    func turnBreaksContention() throws {
        var machine = try PetersonModel.Machine.makeMachine()
        for process in 1...2 {
            try machine.step(.noncriticalSection(process: process))
            try machine.step(.raiseInterestFlag(process: process))
            try machine.step(.giveOtherProcessPriority(process: process))
        }
        #expect(machine.state.turn == 1)
        #expect(try machine.isEnabled(.awaitPermissionToEnter(process: 1)))
        #expect(try !machine.isEnabled(.awaitPermissionToEnter(process: 2)))
        try machine.step(.awaitPermissionToEnter(process: 1))
        #expect(try machine.isEnabled(.criticalSection(process: 1)))
    }

    @Test("Peterson native exploration covers the complete graph without deadlock")
    func nativeExplorationCoversCompleteGraph() throws {
        let scenarios = PetersonChecks.scenarios.map(\.request)
        let published = try #require(scenarios.first { $0.name == "published" })
        let safety = try #require(scenarios.first { $0.name == "safety" })
        #expect(safety.checking.properties == [.TypeOK, .Inv])
        let native = try published.explore(maximumStates: 1_000)
        #expect(native.transitions.count == 42)
        let generated = native.initialStates.count + native.transitions.values.reduce(0) { $0 + $1.count }
        #expect(generated == 77)
        #expect(try native.transitions.keys.map { try native.trace(to: $0).count }.max() == 11)
        #expect(native.checking.properties == [.TypeOK, .Inv, .LSpec])
        #expect(native.refinementFailures.isEmpty)
        #expect(native.safetyViolations.isEmpty)
        #expect(native.deadlockedStates.isEmpty)
    }
}
