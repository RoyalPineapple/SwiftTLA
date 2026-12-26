@testable import SwiftTLA
import Testing

/// The actors run each linked shape as the composer composes it: every run of the actors ends in a state where the
/// composer's graph has no step, stops only where the composer reports a finding, and, heard by an observer, is a path
/// of the composer's graph step by step. Awaited calls included: a callee's answer rides its outbox back to whichever
/// caller asked, past its outputs to its holder.
@Suite("Linked shapes run on actors within the composer's graph", .timeLimit(.minutes(2)))
struct LinkedShapeRunTests {
    /// Every shape with an awaited call: the AW shapes (the top awaits `m.ask()`), and the T_L1 and WL_L1 shapes whose
    /// member awaits `svc.ask()`.
    static let awaitedShapes = LinkedCompositionGraphTests.shapes.filter { $0.hasPrefix("AW_") || $0.hasSuffix("A") }
    static let otherShapes = LinkedCompositionGraphTests.shapes.filter { !awaitedShapes.contains($0) }

    static let runs = 300
    static let observedRuns = 100

    @Test(arguments: awaitedShapes)
    func awaitedShapeEndsWhereTheComposerHasNoStep(_ name: String) async throws {
        try await runsEndWhereTheComposerHasNoStep(name, runs: Self.runs)
    }

    @Test(arguments: otherShapes)
    func shapeEndsWhereTheComposerHasNoStep(_ name: String) async throws {
        try await runsEndWhereTheComposerHasNoStep(name, runs: Self.runs)
    }

    @Test(arguments: awaitedShapes + otherShapes)
    func observedRunIsAPathOfTheComposersGraph(_ name: String) async throws {
        try await observedRunsArePaths(name, shape: LinkedShapes.system(name), runs: Self.observedRuns)
    }

    /// Runs observed, each replayed on the composer. Returns every composer state the runs' paths passed.
    @discardableResult
    private func observedRunsArePaths(_ name: String, shape: ShapeSystem, runs: Int) async throws -> Set<LinkedState> {
        let names = shape.names
        let graph = try shape.composition.explore()
        var visited: Set<LinkedState> = []
        for _ in 0..<runs {
            let log = StepLog()
            let running = await shape.running(observer: log.observer)
            running.start()
            guard check(await settled(running), name, names, graph, shape) else { return visited }
            let end = await running.state()
            // The observer hears steps from several actors at once; their numbers give the order.
            let steps = log.steps.withLock { $0 }.sorted { $0.sequence < $1.sequence }
            guard let path = replay(steps, ending: end, of: shape, boxes: running.boxes, names: names, name) else {
                return visited
            }
            visited.formUnion(path)
        }
        return visited
    }

    /// Two callers awaiting one service, whose outbox then holds answers for both: a pop must wake the caller whose
    /// answer is now at the front.
    @Test(arguments: [1, 2, 3])
    func answersToTwoCallersShareTheServicesOutbox(capacity: Int) async throws {
        let shape = LinkedShapes.twoCallers(capacity: capacity)
        let graph = try shape.composition.explore()
        #expect(graph.unaccepted.isEmpty && graph.stuck.isEmpty)
        let both = graph.states.contains { state in Set(state.queues[1].map(\.receiver)).count == 2 }
        #expect(both == (capacity > 1), "the service's outbox holds answers for both callers only with room for two")
        try await runsEndWhereTheComposerHasNoStep("two callers, capacity \(capacity)", shape: shape, runs: 1000)
        let visited = try await observedRunsArePaths("two callers, capacity \(capacity)", shape: shape, runs: 300)
        if capacity > 1 {
            #expect(visited.contains { Set($0.queues[1].map(\.receiver)).count == 2 },
                    "no observed run held answers for both callers at once")
        }
    }

    private func runsEndWhereTheComposerHasNoStep(_ name: String, runs: Int) async throws {
        try await runsEndWhereTheComposerHasNoStep(name, shape: LinkedShapes.system(name), runs: runs)
    }

    private func runsEndWhereTheComposerHasNoStep(_ name: String, shape: ShapeSystem, runs: Int) async throws {
        let names = shape.names
        let graph = try shape.composition.explore()
        let stepping = Set(graph.edges.map(\.from))
        var ends: Set<Int> = []
        for _ in 0..<runs {
            let running = await shape.running()
            running.start()
            guard check(await settled(running), name, names, graph, shape) else { return }
            let end = await running.state()
            guard let index = graph.index[end] else {
                Issue.record("\(name): the run ended in a state the composer does not reach: \(shape.composition.formal(end))")
                return
            }
            #expect(!stepping.contains(index), "\(name): the run ended where the composer still has a step")
            ends.insert(index)
        }
        print("\(name): \(runs) runs ended in \(ends.count) of the composer's \(graph.states.count - stepping.count) " +
              "states with no step")
    }

    /// Whether the run settled with no stop the composer does not report. Records an issue if not.
    private func check(_ answer: Result<Void, LinkStop>, _ name: String, _ names: [String],
                       _ graph: LinkedCompositionGraph, _ shape: ShapeSystem) -> Bool {
        switch answer {
        case .success: return true
        case .failure(.unacceptedMessage(let model)):
            // The composer must report a refusal by that member somewhere.
            let reported = graph.unaccepted.contains { found in
                graph.states[found.state].queues[found.box].first.map { names[$0.receiver] == model } ?? false
            }
            if reported { return true }
            Issue.record("\(name): \(model) refused a message, which the composer never reports")
        case .failure(.stillRunning(let model)):
            Issue.record("\(name): \(model) ran past the budget, though the composer's graph is finite")
        case .failure(.noRoomForCopy(let model)):
            Issue.record("\(name): \(model) sent to a copy with no room, which no shape here does")
        case .failure(.uncountableSends(let model)):
            Issue.record("\(name): \(model) stopped on sends SwiftTLA can't count, which no shape here makes")
        }
        return false
    }

    /// Replays the observed steps on the composer: each must be a step of the composer from a state the steps before
    /// reached, taken by the same member, taking the message the observer names from the mailbox it names, and
    /// putting the messages it names. The run's end state must be among the states reached. Returns the states the
    /// path may have passed, or nil (with an issue recorded).
    private func replay(_ steps: [LinkObservedStep], ending end: LinkedState, of shape: ShapeSystem,
                        boxes: [Mailbox<Routed>], names: [String], _ name: String) -> Set<LinkedState>? {
        let boxNumber = Dictionary(uniqueKeysWithValues: boxes.enumerated().map { ($0.element.id, $0.offset) })
        let memberNumber = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($0.element, $0.offset) })
        var reached: Set<LinkedState> = [shape.composition.initial]
        var passed = reached
        for (offset, step) in steps.enumerated() {
            guard step.sequence == offset + 1 else {
                Issue.record("\(name): step \(offset + 1) is numbered \(step.sequence)")
                return nil
            }
            guard let member = memberNumber[step.actor] else {
                Issue.record("\(name): no member is named \(step.actor)")
                return nil
            }
            var popped: Int?
            var taken: LinkedMessage?
            if case .delivery(let mailbox, let message) = step.step, let box = boxNumber[mailbox] {
                popped = box
                guard let message = message as? any Hashable else {
                    Issue.record("\(name): a delivered message is not a member's input")
                    return nil
                }
                taken = LinkedMessage(to: member, message)
            }
            var put: [(box: Int, message: LinkedMessage)] = []
            for each in step.puts {
                // Puts that leave the system (the top's outputs) are not composer state.
                guard let box = boxNumber[each.mailbox] else { continue }
                for message in each.messages {
                    guard let routed = message as? Routed else {
                        Issue.record("\(name): a put message is not routed")
                        return nil
                    }
                    put.append((box, routed.composed))
                }
            }
            var next: Set<LinkedState> = []
            for state in reached {
                if let popped, state.queues[popped].first != taken { continue }
                var queues = state.queues
                if let popped { queues[popped].removeFirst() }
                for (box, message) in put { queues[box].append(message) }
                var refused: [Int] = []
                var uncountable: [String] = []
                var failed: [(step: String, reason: NativeMachineEvaluationError)] = []
                for (_, to) in shape.composition.successors(of: state, refused: &refused, uncountable: &uncountable,
                                                            failed: &failed)
                where to.queues == queues
                    && to.values.indices.allSatisfy({ $0 == member || to.values[$0] == state.values[$0] }) {
                    next.insert(to)
                }
            }
            guard !next.isEmpty else {
                let from = reached.map { "\(TLAValue.record(shape.composition.formal($0)))" }.joined(separator: "; ")
                Issue.record("\(name): observed step \(step.sequence) by \(step.actor) is no composer step from \(from)")
                return nil
            }
            reached = next
            passed.formUnion(next)
        }
        guard reached.contains(end) else {
            Issue.record("\(name): the observed steps do not end where the run ended")
            return nil
        }
        return passed
    }
}
