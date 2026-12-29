@_spi(Checking) @testable import SwiftTLA
import Testing

struct MixedOwnedChoiceTests {
    @Test func aRawSiteRetainsTheSilentBindingBesideItsMovingSibling() throws {
        var pending = MixedHolder()
        pending.start(moving: true)
        let machine = try MixedHolder.Interleaving.makeMachine()._systemStored(pending)
        let outcomes = try machine.siteBindings(1)
        try #require(outcomes.count == 2)
        #expect(outcomes.allSatisfy { $0.requests.isEmpty })
        #expect(outcomes[0].action == outcomes[1].action)
        let silent = outcomes.filter { $0.member.snapshot == machine.snapshot }
        let moving = outcomes.filter { $0.member.snapshot != machine.snapshot }
        try #require(silent.count == 1 && moving.count == 1)
        #expect(try silent[0].member._systemModelForStep().child.phase == 1)
        #expect(try moving[0].member._systemModelForStep().child.phase == 2)
        #expect(try !machine.isEnabled(.cancel))
        let visible = try machine.successors()
        let live = try machine._liveInsideOutcomes(1)
        #expect(visible.map(\.action) == [moving[0].action])
        #expect(visible.map { $0.machine.snapshot } == [moving[0].member.snapshot])
        #expect(live.map { $0.machine.snapshot } == [moving[0].member.snapshot])
    }

    private struct Seed: RandomNumberGenerator {
        var seed: UInt64
        mutating func next() -> UInt64 { seed }
    }

    @Test(arguments: [false, true])
    func aProbeSeesEveryMovingAlternativeWithoutConsumingThePicker(_ moving: Bool) throws {
        var pending = MixedHolder()
        pending.start(moving: moving)
        let machine = try MixedHolder.Interleaving.makeMachine()._systemStored(pending)
        let allowed = try machine.isEnabled(.cancel)
        #expect(allowed == !moving)
        let candidates = try machine.inputCandidates()
        let enabled = try machine.enabledActions()
        #expect(candidates.contains(.cancel))
        #expect(enabled.contains(.cancel) == allowed)
        #expect(try machine._liveInputOutcomes(.cancel).isEmpty == !allowed)
        #expect(try machine._liveInputWaitsForQuiet(.cancel))
        #expect(enabled.allSatisfy { candidates.contains($0) })
        let run = _ModelRun(model: pending)
        let turns = pending._turnList.filter(MixedHolder._holdsActions)
        try #require(turns.count == 1)
        for seed in UInt64(0)..<8 {
            var random = Seed(seed: seed)
            let live = ChoicePicker(using: &random)
            let untouched = ChoicePicker(using: &random)
            let quiet = try ChoicePicker.$current.withValue(live) { try run.isQuiet(turns) }
            #expect(quiet == !moving)
            #expect(live.index(below: 1_000_000) == untouched.index(below: 1_000_000))
        }
    }

    @Test(arguments: [false, true])
    func runDoesNotAdmitCancelBySamplingASilentSibling(_ moving: Bool) throws {
        var pending = MixedHolder()
        pending.start(moving: moving)
        let start = try MixedHolder.Interleaving.makeMachine()._systemStored(pending)
        for seed in UInt64(0)..<8 {
            var random = Seed(seed: seed)
            var machine = start
            do {
                _ = try machine.send(.cancel, using: &random)
                #expect(!moving)
            } catch GeneratedMachineError.noMatchingSuccessor {
                #expect(moving)
            }
            #expect(try machine._liveState.child.phase == (moving ? 2 : 0))
        }
    }
}
