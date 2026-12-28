import Testing
@testable import CheckFixtures
@testable import SwiftTLA

struct LinkedKeywordTests {
    @Test func escapedServiceMethodUsesItsTypedActionAndFormalOperation() throws {
        typealias Machine = LinkedKeywordService.Machine
        let action: Machine.Action = .`switch`(amount: 2, by: 4)
        #expect(LinkedKeywordService._LinkedRequest_switch(2, by: 4) == action)
        #expect(LinkedKeywordService._LinkedOperation_switch == "RecordSample")
        let machine = try Machine.makeMachine()
        let formal = try machine.formalCall(for: action)
        #expect(formal.name == "RecordSample")
        #expect(formal.arguments == [.int(2), .int(4)])
        let outcome = try #require(try machine._systemSteps(for: action).first)
        #expect(outcome.member.state.consumed == 6)
        #expect(outcome.requests.count == 1)
        let reply = try #require(outcome.requests.first)
        #expect(reply.baseName == "_return_RecordSample")
        let returned = try reply.value(as: LinkedKeywordService._LinkedResult_switch.self)
        #expect(returned == 6)
        #expect(machine.state.consumed == 0)
    }

    private func advance(_ machine: LinkedKeywordCaller.Machine,
                         checking context: inout CheckingContext<LinkedKeywordCaller.Machine.CheckingRegisters>) throws -> LinkedKeywordCaller.Machine {
        let steps = try machine.steps(checking: &context)
        try #require(steps.count == 1)
        return try #require(steps.first).machine
    }

    @Test func escapedServiceMethodReturnsThroughTheDirectCaller() throws {
        typealias Machine = LinkedKeywordCaller.Machine
        var context = CheckingContext(registers: Machine.CheckingRegisters())
        let start = try Machine.makeMachine()
        let sent = try advance(start, checking: &context)
        let request = try #require(sent.snapshot.queues.flatMap { $0 }.first)
        let address = try #require(request.address)
        #expect(address.operation == "RecordSample")
        #expect(address.service == "endpoint")
        #expect(address.site == 0)
        let arguments = try request.arguments.map { try $0.formalValue }
        #expect(arguments == [.string("RecordSample"), .int(2), .int(4)])

        let served = try advance(sent, checking: &context)
        let reply = try #require(served.snapshot.queues.flatMap { $0 }.first)
        #expect(reply.baseName == "_return_RecordSample")
        #expect(reply.address == address)
        #expect(try reply.value(as: LinkedKeywordService._LinkedResult_switch.self) == 6)
        let service = try #require(served.snapshot.members.compactMap { $0.base as? LinkedKeywordService.Machine }.first)
        #expect(service.state.consumed == 6)
        let waiting = try served._systemModel()
        #expect(!waiting.answered && waiting.recorded == 0)

        let delivered = try advance(served, checking: &context)
        let drained = delivered.snapshot.queues.allSatisfy(\.isEmpty)
        #expect(drained)
        let beforeResume = try delivered._systemModel()
        #expect(!beforeResume.answered && beforeResume.recorded == 0)

        let resumed = try advance(delivered, checking: &context)
        let afterResume = try resumed._systemModel()
        #expect(afterResume.answered && afterResume.recorded == 6)
    }

    /// The guard costs no turn. An order takes a request, a delivery, its answer and `finish`; the refused second request
    /// takes three more, for eight states in a row.
    @Test func aGuardOnAReplyTakesNoTurnOfItsOwn() throws {
        typealias Machine = GuardedReplyCaller.Machine
        var context = CheckingContext(registers: Machine.CheckingRegisters())
        var machine = try Machine.makeMachine()
        var states = 1
        while states < 20, let next = try machine.steps(checking: &context).first(where: { $0.machine.snapshot != machine.snapshot }) {
            machine = next.machine
            states += 1
        }
        #expect(states == 8)
        #expect(try machine._systemModel().orders == 1)
    }
}
