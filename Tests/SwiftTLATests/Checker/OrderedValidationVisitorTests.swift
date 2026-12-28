import Testing
@testable import SwiftTLA

private typealias OrderedChoiceProbe = ChoiceProbe<Constrained>

private protocol Admission: Sendable { static var constrained: Bool { get } }
private enum Constrained: Admission { static let constrained = true }
private enum Unconstrained: Admission { static let constrained = false }

/// One action with four choices. Only the first successful sibling precedes the fault.
private struct ChoiceProbe<Rule: Admission>: StateMachine {
    typealias Action = ExplorationDriverProbe.Action
    enum Property: Hashable, CaseIterable, Sendable { case allowed, reachedTerminal, due }
    typealias Failure = ExplorationDriverProbe.Failure
    typealias Snapshot = Int

    let snapshot: Int
    let expansions: Locked<[Int]>
    let attempts: Locked<[Int]>
    var refuseReply = false
    var parallel = false
    var admitted = true
    var faultOnArrival = false
    var bindings = [1, 2, 3, 4]
    let stateReads = Locked<[Int]>([])
    let decisions = Locked<[Bool]>([])

    static var hasActionConstraint: Bool { Rule.constrained }
    static var formalPropertyNames: [Property: String] {
        [.allowed: "Allowed", .reachedTerminal: "ReachedTerminal", .due: "Due"]
    }
    static var propertyDisplayNames: [Property: String] { formalPropertyNames }
    static var checksDeadlock: Bool { true }
    static var invariantProperties: [Property] { [.allowed] }
    static var reachabilityProperties: [Property] { [.reachedTerminal] }
    static var refinementProperties: [Property] { [] }

    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws
        -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>] {
        guard checking.contains(.due) else { return [:] }
        return [.due: .eventually { _, _ in throw NativeMachineEvaluationError.emptySequence }]
    }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}

    func hasSameConfiguration(as other: Self) -> Bool { true }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint() throws -> Bool {
        stateReads.withLock { $0.append(snapshot) }
        return true
    }
    func satisfiesActionConstraint(to successor: Self) throws -> Bool {
        guard parallel else { return true }
        let accepts = successor.admitted
        decisions.withLock { $0.append(accepts) }
        return accepts
    }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        guard checking.contains(.allowed) && snapshot == 1 else { return [] }
        if faultOnArrival { throw NativeMachineEvaluationError.noMatchingCase }
        return [.allowed]
    }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] { [] }

    func visitOutcomes(for selected: Action?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        guard selected == nil || selected == .advance else { return }
        expansions.withLock { $0.append(snapshot) }
        guard snapshot == 0 else { return }
        guard try visit(.attempt(.advance)) else { return }
        var visitorFailed = false
        func send(_ next: Self) throws -> Bool {
            do { return try visit(.step(.init(action: .advance, successor: next))) }
            catch {
                visitorFailed = true
                throw error
            }
        }
        if parallel {
            for accepts in [false, true, false] {
                var arrival = Self(snapshot: 1, expansions: expansions, attempts: attempts)
                arrival.admitted = accepts
                if try !send(arrival) { break }
            }
            return
        }
        if refuseReply {
            try _forEachAuthoredSuccessor(of: 0, { _ in
                if try !_oneOf([false, true]) {
                    _ = try _serviceAnswer([false], site: "poll") { _ in false }
                    throw Refusal(reason: "wait")
                }
            }, { _ in _ = try send(self) })
            return
        }
        do {
            try _forEachAuthoredSuccessor(of: 0, { value in
                value = try _oneOf(bindings)
                let chosen = value
                attempts.withLock { $0.append(chosen) }
                if value == 2 { throw NativeMachineEvaluationError.divisionByZero }
                if value == 4 { throw NativeMachineEvaluationError.emptySequence }
            }, { value in
                var successor = Self(snapshot: value, expansions: expansions, attempts: attempts)
                successor.faultOnArrival = faultOnArrival
                if try !send(successor) { throw Stop() }
            })
        } catch is Stop {
            return
        } catch let reason as NativeMachineEvaluationError where !visitorFailed && reason.isModelEvaluationFailure {
            throw MachineActionEvaluationFailure(action: Action.advance, reason: reason)
        }
    }

    private struct Stop: Error {}
    func actionCandidates() throws -> [Action] { snapshot == 0 ? [.advance] : [] }
    func successors() throws -> [(action: Action, machine: Self)] { throw Failure.unexpectedBoundary }
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection { throw Failure.unexpectedBoundary }
    func formalCall(for action: Action) throws -> FormalActionCall { throw Failure.unexpectedBoundary }
}

struct OrderedValidationVisitorTests {
    private func start() -> OrderedChoiceProbe {
        .init(snapshot: 0, expansions: Locked([]), attempts: Locked([]))
    }

    @Test("The first fault ends both retained and streaming visits after one admitted edge",
          arguments: [false, true], [false, true])
    func visitsMixedChoices(stopOnViolation: Bool, watchingServices: Bool) throws {
        for retaining in [false, true] {
            try verifyMixed(Constrained.self, stopOnViolation, watchingServices, retaining)
            try verifyMixed(Unconstrained.self, stopOnViolation, watchingServices, retaining)
        }
    }

    private func verifyMixed<Rule: Admission>(_ rule: Rule.Type, _ stopOnViolation: Bool,
                                              _ watchingServices: Bool, _ retaining: Bool) throws {
        let root = ChoiceProbe<Rule>(snapshot: 0, expansions: Locked([]), attempts: Locked([]))
        var checks = ModelChecks<ChoiceProbe<Rule>.Property>(properties: [], checkDeadlock: true)
        checks.collectRuns = watchingServices
        if retaining { checks = checks.retainingGraph }
        var outcomes: [Result<Int, NativeMachineEvaluationError>] = []
        let run = try CheckerRun.validate(initialMachines: [root], maximumStates: 3,
            checking: checks, stopOnViolation: stopOnViolation, stopOnReachability: false,
            fairness: [], retaining: retaining) { observation in
            switch observation.event {
            case .state(_, let state, false, _, _): outcomes.append(.success(state))
            case .evaluationFailure(let source, let action, let reason):
                #expect(source == 0 && action == .advance)
                outcomes.append(.failure(reason))
            default: break
            }
        }
        let summary = run.summary
        if watchingServices {
            let evidence = try #require(summary.runEvidence as? RunEvidence<ChoiceProbe<Rule>>)
            #expect(evidence.incomplete)
            #expect(!evidence.stutters)
        } else {
            #expect(summary.runEvidence == nil)
        }
        #expect(summary.firstEvaluationFailure == .divisionByZero)
        #expect(summary.completion == .evaluationFailure(.divisionByZero))
        #expect(summary.states == 2 && summary.edges == 1)
        #expect(!summary.deadlockFound)
        #expect(run.graph == nil)
        #expect(outcomes == [.success(1), .failure(.divisionByZero)])
        #expect(root.expansions.withLock { $0 } == [0])
        #expect(root.attempts.withLock { $0 } == [1, 2])
    }

    @Test("A refused service choice cannot turn a later ordinary self-loop into a repeated reply")
    func refusedReply() throws {
        var root = start()
        root.refuseReply = true
        var checks = ModelChecks<OrderedChoiceProbe.Property>(properties: [], checkDeadlock: false)
        checks.collectRuns = true
        let summary = try CheckerRun.run(initialMachines: [root], maximumStates: 1, checking: checks,
                                         stopOnViolation: false) { _ in }
        var evidence = try #require(summary.runEvidence as? RunEvidence<OrderedChoiceProbe>)
        #expect(summary.completion == .exhausted && summary.edges == 1)
        #expect(!evidence.stutters && !evidence.incomplete)
        let negative = try CheckerRun.service(from: [root], maximumStates: 1, evidence: &evidence)
        #expect(negative == false)
        #expect(root.expansions.withLock { $0 } == [0])
    }

    @Test("A decisive violation stops generation before its faulty sibling")
    func preservesEarlierViolation() throws {
        let root = start()
        let summary = try CheckerRun.run(initialMachines: [root], maximumStates: 3,
            checking: .init(properties: [.allowed], checkDeadlock: false), stopOnViolation: true) { _ in }
        #expect(summary.completion == .decisiveViolation)
        #expect(summary.violatedInvariants == [.allowed])
        #expect(summary.firstEvaluationFailure == nil)
        #expect(root.attempts.withLock { $0 } == [1])
        #expect(root.expansions.withLock { $0 } == [0])
    }

    @Test("A non-stopping finding survives the terminal fault on the next choice")
    func findingBeforeFailure() throws {
        let root = start()
        let summary = try CheckerRun.run(initialMachines: [root], maximumStates: 3,
            checking: .init(properties: [.allowed], checkDeadlock: false), stopOnViolation: false) { _ in }
        #expect(summary.completion == .evaluationFailure(.divisionByZero))
        #expect(summary.violatedInvariants == [.allowed])
        #expect(summary.firstEvaluationFailure == .divisionByZero)
        #expect(root.attempts.withLock { $0 } == [1, 2])
        #expect(root.expansions.withLock { $0 } == [0])
    }

    @Test("An evaluation failure in the first slot cannot yield deadlock or an admitted sibling")
    func firstSlotFault() throws {
        var root = start()
        root.bindings = [2, 3, 4]
        let summary = try CheckerRun.run(initialMachines: [root], maximumStates: 3,
            checking: .init(properties: [], checkDeadlock: true), stopOnViolation: false) { _ in }
        #expect(summary.completion == .evaluationFailure(.divisionByZero))
        #expect(summary.states == 1 && summary.edges == 0)
        #expect(!summary.deadlockFound)
        #expect(root.attempts.withLock { $0 } == [2])
        #expect(root.expansions.withLock { $0 } == [0])
    }

    @Test("An effective admission limit prevents the next attempt",
          arguments: [false, true])
    func limitPrecedesFault(stopOnViolation: Bool) throws {
        let root = start()
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            _ = try CheckerRun.run(initialMachines: [root], maximumStates: 1,
                checking: .init(properties: [], checkDeadlock: false), stopOnViolation: stopOnViolation) { _ in }
        }
        #expect(root.attempts.withLock { $0 } == [1])
        #expect(root.expansions.withLock { $0 } == [0])
    }

    @Test("A throwing claim on the arrival escapes before a later choice can fail")
    func claimFailure() throws {
        var root = start()
        root.faultOnArrival = true
        #expect(throws: NativeMachineEvaluationError.noMatchingCase) {
            _ = try CheckerRun.run(initialMachines: [root], maximumStates: 3,
                checking: .init(properties: [.allowed], checkDeadlock: false), stopOnViolation: false) { _ in }
        }
        #expect(root.attempts.withLock { $0 } == [1])
        #expect(root.expansions.withLock { $0 } == [0])
    }

    @Test("Judgment failure leaves an already completed search intact")
    func judgmentFailure() throws {
        var root = start()
        root.refuseReply = true
        let checks = ModelChecks<OrderedChoiceProbe.Property>(properties: [.due], checkDeadlock: false)
        let run = try CheckerRun.validate(initialMachines: [root], maximumStates: 3,
            checking: checks.retainingGraph, stopOnViolation: false, stopOnReachability: false,
            fairness: [], retaining: true) { _ in }
        let rows = try #require(run.graph)
        #expect(run.summary.completion == .exhausted)
        #expect(run.summary.states == 1 && run.summary.edges == 1)
        #expect(throws: NativeMachineEvaluationError.emptySequence) {
            _ = try rows.project(machine: root, starts: [root], checking: checks,
                behavior: .initialAndNext, fairness: [], summary: run.summary)
        }
        #expect(rows.topology.count == 1)
        #expect(root.expansions.withLock { $0 } == [0])
    }

    @Test("An interrupted physical row is never expanded again to fill its suffix")
    func interruptedCapture() throws {
        let root = start()
        var checks = ModelChecks<OrderedChoiceProbe.Property>(properties: [.allowed], checkDeadlock: false)
        checks.collectRuns = true
        var reached: [Int] = []
        let result = try CheckerRun.run(initialMachines: [root], maximumStates: 3, checking: checks,
                                        stopOnViolation: true) { event in
            if case .invariantFailure(.allowed, let state, _, _) = event { reached.append(state) }
        }
        #expect(result.completion == .decisiveViolation)
        #expect(reached == [1])
        var evidence = try #require(result.runEvidence as? RunEvidence<OrderedChoiceProbe>)
        #expect(evidence.incomplete && !evidence.stutters)
        // The unvisited arrival is a legitimate supplemental source. The interrupted
        // root has a fault in its very next binding and may never be revisited.
        for _ in 0..<2 {
            let answer = try CheckerRun.service(from: [root], maximumStates: 3, evidence: &evidence)
            #expect(answer == nil)
            #expect(evidence.incomplete)
            #expect(root.attempts.withLock { $0 } == [1])
        }
        #expect(root.expansions.withLock { $0 } == [0, 1])
    }

    @Test("Repeated service requests expand only the missing concrete source")
    func concreteRows() throws {
        var root = start()
        root.refuseReply = true
        var checks = ModelChecks<OrderedChoiceProbe.Property>(properties: [], checkDeadlock: false)
        checks.collectRuns = true
        let summary = try CheckerRun.run(initialMachines: [root], maximumStates: 3, checking: checks,
                                         stopOnViolation: false) { _ in }
        var evidence = try #require(summary.runEvidence as? RunEvidence<OrderedChoiceProbe>)
        #expect(summary.states == 1 && summary.edges == 1)
        #expect(!evidence.stutters && !evidence.incomplete)
        let arrival = OrderedChoiceProbe(snapshot: 1, expansions: root.expansions, attempts: root.attempts)
        #expect(root.expansions.withLock { $0 } == [0])
        for _ in 0..<2 {
            let answer = try CheckerRun.service(from: [root, arrival], maximumStates: 2, evidence: &evidence)
            #expect(answer == false)
            #expect(root.expansions.withLock { $0 } == [0, 1])
        }
    }

    @Test("Linked actor turns retain the physical slot of a step that delivers an output")
    func preservesLinkedStep() throws {
        typealias Bell = LinkedDoorbell.Machine
        let start = try Bell.makeMachine()
        var checks = ModelChecks<Bell.Property>(properties: [], checkDeadlock: false)
        for collect in [false, true] {
            checks.collectRuns = collect
            let run = try CheckerRun.validate(initialMachines: [start], maximumStates: 1_000,
                checking: checks.retainingGraph, stopOnViolation: false, stopOnReachability: false,
                fairness: [], retaining: true) { _ in }
            let retained = try #require(run.graph)
            let native = try retained.project(machine: start, starts: [start], checking: checks,
                behavior: .initialAndNext, fairness: [], summary: run.summary)
            let transitions = native.transitions
            let runs = run.summary.runEvidence as? RunEvidence<Bell>
            #expect((runs != nil) == collect)
            func inspect(_ source: Bell) throws -> [MachineStep<Bell>] {
                var raw: [MachineStep<Bell>] = []
                try source.visitOutcomes(for: nil) { outcome in
                    if case .step(let move) = outcome { raw.append(move) }
                    return true
                }
                let keys = raw.map(MachineStepKey<Bell>.init)
                let accepted = try #require(transitions[source.snapshot])
                #expect(accepted.map(\.action) == keys.map(\.action))
                #expect(accepted.map(\.target) == keys.map(\.snapshot))
                if let runs {
                    let vertex = try #require(runs.sources.first { $0.machine.snapshot == source.snapshot })
                    #expect(vertex.complete)
                    let turns = runs.turns[vertex.turns]
                    #expect(turns.map(\.inside) == keys.map(\.inside))
                    #expect(turns.map(\.action) == keys.map(\.action))
                    #expect(turns.map { runs.sources[$0.target].machine.snapshot } == keys.map(\.snapshot))
                    #expect(!runs.stutters)
                }
                return raw
            }
            let inputs = try inspect(start)
            let press = try #require(inputs.first { $0.inside == nil })
            let questions = try inspect(press.successor)
            let delivery = try #require(questions.first { $0.inside == 2 })
            let answers = try inspect(delivery.successor)
            let reply = try #require(answers.first { $0.inside == 1 })
            #expect(reply.outputs.count == 1)
            #expect(reply.successor.snapshot != delivery.successor.snapshot)
        }
    }

    @Test("Equal endpoints and equal labels retain three admissions in callback order")
    func parallelPermissions() throws {
        var root = start()
        root.parallel = true
        var checks = ModelChecks<OrderedChoiceProbe.Property>(properties: [], checkDeadlock: false)
        checks.collectRuns = true
        let result = try CheckerRun.run(initialMachines: [root], maximumStates: 2, checking: checks,
                                        stopOnViolation: false) { _ in }
        #expect(result.edges == 1)
        var evidence = try #require(result.runEvidence as? RunEvidence<OrderedChoiceProbe>)
        #expect(!evidence.incomplete)
        let negative = try CheckerRun.service(from: [root], maximumStates: 2, evidence: &evidence)
        #expect(negative == false)
        let first = try evidence.holds(root)
        #expect(first)
        #expect(root.stateReads.withLock { $0 } == [0])
        #expect(root.decisions.withLock { $0 } == [false, true, false])
        #expect(root.expansions.withLock { $0 } == [0, 1])
    }
}
