import Testing
@testable import CheckFixtures
@testable import SwiftTLA

struct LinkedKeywordTests {
    @Test func escapedServiceMethodUsesItsTypedActionAndFormalOperation() throws {
        typealias Machine = LinkedKeywordService
        let action: Machine.Action = .`switch`(amount: 2, by: 4)
        #expect(LinkedKeywordService._LinkedRequest_switch(2, by: 4) == action)
        #expect(LinkedKeywordService._LinkedOperation_switch == "RecordSample")
        let machine = try Machine(configuredWith: .init())
        let formal = try machine.formalCall(for: action)
        #expect(formal.name == "RecordSample")
        #expect(formal.arguments == [.int(2), .int(4)])
        let outcome = try #require(try machine.inputBindings(for: action).first)
        #expect(outcome.member.consumed == 6)
        #expect(outcome.requests.count == 1)
        let reply = try #require(outcome.requests.first)
        #expect(reply.baseName == "_return_RecordSample")
        let returned = try reply.value(as: LinkedKeywordService._LinkedResult_switch.self)
        #expect(returned == 6)
        #expect(machine.consumed == 0)
    }

    private func advance(_ machine: _CheckedSubject<LinkedKeywordCaller>) throws -> _CheckedSubject<LinkedKeywordCaller> {
        let steps = try machine.steps()
        try #require(steps.count == 1)
        return try #require(steps.first).successor
    }

    @Test func escapedServiceMethodReturnsThroughTheDirectCaller() throws {
        typealias Machine = _CheckedSubject<LinkedKeywordCaller>
        let start = try Machine(configuredWith: .init())
        let sent = try advance(start)
        let request = try #require(sent.snapshot.queues.flatMap(\.pending).first)
        let address = try #require(request.address)
        #expect(address.operation == "RecordSample")
        #expect(address.service == "endpoint")
        #expect(address.site == 0)
        let arguments = try request.arguments.map { try $0.formalValue }
        #expect(arguments == [.string("RecordSample"), .int(2), .int(4)])

        let served = try advance(sent)
        let reply = try #require(served.snapshot.queues.flatMap(\.pending).first)
        #expect(reply.baseName == "_return_RecordSample")
        #expect(reply.address == address)
        #expect(try reply.value(as: LinkedKeywordService._LinkedResult_switch.self) == 6)
        let service = try #require(served.snapshot.members.compactMap { $0.base as? LinkedKeywordService }.first)
        #expect(service.consumed == 6)
        let waiting = try served._systemModel()
        #expect(!waiting.answered && waiting.recorded == 0)

        let delivered = try advance(served)
        let drained = delivered.snapshot.queues.allSatisfy(\.pending.isEmpty)
        #expect(drained)
        let beforeResume = try delivered._systemModel()
        #expect(!beforeResume.answered && beforeResume.recorded == 0)

        let resumed = try advance(delivered)
        let afterResume = try resumed._systemModel()
        #expect(afterResume.answered && afterResume.recorded == 6)
    }

    /// The guard costs no turn. An order takes a request, a delivery, its answer and `finish`; the refused second request
    /// takes three more, for eight states in a row.
    @Test func aGuardOnAReplyTakesNoTurnOfItsOwn() throws {
        typealias Machine = _CheckedSubject<GuardedReplyCaller>
        var machine = try Machine(configuredWith: .init())
        var states = 1
        while states < 20, let next = try machine.steps().first(where: { $0.successor.snapshot != machine.snapshot }) {
            machine = next.successor
            states += 1
        }
        #expect(states == 8)
        #expect(try machine._systemModel().orders == 1)
    }
}
