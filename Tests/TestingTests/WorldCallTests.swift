@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct WorldCallTests {
    struct Approving: WorldPayment.Machine.World {
        func charge(_ cents: Int) async -> WorldPayment.Charge { .approved }
    }

    struct Declining: WorldPayment.Machine.World {
        func charge(_ cents: Int) async -> WorldPayment.Charge { .declined }
    }

    @Test("A check tries every answer a world call allows")
    func checkTriesEveryAnswer() async throws {
        let report = try await #check(WorldPayment.self)
        #expect(report.claims["paidIsFinal"] == .held, "\(report)")
        #expect(report.claims["canBePaid"] == .reached, "\(report)")
        #expect(report.claims["canBeDeclined"] == .reached, "\(report)")
        #expect(report.claims["answered"] == .held, "\(report)")
    }

    @Test("An actor takes the gateway's answer as the world call's step", arguments: [true, false])
    func actorAsksTheGateway(approving: Bool) async throws {
        let (said, outputs) = AsyncStream<WorldPayment.Said>.makeStream()
        let gateway: any WorldPayment.Machine.World = approving ? Approving() : Declining()
        let actor = try await WorldPayment.Machine.Actor(world: gateway) { output, _, _ in outputs.yield(output) }
        try await actor.send(.pay)
        var iterator = said.makeAsyncIterator()
        #expect(await iterator.next() == (approving ? .paid : .declined))
        let model = try await actor.model
        #expect(model.paid == approving && model.declined == !approving && !model.paying)
    }

    struct InstantTimer: WorldLock.Machine.World {
        func wait(seconds: Int) async {}
    }

    @Test("A promised world call is answered: the lock always locks again")
    func fairWorldCall() async throws {
        let report = try await #check(WorldLock.self)
        #expect(report.claims["locksAgain"] == .held, "\(report)")
    }

    @Test("Without @Fair the world may never answer, and the check says so")
    func unfairWorldCall() async throws {
        let report = try await #check(UnpromisedLock.self)
        #expect(report.claims["locksAgain"] == .violated, "\(report)")
    }

    @Test("A world call that answers nothing waits for the gateway, then the process goes on")
    func timerRelocks() async throws {
        let actor = try await WorldLock.Machine.Actor(world: InstantTimer())
        try await actor.send(.unlock)
        for _ in 0..<1_000 where try await !actor.model.locked { await Task.yield() }
        #expect(try await actor.model.locked)
    }

    @Test("A model that makes world calls does not start without a gateway")
    func noGateway() async throws {
        await #expect(throws: MachineActorError.noWorld) {
            _ = try await WorldPayment.Machine.Actor(machine: WorldPayment.Machine.makeMachine(), handler: nil)
        }
    }
}
