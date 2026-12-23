import Foundation
@testable import SwiftTLA
@testable import SwiftTLATesting
import SwiftTLAMacros
import Testing


@TLAModel
struct ConfiguredBoundaryChime {
    @Outputs enum Output: Hashable, Sendable { case counted(value: Int) }

    let debugLimit: Int
    let reply: Int
    private(set) var rang = false
    private(set) var debug = 0

    @Action mutating func ring() throws {
        try #when(!rang)
        let bit = try #oneOf(0...debugLimit)
        debug = bit
        rang = true
        outputs.counted(value: reply)
    }
}

@TLAModel
struct ConfiguredBoundaryRelay {
    @Outputs enum Output: Hashable, Sendable { case counted(value: Int) }

    @Linked var chime = ConfiguredBoundaryChime(debugLimit: 1, reply: 1)
    private(set) var started = false
    private(set) var debug = 0

    @Action mutating func begin() throws {
        try #when(!started)
        let bit = try #oneOf(0...1)
        debug = bit
        started = true
        try $chime.send(.ring)
    }

    @Outputs(of: \Self.$chime)
    private mutating func receive(_ reply: ConfiguredBoundaryChime.Output) {
        switch reply {
        case .counted(let value): outputs.counted(value: value)
        }
    }
}

@TLAModel
struct ConfiguredBoundaryRoot {
    @Linked var relay = ConfiguredBoundaryRelay()
    private(set) var started = false
    private(set) var answer = 0

    @Action mutating func begin() throws {
        try #when(!started)
        started = true
        try $relay.send(.begin)
    }

    @Outputs(of: \Self.$relay)
    private mutating func receive(_ reply: ConfiguredBoundaryRelay.Output) {
        switch reply {
        case .counted(let value): answer = value
        }
    }

    @Reachable var firstReply: Bool { answer == 1 }
    @Reachable var secondReply: Bool { answer == 2 }
}

struct NestedChangedBehaviorTests {
    private typealias Machine = ConfiguredBoundaryRoot.Machine
    private typealias Relay = ConfiguredBoundaryRelay.Machine

    /// The enclosing executable and its configuration are identical in all runs.
    /// Install a separately generated initial leaf with a new configuration at the
    /// existing physical member position. All scheduling and delivery remain real.
    private func start(debugLimit: Int, reply: Int) throws -> Machine {
        let root = try Machine.makeMachine()
        let relayIndex = try #require(ConfiguredBoundaryRoot._SwiftTLASystem.members.firstIndex { $0.role == "relay" })
        let relay = try root.snapshot.members[relayIndex].machine(as: Relay.self)
        let chimeIndex = try #require(ConfiguredBoundaryRelay._SwiftTLASystem.members.firstIndex { $0.role == "chime" })
        let chime = try ConfiguredBoundaryChime.Machine.makeMachine(configuration: .init(debugLimit: debugLimit, reply: reply))
        var local = relay.snapshot.members
        local[chimeIndex] = SystemMemberState(chime)
        let installed = Relay(members: local, queues: relay.snapshot.queues, configuration: relay.snapshot.configuration)
        var members = root.snapshot.members
        members[relayIndex] = SystemMemberState(installed)
        return Machine(members: members, queues: root.snapshot.queues, configuration: root.snapshot.configuration)
    }

    private func check(_ root: Machine, plan: LinkedSearch, request: CheckRequest<Machine>, expected: Int) throws {
        let concrete = try request.checkReport(initial: [root], maximumStates: 500)
        let reduced = try request.checkReport(initial: [root], maximumStates: 500, plan: plan)
        guard case .exhausted(let full) = concrete.outcome,
              case .exhausted(let small) = reduced.outcome else {
            Issue.record("Both root searches must exhaust")
            return
        }
        let fullKeys = try Set(full.states.map(plan.key))
        let smallKeys = try Set(small.states.map(plan.key))
        #expect(fullKeys == smallKeys)
        #expect(small.states.count < full.states.count)
        let first = try #require(Machine.Property.allCases.first { Machine.formalPropertyNames[$0] == "firstReply" })
        let second = try #require(Machine.Property.allCases.first { Machine.formalPropertyNames[$0] == "secondReply" })
        let goals = [first, second]
        for (index, goal) in goals.enumerated() {
            #expect(concrete.propertyResults[goal]?.observed == reduced.propertyResults[goal]?.observed)
            if index + 1 == expected {
                guard case .reached(let snapshot) = small.reachabilityResults[goal] else {
                    Issue.record("The selected reply must be reachable")
                    continue
                }
                let trace = try small.trace(to: snapshot)
                // Use the ordinary replay control and actual generated outcome dispatch
                // with the supplied typed start. SystemReplay's public initializer
                // reconstructs only declared scenario starts.
                var replayed = root
                try replayed.replaySteps(configuration: root, count: trace.count, hasCommand: { $0 > 0 },
                    action: { _, index in trace[index].action }, applying: { machine, action, index in
                        let outcomes = try machine.turnOutcomes(action, inputOnly: false)
                        let matches = outcomes.filter { $0.machine.snapshot == trace[index].state }
                        let outcome = try MachineRun<Machine>.only(matches)
                        machine = outcome.machine
                    }, matches: { machine, _, _, index in machine.snapshot == trace[index].state })
                let matched = try replayed.matchedReachabilityProperties(checking: [goal])
                #expect(matched.contains(goal))
                #expect(trace.count == 6)
            } else {
                #expect(small.reachabilityResults[goal] == .unreachable)
            }
        }
    }

    @Test("Changing private state keeps a relay cache hit; changing an equally sized reply boundary invalidates it")
    func changedChildConfiguration() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let selected = Set(Machine.Property.allCases)
        let limit = 1_000_000
        let request = CheckRequest<Machine>("ConfiguredBoundaryRoot", checking: selected, deadlock: nil)

        let original = try start(debugLimit: 1, reply: 1)
        let cold = try request.linkedSearch(initial: [original], maximumStates: limit, storage: storage)
        #expect(cold.roles.map(\.name) == ["relay.chime", "relay"])
        #expect(cold.analyses == 2)
        #expect(cold.roles.first?.states == 3 && cold.roles.first?.classes == 2)
        let receipts = cold.roles.compactMap(\.reduction)
        try #require(receipts.count == 2)
        #expect(receipts.allSatisfy { $0.built && !$0.loaded && $0.partitioned })
        try #require(receipts.allSatisfy { $0.handle != nil && $0.behavior != nil })
        try check(original, plan: cold, request: request, expected: 1)

        let expanded = try start(debugLimit: 2, reply: 1)
        let privateChange = try request.linkedSearch(initial: [expanded], maximumStates: limit, storage: storage)
        let privateReceipts = privateChange.roles.compactMap(\.reduction)
        try #require(privateReceipts.count == 2)
        #expect(privateChange.analyses == 1 && privateChange.discoveryStates == 4)
        #expect(privateChange.roles.first?.states == 4 && privateChange.roles.first?.classes == 2)
        #expect(privateReceipts[0].built && !privateReceipts[0].loaded)
        #expect(privateReceipts[0].handle != receipts[0].handle && privateReceipts[0].behavior == receipts[0].behavior)
        #expect(privateReceipts[1].loaded && !privateReceipts[1].built && !privateReceipts[1].partitioned)
        #expect(privateReceipts[1].handle == receipts[1].handle && privateReceipts[1].behavior == receipts[1].behavior)
        try check(expanded, plan: privateChange, request: request, expected: 1)

        let changed = try start(debugLimit: 2, reply: 2)
        let replyChange = try request.linkedSearch(initial: [changed], maximumStates: limit, storage: storage)
        let changedReceipts = replyChange.roles.compactMap(\.reduction)
        try #require(changedReceipts.count == 2)
        #expect(replyChange.analyses == 2)
        #expect(replyChange.roles.map(\.classes) == privateChange.roles.map(\.classes))
        #expect(changedReceipts.allSatisfy { $0.built && !$0.loaded && $0.partitioned })
        for (prior, current) in zip(privateReceipts, changedReceipts) {
            #expect(current.handle != prior.handle && current.behavior != prior.behavior)
        }
        try check(changed, plan: replyChange, request: request, expected: 2)
    }
}
