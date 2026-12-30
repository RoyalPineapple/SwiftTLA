@_spi(Checking) @testable import SwiftTLA
import Testing

struct MixedOwnedChoiceTests {
    @Test func aRawSiteRetainsTheSilentBindingBesideItsMovingSibling() throws {
        var pending = MixedHolder()
        pending.start(moving: true)
        let machine = try _CheckedSubject<MixedHolder>(configuredWith: .init())._systemStored(pending)
        let outcomes = try machine.siteBindings(1)
        try #require(outcomes.count == 2)
        #expect(outcomes.allSatisfy { $0.requests.isEmpty })
        #expect(outcomes[0].action == outcomes[1].action)
        let silent = outcomes.filter { $0.member.snapshot == machine.snapshot }
        let moving = outcomes.filter { $0.member.snapshot != machine.snapshot }
        try #require(silent.count == 1 && moving.count == 1)
        #expect(try silent[0].member._systemModelForStep().child.phase == 1)
        #expect(try moving[0].member._systemModelForStep().child.phase == 2)
        #expect(try machine.isEnabled(.cancel))
        let visible = try machine.successors()
        var visibleSteps = 0
        try machine.visitSite(1, on: machine.row, for: nil, services: nil) { event in
            guard case .step(let step) = event, step.visible else { return true }
            visibleSteps += 1
            #expect(step.successor.snapshot == moving[0].member.snapshot)
            return true
        }
        let inputs = try machine.inputCandidates()
        #expect(visible.map(\.action) == inputs + [moving[0].action])
        #expect(visible.last?.machine.snapshot == moving[0].member.snapshot)
        #expect(visibleSteps == 1)
    }

    private struct Seed: RandomNumberGenerator {
        var seed: UInt64
        mutating func next() -> UInt64 { seed }
    }

    @Test(arguments: [false, true])
    func aProbeSeesEveryMovingAlternativeWithoutConsumingThePicker(_ moving: Bool) throws {
        var pending = MixedHolder()
        pending.start(moving: moving)
        let machine = try _CheckedSubject<MixedHolder>(configuredWith: .init())._systemStored(pending)
        let allowed = try machine.isEnabled(.cancel)
        #expect(allowed)
        let candidates = try machine.inputCandidates()
        let enabled = try machine.enabledActions()
        #expect(candidates.contains(.cancel))
        #expect(enabled.contains(.cancel) == allowed)
        var offered = 0
        try machine.visitLive(.cancel, inputOnly: true) { _ in offered += 1; return true }
        #expect(offered == (allowed ? 1 : 0))
        #expect(enabled.allSatisfy { candidates.contains($0) })
        let roster = TurnRoster(pending, fixed: MixedHolder._fixedTurns)
        try #require(roster.count == 1)
        var bindings: [[Int]] = []
        let available = try roster.canMove(at: 1, on: pending) { model, turn, choices in
            let moved = try model._take(turn, includeStutters: false, services: nil, choices: choices, assertions: nil)
            // Recording is available only for exhaustive attempts, never for a live or strict picker.
            let binding = try #require(choices.recorded(inside: 1))
            bindings.append(binding.taken)
            return moved
        }
        #expect(bindings == [[0], [1]])
        #expect(available == moving)
        #expect(pending.child.phase == 1)
    }

    @Test(arguments: [false, true])
    func aStrictDeliveryRejectsTheChoiceBeforeSelectingAMove(_ moving: Bool) throws {
        var machine = try _CheckedSubject<QueuedOffer>(configuredWith: .init())
        let inbox = try #require(machine.wires.first { $0.carried != nil })
        var schedule = _TurnOrder()
        #expect(throws: GeneratedMachineError.ambiguousAction) {
            try MachineRun.run(&machine, input: .begin(moving: moving), schedule: &schedule) { _, _ in }
        }
        let child: MixedOffer = try machine.snapshot.models.model(inbox.linkedMember, as: MixedOffer.self)
        #expect(child.phase == 1 && child.mayFinish == moving)
        #expect(schedule.execution.inputCommitted && schedule.execution.committed == 1)
    }

    @Test(arguments: [false, true])
    func queuedOfferCommitsOnlyAMovingBinding(_ moving: Bool) throws {
        typealias Owner = _CheckedSubject<QueuedOffer>
        let start = try Owner(configuredWith: .init())
        let inbox = try #require(start.wires.first { $0.carried != nil })
        for seed in UInt64(0)..<8 {
            var random = Seed(seed: seed)
            let live = ChoicePicker(using: &random)
            let reference = ChoicePicker(using: &random)
            var machine = start
            var schedule = _TurnOrder()
            try MachineRun.run(&machine, input: .begin(moving: moving), schedule: &schedule, picking: live) { _, _ in }
            let child: MixedOffer = try machine.snapshot.models.model(inbox.linkedMember, as: MixedOffer.self)
            #expect(child.phase == (moving ? 2 : 1))
            #expect(schedule.execution.inputCommitted && schedule.execution.committed == (moving ? 2 : 1))
            if moving { _ = reference.shuffled(2) }
            #expect(live.index(below: 1_000_000) == reference.index(below: 1_000_000))
        }
    }

    @Test(arguments: [false, true])
    func cancelPrecedesBothSilentAndMovingSiblings(_ moving: Bool) throws {
        var pending = MixedHolder()
        pending.start(moving: moving)
        let start = try _CheckedSubject<MixedHolder>(configuredWith: .init())._systemStored(pending)
        for seed in UInt64(0)..<8 {
            var random = Seed(seed: seed)
            var machine = start
            try machine.send(.cancel, using: &random)
            #expect(try machine._liveState.child.phase == 0)
            let after = machine.snapshot
            do {
                try machine.send(.cancel, using: &random)
                Issue.record("A second cancellation must fail its phase guard")
            } catch let error as GeneratedMachineError {
                guard case .noMatchingSuccessor = error else { throw error }
            }
            #expect(machine.snapshot == after)
        }
    }
}
