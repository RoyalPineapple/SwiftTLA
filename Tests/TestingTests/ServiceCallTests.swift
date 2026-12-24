@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct ServiceCallTests {
    struct Approving: ServicePayment.Services {
        func charge(_ cents: Int) async -> ServicePayment.Receipt { .approved }
    }

    struct Declining: ServicePayment.Services {
        func charge(_ cents: Int) async -> ServicePayment.Receipt { .declined }
    }

    @Test("A check tries every answer a service call allows")
    func checkTriesEveryAnswer() async throws {
        let report = try await #check(ServicePayment.self)
        #expect(report.claims["oneAnswer"] == .held, "\(report)")
        #expect(report.claims["canBePaid"] == .reached, "\(report)")
        #expect(report.claims["canBeDeclined"] == .reached, "\(report)")
        #expect(report.claims["answered"] == .held, "\(report)")
    }

    @Test("An actor takes the gateway's answer as the service call's step", arguments: [true, false])
    func actorAsksTheGateway(approving: Bool) async throws {
        let (said, outputs) = AsyncStream<ServicePayment.Said>.makeStream()
        let gateway: any ServicePayment.Services = approving ? Approving() : Declining()
        let actor = try await ServicePayment.Machine.Actor(services: gateway) { output, _, _ in outputs.yield(output) }
        try await actor.send(.pay)
        var iterator = said.makeAsyncIterator()
        #expect(await iterator.next() == (approving ? .paid : .declined))
        let model = try await actor.model
        #expect(model.paid == approving && model.declined == !approving && !model.paying)
    }

    struct InstantTimer: ServiceLock.Services {
        func wait(seconds: Int) async {}
    }

    @Test("A promised service call is answered: the lock always locks again")
    func fairServiceCall() async throws {
        let report = try await #check(ServiceLock.self)
        #expect(report.claims["locksAgain"] == .held, "\(report)")
    }

    @Test("Without @Fair the service may never reply, and the check says so")
    func unfairServiceCall() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(UnpromisedLock.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("UnpromisedLock violated locksAgain") }
        }
        #expect(report?.claims["locksAgain"] == .violated)
    }

    @Test("A service call that answers nothing waits for the gateway, then the process goes on")
    func timerRelocks() async throws {
        let actor = try await ServiceLock.Machine.Actor(services: InstantTimer())
        try await actor.send(.unlock)
        for _ in 0..<1_000 where try await !actor.model.locked { await Task.yield() }
        #expect(try await actor.model.locked)
    }

    @Test("A model that makes service calls has a gateway type, so Swift offers no actor initializer without `services:`")
    func gatewayIsRequired() {
        func makesServiceCalls<Machine: ServiceMachine>(_: Machine.Type) -> Bool { true }
        #expect(ServicePayment.Machine.Gateway.self == (any ServicePayment.Services).self)
        #expect(makesServiceCalls(ServicePayment.Machine.self))
    }

    struct SaysNo: NarrowedReply.Services {
        func ask() async -> NarrowedReply.Answer { .no }
    }

    @Test("A gateway's reply that the check never tried stops the actor")
    func replyOutsideTheDomainStops() async throws {
        let actor = try await NarrowedReply.Machine.Actor(services: SaysNo())
        var stopped = false
        for _ in 0..<1_000 where !stopped {
            await Task.yield()
            do { try await actor.settle() } catch MachineActorError.stopped(.failed(let reason)) {
                stopped = reason.contains("never tried")
            }
        }
        #expect(stopped)
    }
}
