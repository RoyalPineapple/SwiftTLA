import PortTestScope
import PortRegistry
import SwiftTLA
import Testing
import UpstreamPorts
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct CounterRefinementTests {
    @Test("Two outstanding reads allow a lost increment")
    func lostUpdate() throws {
        var machine = try #require(SplitCounterChecks.upstream.request.initialMachines().first)
        try machine.send(.read(process: 1))
        try machine.send(.read(process: 2))
        try machine.send(.write(process: 1))
        try machine.send(.write(process: 2))
        #expect(machine.state.counter == 1)
        #expect(try machine.successors().isEmpty)

        let split = try NativeScenarioRun(SplitCounterChecks.upstream.request, maximumStates: 100)
        try split.validateExpectations()
        guard case .violated = split.native.checks.properties["Refinement"] else {
            Issue.record("Expected a step that fails to implement the atomic increment")
            return
        }
    }

    @Test("The lock excludes the second reader until the first write")
    @MainActor
    func lockedIncrement() throws {
        var machine = try #require(LockedCounterChecks.upstream.request.initialMachines().first)
        try machine.send(.read(process: 1))
        #expect(try machine.successors().map { $0.0 } == [.write(process: 1)])
        try machine.send(.write(process: 1))
        try machine.send(.read(process: 2))
        try machine.send(.write(process: 2))
        #expect(machine.state.counter == 2)
        #expect(machine.state.lockOwner == 0)
        #expect(try machine.successors().isEmpty)

        let locked = try NativeScenarioRun(LockedCounterChecks.upstream.request, maximumStates: 100)
        #expect(Set(locked.native.checks.properties.keys) == ["Refinement", "RefinesBad"])
        try locked.validateExpectations()
        let atomic = try NativeScenarioRun(AtomicCounterChecks.upstream.request, maximumStates: 100)
        try atomic.validateExpectations()
    }
}
