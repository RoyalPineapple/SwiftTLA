@testable import CheckFixtures
import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLATesting
import SwiftTLAMacros
import Testing

struct NestedChangedBehaviorTests {
    private typealias Machine = ConfiguredBoundaryRoot.Interleaving
    private typealias Relay = ConfiguredBoundaryRelay.Interleaving

    /// The enclosing executable and its configuration are identical in all runs.
    /// Install a separately generated initial leaf with a new configuration at the
    /// existing physical member position. All scheduling and delivery remain real.
    private func start(debugLimit: Int, reply: Int) throws -> Machine {
        let root = try Machine.makeMachine()
        let relayIndex = try #require(ConfiguredBoundaryRoot._SwiftTLASystem.members.firstIndex { $0.role == "relay" })
        let relay = try root.snapshot.members[relayIndex].machine(as: Relay.self)
        let chimeIndex = try #require(ConfiguredBoundaryRelay._SwiftTLASystem.members.firstIndex { $0.role == "chime" })
        let chime = try ConfiguredBoundaryChime.makeMachine(configuration: .init(debugLimit: debugLimit, reply: reply))
        var installed = relay
        var receivers = installed.snapshot.members
        receivers[chimeIndex] = SystemMemberState(chime)
        try installed.snapshot.install(receivers)
        var changed = root
        var members = changed.snapshot.members
        members[relayIndex] = SystemMemberState(installed)
        try changed.snapshot.install(members)
        return changed
    }

    @Test("Restoring a bound relay preserves the nested FIFO and its installed receiver")
    func boundRelay() throws {
        let root = try start(debugLimit: 2, reply: 2)
        let beginnings = try root.steps()
        try #require(beginnings.count == 1)
        let sent = try beginnings[0].machine.steps()
        try #require(sent.count == 2)
        var choices: Set<Int> = []
        for step in sent {
            let model = try step.machine._systemModelForStep()
            guard case .bound(let relay, _) = model.$relay.binding,
                  case .bound(let chime, _) = relay.receiver.$chime.binding else {
                Issue.record("The nested receiver lost its installed driver")
                return
            }
            choices.insert(relay.receiver.debug)
            #expect(chime.receiver.debugLimit == 2 && chime.receiver.reply == 2)
            try #require(chime.inbox.pending.count == 1)
            let request = chime.inbox.pending[0]
            #expect(try ConfiguredBoundaryChime._deliveryAction(request.input) == .ring)
            let restored = try step.machine._systemStored(model)
            #expect(restored.snapshot == step.machine.snapshot)
            let chimes = try restored.steps()
            try #require(chimes.count == 3)
            for chime in chimes {
                let forwarded = try chime.machine.steps()
                try #require(forwarded.count == 1)
                let received = try forwarded[0].machine.steps()
                try #require(received.count == 1)
                let finished = received[0].machine
                #expect(try finished._systemModelForStep().answer == 2)
                #expect(try finished.steps().isEmpty)
            }
        }
        #expect(choices == [0, 1])
    }

    private func check(_ root: Machine, plan: LinkedSearch, request: CheckRequest<Machine>, expected: Int) throws {
        let concrete = try request.checkReport(initial: [root], maximumStates: 500)
        let reduced = try TurnReceipt.recording {
            try request.checkReport(initial: [root], maximumStates: 500, plan: plan)
        }
        let selection = try ClaimSelection<Machine>(model: request.name, selection: [])
        let report = try SwiftTLATesting.CheckReport(model: request.name, search: reduced, describedBy: root, claims: selection)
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
                // This child can have a different reply from the one declared by the root.
                // Replay the captured choices against the actual installed receiver.
                let witness = try #require(report.witnesses[ClaimSelection<Machine>.name(goal)])
                let turns = witness.steps.compactMap(\.turn)
                try #require(turns.count == trace.count)
                try request.verifyLinkedWitness(initial: [root], property: goal, turns: turns)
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
        // A genuine child state in the larger domain must never pass the old table.
        let first = try #require(expanded.steps().first)
        let sent = try #require(first.machine.steps().first)
        let replies = try sent.machine.steps()
        try #require(replies.count == 3)
        var outside = 0
        for reply in replies {
            let state = reply.machine.snapshot
            _ = try privateChange.key(state)
            do { _ = try cold.key(state) } catch LinkedPlanError.outsideDomain { outside += 1 }
        }
        #expect(outside == 1)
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
