@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct ServicePickerCommitTests {
    @Test func lateAnswersCannotEnterAnotherInvocationOfTheSameSite() throws {
        func begin(_ calls: ServiceCalls, _ site: String) throws -> ServiceCalls.Question {
            #expect(throws: Refusal(reason: "The process waits for the service's reply")) {
                try calls.answer(site: site) { _ in 0 }
            }
            return try #require(calls.takeQuestions().first)
        }
        let left = ServiceCalls(), right = ServiceCalls()
        let first = try begin(left, "pay")
        let foreign = try begin(right, "pay")
        let another = try begin(left, "refund")
        #expect(!left.give(9, for: foreign))
        #expect(!right.give(8, for: first))
        try #require(left.give(2, for: another))
        try #require(left.give(1, for: first))
        try #require(right.give(3, for: foreign))
        let (amount, reads) = try left.reading(1) { try left.answer(site: "pay") { _ in 0 } }
        #expect(amount == 1 && Array(reads.keys) == ["pay"])
        left.taken(reads)
        let next = try begin(left, "pay")
        #expect(!left.give(4, for: first))
        try #require(left.give(5, for: next))
        #expect(try left.answer(site: "pay") { _ in 0 } == 5)
        #expect(try left.answer(site: "refund") { _ in 0 } == 2)
        #expect(try right.answer(site: "pay") { _ in 0 } == 3)
    }

    @Test func aReplyIsConsumedOnceEvenWhenTheModelIsUnchanged() async throws {
        struct Gateway: OneAnswerPoll.Gate {
            let visits = Locked(0)
            func wait() async { visits.withLock { $0 += 1 } }
        }
        let gateway = Gateway()
        let calls = ServiceCalls(gateway: gateway)
        var machine = try OneAnswerPoll(configuredWith: .init())
        let initial = machine.snapshot
        var seed = Seed()
        let picker = ChoicePicker(using: &seed)
        var published = 0
        func settle() throws {
            var schedule = _TurnOrder()
            try MachineRun.run(&machine, input: nil, schedule: &schedule, services: calls,
                               picking: picker, everyStep: true) { _, value in
                #expect(value.snapshot == initial)
                published += 1
            }
            #expect(schedule.execution.committed == (published == 0 ? 0 : 1))
        }
        try settle()
        #expect(published == 0)
        var questions = calls.takeQuestions()
        for count in 1...2 {
            try #require(questions.count == 1)
            let question = questions[0]
            let reply = await question.ask(gateway)
            #expect(gateway.visits.withLock { $0 } == count)
            try #require(calls.give(reply, for: question))
            try settle()
            #expect(published == count)
            #expect(machine.snapshot == initial)
            questions = calls.takeQuestions()
            try #require(questions.count == 1)
            #expect(questions[0].site == question.site && questions[0] !== question)
            #expect(!calls.give(reply, for: question))
        }
    }

    private struct Seed: RandomNumberGenerator {
        mutating func next() -> UInt64 { 3 }
    }

    // Exercise the runtime's commit predicate independently of which service
    // calls and choices currently lower to a single generated step.
    private struct ReplyTurn: _LinkedModel {
        static var _bindServices: (@Sendable (inout Self, ServiceCalls?) throws -> Void)? { nil }
        enum Input: Sendable { case unused }
        enum Turn: Sendable { case read }
        var _said: [Never] = []
        let reads = Locked(0)

        func _sameTurnState(as other: Self) -> Bool { _said == other._said }
        func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) { try visit(.read) }
        static func _sends(_ turn: Turn) -> LinkSlots { .none }
        static func _sends(_ input: Input) -> LinkSlots { .none }
        mutating func _apply(_ input: Input, admitted _: Bool, choices _: ChoiceScript?, assertions _: _AuthoredAssertions?) -> Bool { false }

        mutating func _take(_ turn: Turn, includeStutters _: Bool, services: ServiceCalls?,
                            choices: ChoiceScript?, assertions _: _AuthoredAssertions?) -> Bool {
            // A missing answer refuses after the draw. A supplied answer
            // leaves the same local value and is the only external effect.
            do {
                _ = try _oneOf([0, 1], choices: choices)
                try _serviceReturn(site: "reply", services: services, choices: choices) { _ in }
                reads.withLock { $0 += 1 }
            } catch { return false }
            return false
        }
    }

    @Test func aFailedTurnCannotSpendItsReplyOnTheNextBinding() throws {
        enum Failure: Error { case afterRead }
        let calls = ServiceCalls()
        #expect(throws: Refusal.self) { try calls.answer(site: "first") { _ in 7 } }
        let question = try #require(calls.takeQuestions().first)
        try #require(calls.give(7, for: question))
        var run = _ModelRun(model: ReplyTurn())
        var publications = 0
        do {
            _ = try run.drive(services: calls,
                              take: { _, _, _ in
                                  let answer = try calls.answer(site: "first") { _ in 7 }
                                  #expect(answer == 7)
                                  throw Failure.afterRead
                              }, publish: { _ in publications += 1 }, settle: { _, _ in })
            Issue.record("The failed turn returned")
        } catch Failure.afterRead {}
        #expect(run.schedule.execution.committed == 0 && publications == 0)
        #expect(run.schedule.execution.phase == .idle && run.schedule.execution.failure == .actor)

        // The next binding uses the same position, without reading the first reply.
        let accepted = try run.drive(services: calls,
                                     take: { _, _, _ in publications == 0 },
                                     publish: { _ in publications += 1 }, settle: { _, _ in })
        #expect(accepted && run.schedule.execution.committed == 1 && publications == 1)
        let retained = try calls.answer(site: "first") { _ in 7 }
        #expect(retained == 7)
        #expect(calls.takeQuestions().isEmpty)
    }

    @Test(arguments: [false, true])
    func aTrialPublishesItsDrawExactlyWhenTheRunConsumesAnAnswer(_ answered: Bool) throws {
        let calls = ServiceCalls()
        if answered {
            #expect(throws: Refusal.self) { try calls.answer(site: "reply") { _ in () } }
            let question = try #require(calls.takeQuestions().first)
            try #require(calls.give((), for: question))
        }
        var seed = Seed()
        let live = ChoicePicker(using: &seed)
        let reference = ChoicePicker(using: &seed)
        if answered { _ = reference.shuffled(2) }
        var run = _ModelRun(model: ReplyTurn())
        var publications = 0
        let accepted = try run.drive(services: calls, picking: live,
                                     take: { $0._take($1, includeStutters: false, services: calls, choices: $2, assertions: nil) },
                                     publish: { _ in publications += 1 }, settle: { _, _ in })
        #expect(accepted)
        let committed = run.schedule.execution.committed
        #expect(committed == (answered ? 1 : 0))
        #expect(publications == committed)
        #expect(run.model.reads.withLock { $0 } == committed)
        #expect(throws: Refusal.self) { try calls.answer(site: "reply") { _ in () } }
        #expect(calls.takeQuestions().map(\.site) == ["reply"])
        let actual = (0..<3).map { _ in live.index(below: 1_000_000) }
        let expected = (0..<3).map { _ in reference.index(below: 1_000_000) }
        #expect(actual == expected)
    }
}
