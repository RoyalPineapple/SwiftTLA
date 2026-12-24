@testable import CheckFixtures
#if canImport(os)
import os
#else
import Synchronization
#endif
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

    /// Answers a library visit's requests and records each, in order.
    final class Shelves: LibraryVisit.Services, Sendable {
        #if canImport(os)
        private let asked = OSAllocatedUnfairLock(initialState: [String]())
        #else
        private let asked = Mutex([String]())
        #endif
        let open: Bool
        init(open: Bool) { self.open = open }
        func note(visit: Int) { record("note \(visit)") }
        func isOpen() -> Bool { record("open"); return open }
        func shelf(for genre: LibraryVisit.Genre) -> LibraryVisit.Shelf { record("shelf"); return .top }
        var calls: [String] { asked.withLock { $0 } }
        private func record(_ call: String) { asked.withLock { $0.append(call) } }
    }

    @Test("An actor asks its gateway once per request answered in place, inside the step", arguments: [true, false])
    func actorAnswersInPlace(open: Bool) async throws {
        let gateway = Shelves(open: open)
        let actor = try await LibraryVisit.Machine.Actor(services: gateway)
        try await actor.send(.visit)
        try await actor.send(.visit)
        let model = try await actor.model
        #expect(model.visits == 2 && model.found == open && !model.missed)
        #expect(gateway.calls == (open ? ["note 1", "open", "shelf", "note 2", "open", "shelf"] : ["note 1", "open", "note 2", "open"]))
    }

    @Test("A holder's check tries every reply its member's requests can get")
    func holderCheck() async throws {
        let report = try await #check(LibraryBranch.self)
        #expect(report.claims["canFind"] == .reached, "\(report)")
        #expect(report.claims["canMiss"] == .reached, "\(report)")
    }

    @Test("A holder started with the one gateway: its member asks it once per request, inside the holder's step")
    func holderAsksTheGateway() async throws {
        let gateway = Shelves(open: true)
        let actor = try await LibraryBranch.Machine.Actor(services: gateway)
        try await actor.send(.go)
        try await actor.send(.go)
        #expect(gateway.calls == ["note 1", "open", "shelf", "note 2", "open", "shelf"])
    }

    @Test("A holder keeps the value its owned member's action returns, in the same step, in a check and in an app")
    func memberValue() async throws {
        let report = try await #check(AdmittingHolder.self)
        #expect(report.claims["follows"] == .held, "\(report)")
        #expect(report.claims["reachesTwo"] == .reached, "\(report)")
        let actor = try await AdmittingHolder.Machine.Actor()
        try await actor.send(.step)
        try await actor.send(.step)
        let model = try await actor.model
        #expect(model.last == 2 && model.seen.count == 2)
    }

    /// The app's numbers, which no stand-in gives: 7, then 7 and 8.
    struct SevenNumbers: TicketDesk.Numbering {
        mutating func next() -> Int { 7 }
        func following() -> [Int] { [7, 8] }
    }

    @Test("A check answers a service with its stand-in: each state holds the stand-in's state")
    func standInCheck() async throws {
        let report = try await #check(TicketDesk.self)
        #expect(report.claims["small"] == .held, "\(report)")
        #expect(report.claims["lists"] == .held, "\(report)")
        #expect(report.claims["reachesThree"] == .reached, "\(report)")
        // Hand count: the stand-in's number 0 to 3, the last number taken equal to it, and the list last looked at.
        #expect(report.distinctStates == 17, "\(report)")
        // What holds, holds for the stand-in's replies, and the report says so.
        #expect(report.standIns == ["numbers answers as IssuedNumbers"], "\(report)")
        #expect(report.description.hasPrefix("TicketDesk held, assuming each service answers as its stand-in"), "\(report)")
    }

    @Test("An app asks its gateway, and never the stand-in: its replies may lie outside the check's assumption")
    func standInApp() async throws {
        let actor = try await TicketDesk.Machine.Actor(services: SevenNumbers())
        try await actor.send(.take)
        try await actor.send(.look)
        let model = try await actor.model
        #expect(model.last == 7 && model.after == [7, 8], "\(model.last) \(model.after)")
    }
}
