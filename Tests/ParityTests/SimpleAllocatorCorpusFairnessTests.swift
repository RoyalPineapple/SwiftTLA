import UpstreamPorts
import PortRegistry
import SwiftTLA
import Testing
import UpstreamParity

struct SimpleAllocatorCorpusFairnessTests {
    @Test("An allocation obligation covers every possible grant to its client, and no other client")
    func allocationPerClient() throws {
        let simple = try #require(try SimpleAllocatorChecks.published.request.initialMachines().first)
        let strong = try simple.fairnessConditions().filter { $0.isStrong }
        #expect(strong.count == 3)
        let first = try #require(strong.first { $0.matches(.allocate(client: .c1, granted: [.r1])) })
        #expect(first.matches(.allocate(client: .c1, granted: [.r2])))
        #expect(!first.matches(.allocate(client: .c2, granted: [.r1])))

        let scheduled = try #require(try SchedulingAllocatorChecks.published.request.initialMachines().first)
        let obligations = try scheduled.fairnessConditions()
        #expect(obligations.count == 7)
        #expect(!obligations.contains { $0.isStrong })
        let grants = obligations.filter { $0.matches(.allocate(client: .c2, granted: [.r2])) }
        #expect(grants.count == 1)
        let second = try #require(grants.first)
        #expect(second.matches(.allocate(client: .c2, granted: [.r1, .r2])))
        #expect(!second.matches(.allocate(client: .c1, granted: [.r2])))
        #expect(obligations.filter { $0.matches(.schedule) }.count == 1)
    }

    @Test("A partial grant keeps the earlier client scheduled until the outstanding request is filled")
    func scheduledGrants() throws {
        var machine = try #require(try SchedulingAllocatorChecks.published.request.initialMachines().first)
        try machine.send(.request(client: .c1, requested: [.r1, .r2]))
        try machine.send(.schedule)
        try machine.send(.request(client: .c2, requested: [.r2]))
        try machine.send(.schedule)
        try machine.send(.allocate(client: .c1, granted: [.r1]))
        #expect(machine.state.sched == [.c1, .c2])
        let waiting = machine.snapshot
        // Every `#oneOf` index refuses: index 0 because `sched[0]` is c1, index 1 because c1 still waits for r2. `send`
        // picks the indices in a random order, and reports the reason of the check's first run, index 0's, whatever
        // that order was.
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "sched[index] == client does not hold")) { try machine.send(.allocate(client: .c2, granted: [.r2])) }
        #expect(machine.snapshot == waiting)
        try machine.send(.allocate(client: .c1, granted: [.r2]))
        #expect(machine.state.sched == [.c2])
        try machine.send(.giveBack(client: .c1, returned: [.r2]))
        try machine.send(.allocate(client: .c2, granted: [.r2]))
        #expect(machine.state.sched.isEmpty)
    }

    @Test("returning one of two held resources leaves the client's fair return outstanding")
    func returnAllHeldResources() throws {
        let scenario = try SimpleAllocatorChecks.published.request
        var machine = try #require(scenario.initialMachines().first)
        try machine.send(.request(client: .c1, requested: [.r1, .r2]))
        try machine.send(.allocate(client: .c1, granted: [.r1, .r2]))
        let before = machine.snapshot
        let obligations = try machine.fairnessConditions()
        let partial = SimpleAllocatorModel.Machine.Action.giveBack(client: .c1, returned: [.r1])
        let full = SimpleAllocatorModel.Machine.Action.giveBack(client: .c1, returned: [.r1, .r2])
        let returns = obligations.filter { !$0.isStrong && $0.matches(partial) }
        #expect(returns.count == 3)
        for (action, expected) in [(partial, 0), (full, 1)] {
            var after = machine
            try after.send(action)
            var progressed = 0
            for obligation in returns {
                let changes = try #require(obligation.changes)
                if try changes(before, after.snapshot) { progressed += 1 }
            }
            #expect(progressed == expected)
        }
    }
}
