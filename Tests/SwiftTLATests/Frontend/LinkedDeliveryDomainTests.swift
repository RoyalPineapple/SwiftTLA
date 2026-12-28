import Foundation
import SwiftTLACheckedModel
import Testing
import enum SwiftTLAGateCore.Gate
@testable import CheckFixtures
@testable import SwiftTLA

struct LinkedDeliveryDomainTests {
    @Test func theQueuedArgumentIsRequiredToBelongToTheResolvedServiceDomain() throws {
        let file = testSourceFile("../CheckFixtures/LinkedDeliveryDomainFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let checked = Gate.check(source: source, file: file.path)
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
        // A queue take may not execute an out-of-domain input. The membership
        // must test the actual queued value against the service's checked domain.
        #expect(receive.body.contains { statement in
            guard case .when(let condition, _) = statement, case .apply(.setContains, let operands) = condition.kind,
                  operands.count == 2, operands[0].kind == expected.kind,
                  case .local(let local) = operands[1].kind else { return false }
            return local == queuedArgument
        })
    }

    @Test func theNativeReceiverRefusesTheSameOutOfDomainMessage() throws {
        typealias Machine = DomainRestrictedCaller.Machine
        var context = CheckingContext(registers: Machine.CheckingRegisters())
        let start = try Machine.makeMachine()
        let requests = try start.steps(checking: &context)
        try #require(requests.count == 1)
        let sent = try #require(requests.first).machine
        #expect(sent.snapshot.queues.flatMap { $0 }.count == 1)
        #expect(try sent.steps(checking: &context).isEmpty)
        #expect(try sent.violatedInvariants(checking: [.NoUnacceptedMessage], atLevel: 1) == [.NoUnacceptedMessage])
        let model = try sent._systemModel()
        #expect(!model.answered)
        #expect(model.recorded == 0)
    }
}
