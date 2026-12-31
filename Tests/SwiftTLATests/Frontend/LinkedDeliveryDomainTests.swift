import SwiftTLACheckedModel
import Testing
@testable import CheckFixtures
@testable import SwiftTLA

struct LinkedDeliveryDomainTests {
    @Test func onlyExternalOffersUseTheServiceDomain() throws {
        let receiver = try DomainRestrictedService(configuredWith: .init())
        #expect(try receiver.enabledActions() == [.consume(amount: 2), .consume(amount: 3), .consume(amount: 4)])
        #expect(try receiver.successors(for: .consume(amount: 5)).isEmpty)

        let checked = try checkedFixture("../CheckFixtures/LinkedDeliveryDomainFixtures.swift")
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let service = try #require(checked.models.first { $0.name.swift == "DomainRestrictedService" })
        let parameter = try #require(service.actions.first?.parameters.first)
        guard case .members(let expected) = parameter.domain else {
            Issue.record("Expected the authored 2...4 input domain")
            return
        }
        let caller = try #require(checked.models.first { $0.name.swift == "DomainRestrictedCaller" })
        let receive = try #require(caller.actions.first { $0.name.tla == "endpoint_receive" })
        let queuedArgument = try #require(receive.body.compactMap { statement -> LocalID? in
            guard case .local(let local, let value, _) = statement, case .caseField(_, 0, 0) = value.kind else { return nil }
            return local
        }.first)
        // Delivery binds the already posted argument. Only the external operation enumerates @In.
        #expect(!receive.body.contains { statement in
            guard case .when(let condition, _) = statement, case .apply(.setContains, let operands) = condition.kind,
                  operands.count == 2, operands[0].kind == expected.kind,
                  case .local(let local) = operands[1].kind else { return false }
            return local == queuedArgument
        })
    }

    @Test func aPostedFiveReturnsTenToItsWaitingCaller() throws {
        typealias Machine = _CheckedSubject<DomainRestrictedCaller>
        let advance: (Machine) throws -> Machine = { machine in
            let steps = try machine.steps()
            try #require(steps.count == 1)
            return try #require(steps.first).successor
        }

        let sent = try advance(Machine(configuredWith: .init()))
        let requests = sent.snapshot.queues.flatMap(\.pending)
        try #require(requests.count == 1)
        let call = try #require(requests.first?.lease)
        #expect(try sent.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: 1).isEmpty)

        let served = try advance(sent)
        guard case .bound(let driver, _) = try served._systemModelForStep().$endpoint.binding else {
            Issue.record("Expected a bound service")
            return
        }
        #expect(driver.receiver.consumed == 5)
        let replies = served.snapshot.queues.flatMap(\.pending)
        try #require(replies.count == 1)
        let reply = try #require(replies.first)
        #expect(reply.lease == call)
        #expect(try reply.value(as: Int.self) == 10)

        let received = try advance(served)
        #expect(received.snapshot.queues.allSatisfy { $0.pending.isEmpty })
        #expect(received.snapshot.leases.disposition(call) == .invalid)
        let waiting = try received._systemModelForStep()
        #expect(!waiting.answered && waiting.recorded == 0)
        let finished = try advance(received)
        let result = try finished._systemModelForStep()
        #expect(result.answered && result.recorded == 10)
        #expect(try finished.steps().isEmpty)
    }
}
