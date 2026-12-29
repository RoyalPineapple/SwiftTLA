@testable import SwiftTLA
import Testing

struct ServicePickerCommitTests {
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

        func _sameTurnState(as other: Self) -> Bool { _said == other._said }
        func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) { try visit(.read) }
        static func _sends(_ turn: Turn) -> LinkSlots { .none }
        static func _sends(_ input: Input) -> LinkSlots { .none }
        mutating func _apply(_ input: Input, admitted _: Bool) -> Bool { false }

        mutating func _take(_ turn: Turn, includeStutters _: Bool, services: ServiceCalls?) -> Bool {
            // A missing answer refuses after the draw. A supplied answer
            // leaves the same local value and is the only external effect.
            guard let picker = ChoicePicker.picking else { return false }
            _ = picker.index(below: 2)
            try? _serviceReturn(site: "reply", services: services) { _ in }
            return false
        }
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
        if answered { _ = reference.index(below: 2) }
        var run = _ModelRun(model: ReplyTurn())
        var committed = 0
        var publications = 0
        let accepted = try _picking(with: live) {
            try run.drive(guarded: true, committed: &committed, services: calls,
                          take: { $0._take($1, includeStutters: false, services: calls) },
                          publish: { _ in publications += 1 }, settle: { _, _ in })
        }
        #expect(accepted)
        #expect(committed == (answered ? 1 : 0))
        #expect(publications == committed)
        #expect(calls.answersRead == committed)
        #expect(!calls.readAnswer(1))
        #expect(calls.takeQuestions().map(\.site) == ["reply"])
        let actual = (0..<3).map { _ in live.index(below: 1_000_000) }
        let expected = (0..<3).map { _ in reference.index(below: 1_000_000) }
        #expect(actual == expected)
    }
}
