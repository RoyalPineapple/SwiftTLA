import Foundation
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

    @Test("A request answered inside an if arm, followed by another if, checks as TLC does: 4 states")
    func requestInAnArmBeforeAnotherIf() async throws {
        let report = try await #check(ShelfVisit.self)
        #expect(report.outcome == .held, "\(report)")
        #expect(report.distinctStates == 4, "\(report)")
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
        let actor = try await ServicePayment.Actor(services: gateway) { output, _, _ in outputs.yield(output) }
        try await actor.send(.pay)
        var iterator = said.makeAsyncIterator()
        #expect(await iterator.next() == (approving ? .paid : .declined))
        let model = try await actor.model
        #expect(model.paid == approving && model.declined == !approving && !model.paying)
    }

    @Test("A send without the required gateway fails before any actor or process work")
    func refusesMissingGateway() throws {
        func refuses<Model: ActorMachine>(_ initial: Model, _ action: Model.Action) throws {
            var model = initial
            let before = model.snapshot
            do {
                try model.send(action)
                Issue.record("Ran a service request without its gateway")
            } catch let error as ServiceWithoutGateway {
                #expect(error.call == String(describing: Model.self))
            }
            #expect(model.snapshot == before)
        }
        try refuses(ServiceLock(configuredWith: .init()), .unlock)
        try refuses(_CheckedSubject<LibraryBranch>(configuredWith: .init()), .go)
        try refuses(_CheckedSubject<LibraryNetwork>(configuredWith: .init()), .go)

        var plain = try _CheckedSubject<AdmittingHolder>(configuredWith: .init())
        try plain.send(.step)
        #expect(try plain._systemModel().last == 1)
    }

    @Test("Only a reached service step requires a gateway and the checker still sees the reply")
    func stepNeedsAWaitingProcess() throws {
        var before = try ServiceLock(configuredWith: .init())
        var waiting = before
        let calls = ServiceCalls()
        try MachineRun.run(&waiting, input: .unlock, services: calls) { _, _ in }
        let site = try #require(calls.takeQuestions().first?.site)
        let enabled = try waiting.enabledActions()
        try #require(enabled.count == 1)
        let reply = enabled[0]
        #expect(try !before.isEnabled(reply))
        do {
            try before.step(reply)
            Issue.record("Took a service step before reaching its call")
        } catch let error as GeneratedMachineError {
            guard case .noMatchingSuccessor = error else { throw error }
        }
        let pending = waiting.snapshot
        var generator = SystemRandomNumberGenerator()
        for seeded in [false, true] {
            do {
                if seeded { try waiting.step(reply, using: &generator) } else { try waiting.step(reply) }
                Issue.record("Took a synthetic timer reply in an application step")
            } catch let error as ServiceWithoutGateway {
                #expect(error.call == site)
            }
            #expect(waiting.snapshot == pending)
        }
        try waiting._step(reply)
        #expect(waiting.snapshot != pending)
    }

    @Test("A model that awaits a service runs on its struct: the turn waits for the answer, then uses it up")
    func awaitingModelRunsOnItsStruct() throws {
        let services = ServiceCalls()
        var machine = try ServiceLock(configuredWith: .init())
        var schedule = _TurnOrder()
        func run(_ input: ServiceLock.Action?) throws {
            try MachineRun.run(&machine, input: input, schedule: &schedule, services: services) { _, _ in }
        }
        try run(.unlock)
        let questions = services.takeQuestions()
        #expect(questions.count == 1 && schedule.execution.inputCommitted && schedule.execution.committed == 1)
        let site = try #require(questions.first?.site)
        #expect(try !machine._systemModel().locked)
        let question = try #require(questions.first)
        try #require(services.give((), for: question))
        try run(nil)
        #expect(try machine._systemModel().locked)
        // The answer was used up: the next unlock asks again.
        try run(.unlock)
        #expect(services.takeQuestions().map(\.site) == [site])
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
        let actor = try await ServiceLock.Actor(services: InstantTimer())
        try await actor.send(.unlock)
        for _ in 0..<1_000 where try await !actor.model.locked { await Task.yield() }
        #expect(try await actor.model.locked)
    }

    @Test("A model that makes service calls has a gateway type, so Swift offers no actor initializer without `services:`")
    func gatewayIsRequired() {
        func makesServiceCalls<Machine: ServiceMachine>(_: Machine.Type) -> Bool { true }
        #expect(ServicePayment.Gateway.self == (any ServicePayment.Services).self)
        #expect(makesServiceCalls(ServicePayment.self))
    }

    /// Answers a library visit's requests and records each, in order.
    final class Shelves: LibraryVisit.Services, Sendable {
        #if canImport(os)
        private let asked = OSAllocatedUnfairLock(initialState: [String]())
        #else
        private let asked = Mutex([String]())
        #endif
        let open: Bool
        let onNote: @Sendable () -> Void

        init(open: Bool, onNote: @escaping @Sendable () -> Void = {}) {
            self.open = open
            self.onNote = onNote
        }

        func note(visit: Int) {
            record("note \(visit)")
            onNote()
        }
        func isOpen() -> Bool { record("open"); return open }
        func shelf(for genre: LibraryVisit.Genre) -> LibraryVisit.Shelf { record("shelf"); return .top }
        var calls: [String] { asked.withLock { $0 } }
        private func record(_ call: String) { asked.withLock { $0.append(call) } }
    }

    @Test("An actor asks its gateway once per request answered in place, inside the step", arguments: [true, false])
    func actorAnswersInPlace(open: Bool) async throws {
        let gateway = Shelves(open: open)
        let actor = try await LibraryVisit.Actor(services: gateway)
        try await actor.send(.visit)
        try await actor.send(.visit)
        let model = try await actor.model
        #expect(model.visits == 2 && model.found == open && !model.missed)
        #expect(model._swiftTLAConnected_library == nil)
        #expect(gateway.calls == (open ? ["note 1", "open", "shelf", "note 2", "open", "shelf"] : ["note 1", "open", "note 2", "open"]))
    }

    @Test("A holder's check tries every reply its member's requests can get")
    func holderCheck() async throws {
        let report = try await #check(LibraryBranch.self)
        #expect(report.claims["canFind"] == .reached, "\(report)")
        #expect(report.claims["canMiss"] == .reached, "\(report)")
    }

    @Test("A holder asks its gateway once per synchronous request and publishes only checked service views", arguments: [false, true])
    func holderAsksTheGateway(open: Bool) async throws {
        let gateway = Shelves(open: open)
        let actor = try await LibraryBranch.Actor(services: gateway)
        try await actor.send(.go)
        try await actor.send(.go)
        let state = try await actor.model
        #expect(state.visit.visits == 2 && state.visit.found == open && !state.visit.missed)
        #expect(state.visit._swiftTLAConnected_library == nil)
        #expect(gateway.calls == (open ? ["note 1", "open", "shelf", "note 2", "open", "shelf"] : ["note 1", "open", "note 2", "open"]))
    }

    @Test("A sender, linked receiver and its process borrow one gateway without publishing it", arguments: [false, true])
    func mountedLibrary(open: Bool) throws {
        let gateway = Shelves(open: open) {
            // The network runs in strict mode. Its gateway is free to run a
            // different model with a choice and retry that model's refused arm.
            var guest = BlockedRoll()
            do {
                try guest.step(.roll)
                #expect(guest.value == 1 || guest.value == 3)
            } catch {
                Issue.record(error)
            }
        }
        let services = ServiceCalls(gateway: gateway)
        var machine = try _CheckedSubject<LibraryNetwork>(configuredWith: .init())
        let box = try #require(LibraryNetwork._SwiftTLASystem.members.firstIndex { $0.role == "annex" })
        var schedule = _TurnOrder()
        var seen: [Int] = []
        try MachineRun.run(&machine, input: .go, schedule: &schedule, services: services, everyStep: true) { _, value in
            let local = try value._systemModelForStep().local
            let member = try value.snapshot.members[box].machine(as: _CheckedSubject<LibraryAnnex>.self)
            let annex = try member._systemModelForStep()
            #expect(local._swiftTLAConnected_library == nil && annex.reader._swiftTLAConnected_library == nil)
            #expect(local.visits == 1 && local.found == open && !local.missed)
            #expect(annex.pending == (annex.reader.visits == 1))
            #expect(annex.reader.found == (open && annex.reader.visits > 0) && !annex.reader.missed)
            seen.append(annex.reader.visits)
        }
        #expect(schedule.execution.inputCommitted && schedule.execution.committed == 2 && seen == [0, 1, 2])
        let first = open ? ["note 1", "open", "shelf"] : ["note 1", "open"]
        #expect(gateway.calls == first + first + (open ? ["note 2", "open", "shelf"] : ["note 2", "open"]))
    }

    @Test("An incompatible gateway fails before a network action can commit")
    func wrongGateway() throws {
        var machine = try _CheckedSubject<LibraryNetwork>(configuredWith: .init())
        let original = machine.snapshot
        var schedule = _TurnOrder()
        let error = ModelCompositionError.wrongType(site: "service gateway for \(String(reflecting: LibraryVisit.self))",
                                                 expected: String(reflecting: (any LibraryVisit.Library).self),
                                                 actual: String(reflecting: InstantTimer.self))
        #expect(throws: error) {
            try MachineRun.run(&machine, input: .go, schedule: &schedule, services: ServiceCalls(gateway: InstantTimer())) { _, _ in }
        }
        #expect(machine.snapshot == original && !schedule.execution.hasCommitted)
    }

    @Test("A holder keeps the value its owned member's action returns, in the same step, in a check and in an app")
    func memberValue() async throws {
        let report = try await #check(AdmittingHolder.self)
        #expect(report.claims["follows"] == .held, "\(report)")
        #expect(report.claims["reachesTwo"] == .reached, "\(report)")
        let actor = try await AdmittingHolder.Actor()
        try await actor.send(.step)
        try await actor.send(.step)
        let model = try await actor.model
        #expect(model.last == 2 && model.seen.count == 2)
    }

    @Test("A request's argument that traps crashes the check, at the step where Swift traps")
    func trappingArgument() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(TrappingRequestArgument.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("TrappingRequestArgument crashed in action visit") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("expected a crash, got \(String(describing: report?.outcome))")
            return
        }
        #expect(crash.during == "action visit", "\(String(describing: report))")
        #expect(report?.trace?.steps.last?.state["visits"] == "1", "\(String(describing: report))")
    }

    struct SaysNo: NarrowedReply.Services {
        func ask() async -> NarrowedReply.Answer { .no }
    }

    @Test("A check tries every case the reply's enum declares, whatever a hand-written `allCases` says")
    func checkTriesEveryDeclaredCase() async throws {
        let report = try await #check(NarrowedReply.self)
        #expect(report.claims["canHearNo"] == .reached, "\(report)")
    }

    @Test("So the app may take any declared case: the gateway's `.no` is a reply the check tried")
    func appTakesADeclaredCase() async throws {
        let actor = try await NarrowedReply.Actor(services: SaysNo())
        for _ in 0..<1_000 where try await !actor.model.heardNo { await Task.yield() }
        #expect(try await actor.model.heardNo)
    }
}

/// The hand-written `allCases` of `NarrowedReply.Answer` (Tests/CheckFixtures/ServiceCallFixtures.swift), outside the
/// gate-recorded target that declares the model, where the gate would refuse it.
extension NarrowedReply.Answer {
    static var allCases: [Self] { [.yes] }
}
