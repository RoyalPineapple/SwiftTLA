@_spi(Checking) @testable import SwiftTLA
import Testing

/// A failed liveness claim names the action its repeating part could take and never takes, and the fairness mark that
/// would rule the repeating part out.
struct UntakenCycleActionsTests {
    private enum Step: Hashable { case sell(seat: Int), wait, blink }

    @Test("an action possible in every state of the cycle and never taken needs weak fairness")
    func alwaysPossible() {
        let untaken = UntakenCycleActions(possible: [[Step.sell(seat: 1), .wait], [.sell(seat: 2), .wait]],
            taken: [.wait, .wait], isFair: { _ in false }, name: { UntakenCycleActions.name(of: $0) })
        #expect(untaken.alwaysPossible == ["sell"])
        #expect(untaken.repeatedlyPossible.isEmpty)
        #expect(untaken.lines == ["`sell` stays possible on the repeating part and is never taken. "
            + "If the caller is sure to take it, mark it `@Fair`."])
    }

    @Test("an action possible in some states of the cycle and never taken needs strong fairness")
    func repeatedlyPossible() {
        let untaken = UntakenCycleActions(possible: [[Step.blink], [.blink, .sell(seat: 1)]],
            taken: [.blink, .blink], isFair: { _ in false }, name: { UntakenCycleActions.name(of: $0) })
        #expect(untaken.alwaysPossible.isEmpty)
        #expect(untaken.repeatedlyPossible == ["sell"])
        #expect(untaken.lines == ["`sell` is possible again and again on the repeating part and is never taken. "
            + "If the caller is sure to take it, mark it `@Fair(.strong)`."])
    }

    @Test("an implicit stutter takes nothing, so every possible action is untaken")
    func stutter() {
        let untaken = UntakenCycleActions(possible: [[Step.wait], [Step.wait]], taken: [nil],
            isFair: { _ in false }, name: { UntakenCycleActions.name(of: $0) })
        #expect(untaken.alwaysPossible == ["wait"])
    }

    @Test("an action under a fairness mark, or taken on the cycle, is not named")
    func excludesFairAndTaken() {
        let untaken = UntakenCycleActions(possible: [[Step.blink, .wait], [.blink, .wait, .sell(seat: 1)]],
            taken: [.wait, .wait], isFair: { $0 == .blink || $0 == .sell(seat: 1) },
            name: { UntakenCycleActions.name(of: $0) })
        #expect(untaken.lines.isEmpty)
    }

    @Test("the report of a failed claim names the action that stays possible")
    func reportNamesWeakCandidate() throws {
        let report = try UnfairShop(configuredWith: .init())
            .checkReport(properties: [.eventuallySold], checkDeadlock: false, maximumStates: 10)
        #expect(report.selectionSummary == .failed)
        #expect(report.description.contains("`sell` stays possible on the repeating part and is never taken. "
            + "If the caller is sure to take it, mark it `@Fair`."), "\(report.description)")
        #expect(!report.description.contains("`toggle`"), "\(report.description)")
    }

    @Test("the report of a failed claim names the action that is possible again and again")
    func reportNamesStrongCandidate() throws {
        let report = try BlinkingShop(configuredWith: .init())
            .checkReport(properties: [.eventuallySold], checkDeadlock: false, maximumStates: 10)
        #expect(report.selectionSummary == .failed)
        #expect(report.description.contains("`sell` is possible again and again on the repeating part and is never taken. "
            + "If the caller is sure to take it, mark it `@Fair(.strong)`."), "\(report.description)")
        #expect(!report.description.contains("`blink`"), "\(report.description)")
    }

    @Test("a claim that holds gets no such line")
    func heldClaimAddsNothing() throws {
        let report = try StronglyFairShop(configuredWith: .init())
            .checkReport(properties: [.eventuallySold], checkDeadlock: false, maximumStates: 10)
        #expect(report.selectionSummary == .metWithinScope)
        #expect(!report.description.contains("is never taken"), "\(report.description)")
    }
}
