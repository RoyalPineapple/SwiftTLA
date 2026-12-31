@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLATesting
import Testing

/// A service occurrence is a real transition even when both endpoint snapshots are equal.
struct ServiceReplyFairnessTests {
    @Test("A consumed reply cannot be saved to discharge the next request at that same site")
    func reusedSite() async throws {
        var capped: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            capped = try await #check(ReusedReplySite.self, claims: \.twice, maximumStates: 1)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("ReusedReplySite did not finish: the search reached its limit of 1 state") }
        }
        let incomplete = try #require(capped)
        #expect(incomplete.outcome == .stateLimitReached)
        #expect(incomplete.distinctStates == 1)
        #expect(incomplete.claims == ["twice": .undetermined])
        #expect(incomplete.trace == nil)

        let report = try await #check(ReusedReplySite.self, claims: \.twice)
        #expect(report.outcome == .held)
        #expect(report.claims == ["twice": .held])
        #expect(try #require(report.distinctStates) > 1)
    }

    @Test("A typed error discharges the request just as successfully as a return")
    func terminalError() async throws {
        let report = try await #check(ReturningOrFailing.self)
        #expect(report.claims["sawSuccess"] == .reached)
        #expect(report.claims["sawFailure"] == .reached)
        #expect(report.claims["resolved"] == .held)
    }

    @Test("An unconditional negative loop needs an explicit occurrence")
    func onlyNegative() async throws {
        let report = try await #check(OneAnswerPoll.self, claims: \.advances, failing: \.advances)
        #expect(report.outcome == .violated("advances"))
        let trace = try #require(report.trace)
        try #require(trace.steps.count == 2)
        #expect(trace.cycleStart == 0)
        #expect(trace.steps[0].state == trace.steps[1].state)
        #expect(trace.steps[1].action != nil)
    }

    @Test("Without a promise the scheduler may stutter implicitly")
    func noObligation() async throws {
        let report = try await #check(UnpromisedPoll.self, claims: \.eventuallyMarked, failing: \.eventuallyMarked)
        #expect(report.outcome == .violated("eventuallyMarked"))
        let trace = try #require(report.trace)
        #expect(trace.cycleStart == 0)
        #expect(trace.steps.map(\.action) == [nil, nil])
    }

    @Test("The same method at another pending site cannot discharge this caller's promise")
    func independentPendingCalls() async throws {
        let report = try await #check(IndependentReplies.self, claims: \.eventuallyDone)
        #expect(report.claims == ["eventuallyDone": .held])
        let start = try IndependentReplies(configuredWith: .init())
        var offers: [MachineStep<IndependentReplies>] = []
        try start.visitOutcomes(for: nil) { outcome in
            if case .step(let move) = outcome { offers.append(move) }
            return true
        }
        try #require(offers.count == 2)
        #expect(offers[0].action != offers[1].action)
        let first = try #require(offers.first { $0.successor.snapshot != start.snapshot })
        let second = try #require(offers.first { $0.successor.snapshot == start.snapshot })
        var cursor = try ConcreteReplay(start)
        let mismatched = try cursor.confirm(from: start.snapshot, action: second.action,
                                              target: first.successor.snapshot, ordinal: 1, choice: nil)
        #expect(!mismatched)
    }

    @Test("Unrelated work can neither replace a reply nor make it optional")
    func unrelatedWork() async throws {
        let report = try await #check(ReplyWithNoise.self, claims: \.eventuallyDone)
        #expect(report.claims == ["eventuallyDone": .held])
    }

    @Test("An unrelated write survives a suspended service and the gateway runs once", .timeLimit(.minutes(1)))
    func writeWhileSuspended() async throws {
        struct Delayed: ReplyWithNoise.Services {
            let entered: AsyncStream<CheckedContinuation<Void, Never>>.Continuation
            let calls = Locked(0)

            func wait() async {
                let first = calls.withLock { count in
                    count += 1
                    return count == 1
                }
                if first {
                    await withCheckedContinuation { ticket in _ = entered.yield(ticket) }
                }
            }
        }

        let (entered, signal) = AsyncStream<CheckedContinuation<Void, Never>>.makeStream()
        let (completed, finish) = AsyncStream<Void>.makeStream()
        let gateway = Delayed(entered: signal)
        let actor = try await ReplyWithNoise.Actor(machine: ReplyWithNoise(configuredWith: .init()), gateway: gateway, observer: { step in
            if step.after.finished { finish.yield(()) }
        }, handler: nil)
        var calls = entered.makeAsyncIterator()
        let ticket = try #require(await calls.next())
        do {
            defer { ticket.resume() }
            try await actor.send(.toggle)
            let pending = try await actor.model
            #expect(pending.noisy && !pending.finished)
        }
        var completions = completed.makeAsyncIterator()
        try #require(await completions.next() != nil)
        let final = try await actor.model
        #expect(final.noisy && final.finished)
        #expect(gateway.calls.withLock { $0 } == 1)
    }

    @Test("A stopped startup never dispatches its committed service request", .timeLimit(.minutes(1)))
    func cannotLaunchAfterStop() async throws {
        final class Gateway: UnsettledGateway.Services {
            let calls: Locked<Int>
            let released: AsyncStream<Void>.Continuation
            init(_ calls: Locked<Int>, _ released: AsyncStream<Void>.Continuation) {
                self.calls = calls
                self.released = released
            }
            func wait() async { calls.withLock { $0 += 1 } }
            deinit { released.yield(()) }
        }
        let (events, released) = AsyncStream<Void>.makeStream()
        let calls = Locked(0)
        do {
            _ = try await UnsettledGateway.Actor(services: Gateway(calls, released))
            Issue.record("expected stopped")
        } catch let error as MachineActorError {
            #expect(error == .stopped(.stillRunning(steps: SystemScheduling.maximumInsideSteps())))
        }
        // The final reference cannot disappear until every outstanding call has returned.
        var completions = events.makeAsyncIterator()
        try #require(await completions.next() != nil)
        #expect(calls.withLock { $0 } == 0)
    }

    @Test("An omitted finish cannot erase the retained negative cycle")
    func stateBoundary() async throws {
        let report = try await #check(ReplyStateBoundary.self, claims: \.eventuallyDone, failing: \.eventuallyDone)
        #expect(report.constraintsApplied == ["onlyWaiting"])
        try serviceRefutation(report, claim: "eventuallyDone", initial: ReplyStateBoundary(configuredWith: .init()),
                              property: .eventuallyDone)
    }

    @Test("Raw reply enabledness survives a constraint that removes every reply")
    func actionBoundary() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(ReplyActionBoundary.self, claims: \.eventuallyDone)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("eventuallyDone") }
        }
        #expect(report?.constraintsApplied == ["onlyFinish"])
        #expect(report?.claims == ["eventuallyDone": .undetermined])
        #expect(report?.trace == nil)
        let initial = try ReplyActionBoundary(configuredWith: .init())
        let result = try initial.checkReport(properties: [.eventuallyDone], checkDeadlock: false, maximumStates: 16)
        guard case .exhausted(let graph) = result.outcome else {
            Issue.record("Expected complete constrained exploration")
            return
        }
        #expect(graph.initialStates == [initial.snapshot])
        #expect(graph.edgeCount == 0)
        let analysis = try #require(graph.temporalResults[.eventuallyDone])
        #expect(analysis.status == .vacuous)
        #expect(analysis.reason == .noFairBehavior)
        #expect(analysis.witness == nil)
        #expect(result.coverage.propertyResults[.eventuallyDone]?.observed == nil)
    }

    @Test("A synchronous reply must still match its recorded domain and value before the step consumes it")
    func inPlaceReplay() throws {
        let start = try LibraryVisit(configuredWith: .init())
        var choices: [RecordedChoice] = []
        try start.visitOutcomes(for: .visit, resuming: nil) { outcome in
            if case .step(let step) = outcome {
                choices.append(try #require(step.recordedBinding().choice))
            }
            return true
        }
        // note(visit:) returns nothing. Only an open library asks for the shelf.
        try #require(choices.map(\.taken) == [[0], [1, 0], [1, 1], [1, 2]])
        let top = choices[1]
        #expect(top.sizes == [2, 3])
        #expect(top.values == [.bool(true), LibraryVisit.Shelf.top.tlaValue])
        // ShelfVisit offers only top and missing. Carry its actual first reply into
        // the wider library. The index and value still agree, but the width changed.
        let limited = try #require(try ShelfVisit(configuredWith: .init()).successors(for: .visit).first)
        var first: RecordedChoice?
        try limited.visitOutcomes(for: .visit, resuming: nil) { event in
            guard case .step(let step) = event else { return true }
            first = step.recordedBinding().choice
            return false
        }
        let shelf = try #require(first)
        #expect(shelf.sizes == [2] && shelf.taken == [0] && shelf.values == [LibraryVisit.Shelf.top.tlaValue])
        // The other shelf also sets found to true. Comparing endpoints cannot catch the swap.
        let stale = [
            RecordedChoice(taken: [1] + shelf.taken, sizes: [2] + shelf.sizes, values: [.bool(true)] + shelf.values),
            RecordedChoice(taken: top.taken, sizes: top.sizes, values: choices[2].values),
            RecordedChoice(taken: [1], sizes: [2], values: [.bool(true)])
        ]
        for script in stale {
            #expect(throws: RecordedChoiceError.mismatch) {
                try start.replayOccurrence(.visit, choice: script) { _ in
                    Issue.record("A stale shelf binding reached the consumer")
                    return false
                }
            }
        }
        var visits = 0
        try start.replayOccurrence(.visit, choice: top) { step in
            visits += 1
            #expect(step.recordedBinding().choice == top)
            #expect(step.successor.visits == 1 && step.successor.found && !step.successor.missed)
            return true
        }
        #expect(visits == 1 && start.visits == 0)
    }

    @Test("A nonthrowing owned request rejects a stale Bool on its sender's script")
    func inPlaceOwnedReplay() throws {
        let start = try _CheckedSubject<PublicDoor>(configuredWith: .init())
        var replies: [RecordedChoice] = []
        try start.visitOutcomes(for: .press, resuming: nil) { event in
            if case .step(let step) = event {
                replies.append(try #require(step.recordedBinding().choice))
            }
            return true
        }
        try #require(replies.map(\.values) == [[.bool(false)], [.bool(true)]])
        let reply = replies[1]
        let stale = RecordedChoice(taken: reply.taken, sizes: reply.sizes, values: replies[0].values, inside: reply.inside)
        #expect(throws: RecordedChoiceError.mismatch) {
            try start.replayOccurrence(.press, choice: stale) { _ in
                Issue.record("A stale owned reply reached the consumer")
                return false
            }
        }
        var rang: [Bool] = []
        try start.replayOccurrence(.press, choice: reply) { step in
            rang.append(try step.successor._systemModelForStep().bell.rang)
            return true
        }
        #expect(rang == [true])
    }

    @Test("Both answers at a single site remain real slots, even with identical actions and endpoints")
    func duplicateReplies() async throws {
        let report = try await #check(DuplicatePoll.self, claims: \.eventuallyMarked, failing: \.eventuallyMarked)
        let start = try DuplicatePoll(configuredWith: .init())
        let choices = try serviceRefutation(report, claim: "eventuallyMarked", initial: start, property: .eventuallyMarked)
        #expect(choices.map(\.taken) == [[0]])
        #expect(choices.map(\.values) == [[.bool(false)]])
        #expect(report.distinctStates == 1)
        #expect(report.transitions == 2)
        try replayBothSlots(start)
    }

    private func replayBothSlots(_ start: DuplicatePoll) throws {
        var labels: [DuplicatePoll.Action] = []
        var choices: [RecordedChoice] = []
        try start.visitOutcomes(for: nil, resuming: nil) { outcome in
            if case .step(let step) = outcome {
                labels.append(step.action)
                choices.append(try #require(step.recordedBinding().choice))
            }
            return true
        }
        try #require(choices.count == 2)
        #expect(choices.map(\.taken) == [[0], [1]])
        #expect(choices.map(\.values) == [[.bool(false)], [.bool(true)]])
        let call = try #require(labels.first)
        #expect(labels == [call, call])
        for (index, script) in choices.enumerated() {
            let slot = index + 1
            let row = ChoiceReceipt(slot: slot, visit: slot, ordinal: slot, script: script)
            var cursor = try ConcreteReplay(start)
            let accepted = try cursor.confirm(from: start.snapshot, action: call, target: start.snapshot,
                                               ordinal: slot, choice: row, at: (slot, slot))
            #expect(accepted)
            // Exchanging two otherwise indistinguishable edges must fail at the receipt boundary.
            var swapped = try ConcreteReplay(start)
            let other = 3 - slot
            let rejected = try swapped.confirm(from: start.snapshot, action: call, target: start.snapshot,
                                                ordinal: other, choice: row, at: (other, other))
            #expect(!rejected)
            // Retain the checked Bool but select the other binding on the same label.
            let altered = RecordedChoice(taken: [1 - index], sizes: script.sizes, values: script.values, inside: script.inside)
            #expect(throws: RecordedChoiceError.mismatch) {
                try start.replayOccurrence(call, choice: altered) { _ in
                    Issue.record("A stale service binding reached the consumer")
                    return false
                }
            }
        }
    }
}

/// Check the public trace against an exhaustive typed check of the same model.
/// Replay just the recorded reply. The action and both endpoints alone do not
/// distinguish identical turns made by different answers.
@discardableResult
func serviceRefutation<M: StateMachine>(
    _ report: SwiftTLATesting.CheckReport, claim: String, initial: M, property: M.Property
) throws -> [RecordedChoice] {
    #expect(report.outcome == .violated(claim))
    #expect(report.claims == [claim: .violated])
    let trace = try #require(report.trace)
    let start = try #require(trace.cycleStart)
    try #require(trace.steps.indices.contains(start) && start + 1 < trace.steps.count)
    let end = try #require(trace.steps.last)
    #expect(end.state == trace.steps[start].state)
    let native = try initial.checkReport(properties: [property], checkDeadlock: false,
                                         maximumStates: 32, stateComparison: .exact)
    guard case .exhausted(let graph) = native.outcome else {
        Issue.record("Expected a complete graph")
        return []
    }
    let result = try #require(graph.temporalResults[property])
    #expect(result.reason == .violatingFairLasso)
    let witness = try #require(result.witness)
    #expect(witness.prefix.first == initial.snapshot)
    #expect(witness.prefix.last == witness.cycle.first)
    #expect(witness.cycle.first == witness.cycle.last)
    #expect(trace.cycleStart == witness.prefix.count - 1)
    let names = (witness.prefixActions + witness.cycleActions).map { $0.map { _reportValue($0) } }
    #expect(trace.steps.map(\.action) == [nil] + names)
    let states = witness.prefix + Array(witness.cycle.dropFirst())
    let actions = witness.prefixActions + witness.cycleActions
    try #require(states.count == actions.count + 1)
    try #require(trace.steps.count == states.count)
    var current = initial
    var replies: [RecordedChoice] = []
    for (index, action) in actions.enumerated() {
        let call = try #require(action, "Implicit stuttering does not consume a service reply")
        let successor = states[index + 1]
        #expect(current.snapshot == states[index])
        let retained = try #require(graph.transitions[current.snapshot])
        #expect(retained.contains { $0.action == call && $0.target == successor })
        let reply = try #require(trace.steps[index + 1].choice)
        var replayed: M?
        try current.replayOccurrence(call, choice: reply) { step in
            #expect(step.recordedReceipt()?.choice == reply)
            replayed = step.successor
            return false
        }
        if index >= witness.prefixActions.count {
            #expect(current.snapshot == successor)
            replies.append(reply)
        }
        current = try #require(replayed)
        #expect(current.snapshot == successor)
    }
    #expect(!replies.isEmpty)
    return replies
}
