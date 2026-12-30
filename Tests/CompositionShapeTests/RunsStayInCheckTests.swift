import Foundation
@_spi(Checking) @testable import SwiftTLA
import Testing

// Alex's rule: the app cannot do anything the checker can't, but the checker can do a bit more.
//
// This test runs each working shape in a real `MachineActor`, sending random actions of the check (a send the model
// does not take now must change nothing) with the actor's own random picks,
// records every step the actor and its `@Linked` members' actors commit, and confirms each one against `#check`'s own
// graph of the shape: the run starts at a start of the check, each step leaves the state the step before it reached,
// and each step is an edge of the graph (an input step, an edge labelled with that input). For a shape whose graph
// equals TLC's graph of its export (`CompositionShapeTests`), that also puts every run inside TLC's graph.
//
// Today every step of one actor and its members is published under one lock, so the steps have one order and the run
// is one path. CI runs a few fixed seeds; `SWIFTTLA_RUN_SEEDS=500 swift test --filter RunsStayInCheck` runs more.

/// What the runs of one shape did, and every step of them the check did not take.
struct RunVerdict: Sendable, CustomStringConvertible {
    var runs = 0
    var steps = 0
    var inputs = 0
    var refused = 0
    var stopped: [String] = []
    var outside: [String] = []
    var description: String {
        "\(runs) runs, \(steps) steps (\(inputs) inputs), \(refused) refused sends, stopped: \(stopped.prefix(2)), outside: \(outside.prefix(3))"
    }
}

/// A generator that repeats for one seed (SplitMix64).
struct SeededRandom: RandomNumberGenerator, Sendable {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

/// The steps of one run, in the order the machine published them.
final class StepLog<Machine: StateMachine>: Sendable {
    private let steps = Locked<[CommittedStep<Machine>]>([])
    func append(_ step: CommittedStep<Machine>) { steps.withLock { $0.append(step) } }
    var all: [CommittedStep<Machine>] { steps.withLock { $0 } }
}

/// `#check`'s graph of one shape, as the confirmation reads it.
struct CheckedGraph<Machine: StateMachine>: Sendable {
    struct Edge: Hashable, Sendable {
        let source: Machine.Identity
        let target: Machine.Identity
    }

    let starts: Set<Machine.Identity>
    /// Each edge, with the actions that label it.
    let edges: [Edge: [Machine.Action]]
    /// Every action that labels an edge: what a run tries to send. A send of one that is not an input now is refused.
    let actions: [Machine.Action]

    init(_ graph: ReachabilityGraph<Machine>) {
        starts = graph.initialStates
        var edges: [Edge: [Machine.Action]] = [:]
        graph.forEachEdge { source, action, target in edges[Edge(source: source, target: target), default: []].append(action) }
        self.edges = edges
        var seen: Set<Machine.Action> = []
        actions = edges.values.flatMap { $0 }.filter { seen.insert($0).inserted }
    }

    /// Why `steps`, a run from `start`, is not a path of the graph; nil when it is.
    func refuses(_ steps: [CommittedStep<Machine>], from start: Machine.Identity, requireTerminal: Bool) -> String? {
        guard starts.contains(start) else { return "the run starts outside the check's starts" }
        var at = start
        for (number, step) in steps.enumerated() {
            guard step.before == at else { return "step \(number + 1) does not leave the state step \(number) reached" }
            guard let actions = edges[Edge(source: step.before, target: step.after)] else {
                return "step \(number + 1)\(step.input.map { " (input \($0))" } ?? "") is not an edge of the check"
            }
            if let input = step.input, !actions.contains(input) {
                return "step \(number + 1) takes input \(input), but the check's edge is labelled \(actions)"
            }
            at = step.after
        }
        if requireTerminal && edges.keys.contains(where: { $0.source == at }) {
            return "the actor settled with another step enabled"
        }
        return nil
    }
}

/// How a run is driven: the real actor, or a planted runtime that breaks the rule.
enum Runtime: Sendable {
    case machineActor
    /// Computes each step from the machine as it was one step ago and publishes the result over the newer machine:
    /// the lost update a runtime gets when two actors take steps without the machine's lock.
    case plantedStaleWrite
}

enum RunsStayInCheck {
    static var seeds: [UInt64] {
        let count = ProcessInfo.processInfo.environment["SWIFTTLA_RUN_SEEDS"].flatMap(Int.init) ?? 4
        return (0..<UInt64(count)).map { $0 &* 0x5851_F42D_4C95_7F2D &+ 1 }
    }

    static let inputsPerRun = 24

    static func confirm<Machine: ActorMachine & ScheduledSystem>(
        _ graph: CheckedGraph<Machine>, starts: [Machine], seeds: [UInt64], runtime: Runtime, requireTerminal: Bool
    ) async throws -> RunVerdict where Machine.Gateway == NoServices {
        switch runtime {
        case .machineActor:
            try await confirm(graph, starts: starts, seeds: seeds, requireTerminal: requireTerminal, drive: runActor)
        case .plantedStaleWrite:
            try await confirm(graph, starts: starts, seeds: seeds, requireTerminal: requireTerminal, drive: staleRun)
        }
    }

    fileprivate static func confirm<Machine: ActorMachine>(
        _ graph: CheckedGraph<Machine>, starts: [Machine], seeds: [UInt64], requireTerminal: Bool,
        drive: (Machine, [Machine.Action], StepLog<Machine>, inout SeededRandom, inout RunVerdict) async throws -> Void
    ) async throws -> RunVerdict where Machine.Gateway == NoServices {
        var verdict = RunVerdict()
        for seed in seeds {
            for start in starts {
                var random = SeededRandom(seed: seed)
                let log = StepLog<Machine>()
                try await drive(start, graph.actions, log, &random, &verdict)
                let steps = log.all
                verdict.runs += 1
                verdict.steps += steps.count
                verdict.inputs += steps.filter { $0.input != nil }.count
                if let why = graph.refuses(steps, from: start.snapshot, requireTerminal: requireTerminal) { verdict.outside.append("seed \(seed): \(why)") }
            }
        }
        return verdict
    }

    fileprivate static func runActor<Machine: ActorMachine>(
        _ start: Machine, sending actions: [Machine.Action], log: StepLog<Machine>, random: inout SeededRandom,
        verdict: inout RunVerdict
    ) async throws where Machine.Gateway == NoServices {
        let actor: MachineActor<Machine>
        do {
            actor = try await MachineActor(machine: start, using: SeededRandom(seed: random.next()),
                                           observing: { log.append($0) }, handler: { _, _, _ in })
        } catch let error as MachineActorError {
            verdict.stopped.append("start: \(error)")
            return
        }
        for _ in 0..<inputsPerRun {
            // Half the time wait for the linked members, half the time send while they may still be running.
            if Bool.random(using: &random) { try? await actor.settle() }
            // Any action of the check, enabled or not: a send the model does not take now must change nothing.
            guard let input = actions.randomElement(using: &random) else { break }
            do {
                try await actor.send(input)
            } catch let error as MachineActorError {
                if case .stopped = error { verdict.stopped.append("\(error)"); break }
                verdict.refused += 1
            } catch {
                // Advisory: a linked member's step may have disabled the input since it was read.
                verdict.refused += 1
            }
        }
        do { try await actor.settle() } catch { verdict.stopped.append("\(error)") }
    }

    /// The planted lost update: every step is computed from the machine before the last step.
    private static func staleRun<Machine: ActorMachine & ScheduledSystem>(
        _ start: Machine, sending actions: [Machine.Action], log: StepLog<Machine>, random: inout SeededRandom,
        verdict: inout RunVerdict
    ) throws {
        var generator = SeededRandom(seed: random.next())
        var order = _TurnOrder()
        let run = MachineRun<Machine>(picking: ChoicePicker(using: &generator))
        var (previous, machine) = (start, start)
        func commit(_ input: Machine.Action?, _ after: Machine) {
            log.append(CommittedStep(input: input, before: machine.snapshot, after: after.snapshot))
            (previous, machine) = (machine, after)
        }
        // Use the actor's run boundaries and scheduler. Only the value read for each move is stale.
        var remaining = inputsPerRun
        func settle(_ active: inout _TurnOrder) throws {
            while remaining > 0, let taken = try run.take(previous, schedule: &active) {
                remaining -= 1
                commit(nil, taken.taken.machine)
            }
        }
        try order.withRun(.actor, settle)
        while remaining > 0, let input = actions.randomElement(using: &random) {
            remaining -= 1
            guard try previous._acceptsArguments(input) else {
                verdict.refused += 1
                continue
            }
            try order.withRun(.actor) { active in
                let outcome: MachineRun<Machine>.Outcome
                do {
                    outcome = try run.input(input, to: previous, admitted: true)
                } catch GeneratedMachineError.noMatchingSuccessor {
                    verdict.refused += 1
                    return
                }
                try active.execution.commitInput()
                commit(input, outcome.machine)
                try settle(&active)
            }
        }
    }
}

/// A model without members, as the members of the shapes are: a running model may take its run on its own struct.
struct SingleModel: Sendable, CustomTestStringConvertible {
    let name: String
    let confirmRuns: @Sendable (_ seeds: [UInt64]) async throws -> RunVerdict
    var testDescription: String { name }

    init<Machine: ActorMachine>(_ name: String, starts: @escaping @Sendable () throws -> [Machine])
    where Machine.Property: CaseIterable, Machine.Gateway == NoServices {
        self.name = name
        confirmRuns = { seeds in
            let starts = try starts()
            let report = try CheckRequest<Machine>(name, checking: [], deadlock: nil,
                starts: { _ in starts }).checkReport(maximumStates: 100_000)
            guard case .exhausted(let graph) = report.outcome else { throw Unfinished(description: "\(report)") }
            return try await RunsStayInCheck.confirm(CheckedGraph(graph), starts: starts, seeds: seeds,
                                                      requireTerminal: false, drive: RunsStayInCheck.runActor)
        }
    }
}

let singleModels: [SingleModel] = [
    .init("M_NNN") { try M_NNN.initialMachines() }, .init("M_PNN") { try M_PNN.initialMachines() }, .init("M_NNN_Q") { try M_NNN_Q.initialMachines() },
    .init("M_PNN_Q") { try M_PNN_Q.initialMachines() }, .init("Bell") { try Bell.initialMachines() }, .init("Svc") { try Svc.initialMachines() }
]

@Suite("A running model takes only steps its check took")
struct RunsStayInCheckTests {
    /// Closed processes must finish at an actual sink of the checked graph.
    @Test(arguments: compiledShapes.filter { $0.name.hasPrefix("AW_") })
    func awaitedRunFinishes(_ shape: CompiledShape) async throws {
        try await recordedRunsArePathsOfTheCheck(shape)
    }

    @Test(arguments: compiledShapes.filter { !$0.name.hasPrefix("AW_") })
    func recordedRunsArePathsOfTheCheck(_ shape: CompiledShape) async throws {
        let verdict = try await shape.confirmRuns(RunsStayInCheck.seeds, .machineActor)
        #expect(verdict.outside.isEmpty && verdict.stopped.isEmpty, "\(shape.name): \(verdict)")
        #expect(verdict.steps > 0, "\(shape.name) took no step: the test confirmed nothing")
    }

    /// Every model without members that the shapes hold, run on its own.
    @Test(arguments: singleModels)
    func recordedRunsOfSingleModelsArePathsOfTheCheck(_ model: SingleModel) async throws {
        let verdict = try await model.confirmRuns(RunsStayInCheck.seeds)
        #expect(verdict.outside.isEmpty && verdict.stopped.isEmpty, "\(model.name): \(verdict)")
        #expect(verdict.steps > 0, "\(model.name) took no step: the test confirmed nothing")
    }

    /// The test can fail: a runtime that loses an update, as two actors do without the machine's lock, is caught on
    /// every shape.
    @Test(arguments: compiledShapes)
    func aRuntimeThatLosesAnUpdateIsCaught(_ shape: CompiledShape) async throws {
        let verdict = try await shape.confirmRuns(RunsStayInCheck.seeds, .plantedStaleWrite)
        #expect(!verdict.outside.isEmpty, "\(shape.name): the planted runtime was not caught: \(verdict)")
    }
}
