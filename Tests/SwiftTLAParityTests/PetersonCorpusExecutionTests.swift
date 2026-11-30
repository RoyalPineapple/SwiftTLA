import Testing
import SwiftTLA
import UpstreamParity

struct PetersonCorpusExecutionTests {
    @Test("the turn holder advances when both Peterson processes are waiting")
    func turnBreaksContention() throws {
        var machine = try PetersonModel.makeMachine()
        for process in PetersonModel.Process.allCases {
            try machine.send(.noncriticalSection(process: process))
            try machine.send(.raiseInterestFlag(process: process))
            try machine.send(.giveOtherProcessPriority(process: process))
        }
        #expect(machine.state.turn == .one)
        #expect(try machine.isEnabled(.awaitPermissionToEnter(process: .one)))
        #expect(try !machine.isEnabled(.awaitPermissionToEnter(process: .two)))
        try machine.send(.awaitPermissionToEnter(process: .one))
        #expect(try machine.isEnabled(.criticalSection(process: .one)))
    }

    @Test("Peterson native exploration preserves the complete formal graph without deadlock")
    func nativeGraphMatchesFormalGraph() throws {
        let scenarios = try PetersonModel.validationScenarios()
        let published = try #require(scenarios.first { $0.name == "published" })
        let safety = try #require(scenarios.first { $0.name == "safety" })
        #expect(safety.checking.properties == [.TypeOK, .Inv])
        let native = try published.explore(maximumStates: 1_000)
        #expect(native.transitions.count == Example.petersonTwoProcess.expectedDistinct)
        let generated = native.initialStates.count + native.transitions.values.reduce(0) { $0 + $1.count }
        #expect(generated == 77)
        #expect(try native.transitions.keys.map { try native.trace(to: $0).count }.max() == 11)
        #expect(native.checking.properties == [.TypeOK, .Inv, .LSpec])
        #expect(native.refinementFailures.isEmpty)
        #expect(native.safetyViolations.isEmpty)
        #expect(native.deadlockedStates.isEmpty)
        let compilation = try PetersonModel.spec.compile()
        let formal = try ModelChecker(compilation: compilation,
            configuration: .init(maximumStateLimit: 1_000, symmetryReduction: .disabled)).explore()
        #expect(formal.isComplete)
        guard case .ok = formal.outcome else {
            Issue.record("Formal Peterson exploration found a checking violation")
            return
        }
        #expect(try CanonicalGraph(native) == FormalGraphExporter().export(formal).graph)
    }
}
