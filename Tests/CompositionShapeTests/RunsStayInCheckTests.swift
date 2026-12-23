import Foundation
@_spi(Checking) @testable import SwiftTLA
import Testing

// Alex's rule: the app cannot do anything the checker can't, but the checker can do a bit more.
//
// This test runs each working shape in a real `MachineActor`, with random inputs and the actor's own random picks,
// records every step the actor and its `@Linked` members' actors commit, and confirms each one against `#check`'s own
// graph of the shape: the run starts at a start of the check, each step leaves the state the step before it reached,
// and each step is an edge of the graph (an input step, an edge labelled with that input). For a shape whose graph
// equals TLC's graph of its export (`CompositionShapeTests`), that also puts every run inside TLC's graph.
//
// Today every step of one actor and its members is published under one lock, so the steps have one order and the run
// is one path. CI runs a few fixed seeds; `SWIFTTLA_RUN_SEEDS=500 swift test --filter RunsStayInCheck` runs more.

/// What a run did that the check did not allow, or nil.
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
        let source: Machine.Snapshot
        let target: Machine.Snapshot
    }

    let starts: Set<Machine.Snapshot>
    /// Each edge, with the actions that label it.
    let edges: [Edge: [Machine.Action]]

    init(_ graph: ReachabilityGraph<Machine>) {
        starts = graph.initialStates
        var edges: [Edge: [Machine.Action]] = [:]
        graph.forEachEdge { source, action, target in edges[Edge(source: source, target: target), default: []].append(action) }
        self.edges = edges
    }

    /// Why `steps`, a run from `start`, is not a path of the graph; nil when it is.
    func refuses(_ steps: [CommittedStep<Machine>], from start: Machine.Snapshot) -> String? {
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
        return nil
    }
}

/// How a run is driven: the real actor, or a planted runtime that breaks the rule.
enum Runtime: Sendable {
    case machineActor
    /// Takes inputs one after another and never the inside steps after them, so an input arrives while the model still
    /// has a step to take: a step the check never takes, since a model takes an input only when quiet.
    case plantedEarlyInput
}

enum RunsStayInCheck {
    static var seeds: [UInt64] {
        let count = ProcessInfo.processInfo.environment["SWIFTTLA_RUN_SEEDS"].flatMap(Int.init) ?? 4
        return (0..<UInt64(count)).map { $0 &* 0x5851_F42D_4C95_7F2D &+ 1 }
    }

    static let inputsPerRun = 12

    static func confirm<Machine: ActorMachine>(
        _ graph: CheckedGraph<Machine>, starts: [Machine], seeds: [UInt64], runtime: Runtime
    ) async throws -> RunVerdict {
        var verdict = RunVerdict()
        for seed in seeds {
            for start in starts {
                var random = SeededRandom(seed: seed)
                let log = StepLog<Machine>()
                switch runtime {
                case .machineActor:
                    try await runActor(start, log: log, random: &random, verdict: &verdict)
                case .plantedEarlyInput:
                    try plantedRun(start, log: log, random: &random, verdict: &verdict)
                }
                let steps = log.all
                verdict.runs += 1
                verdict.steps += steps.count
                verdict.inputs += steps.filter { $0.input != nil }.count
                if let why = graph.refuses(steps, from: start.snapshot) { verdict.outside.append("seed \(seed): \(why)") }
            }
        }
        return verdict
    }

    private static func runActor<Machine: ActorMachine>(
        _ start: Machine, log: StepLog<Machine>, random: inout SeededRandom, verdict: inout RunVerdict
    ) async throws {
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
            guard let input = try await actor.enabledActions().randomElement(using: &random) else { break }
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

    /// The planted runtime: the library's own run pieces, put together wrongly.
    private static func plantedRun<Machine: ActorMachine>(
        _ start: Machine, log: StepLog<Machine>, random: inout SeededRandom, verdict: inout RunVerdict
    ) throws {
        var generator = SeededRandom(seed: random.next())
        var run = MachineRun<Machine>(picking: ChoicePicker(using: &generator))
        var machine = start
        func insideStep() throws -> Bool {
            let before = machine.snapshot
            guard let taken = try run.take(&machine) else { return false }
            if case .copy(let outcome) = taken.taken { machine = outcome.machine }
            log.append(CommittedStep(input: nil, before: before, after: machine.snapshot))
            return true
        }
        while try insideStep() {}
        for _ in 0..<inputsPerRun {
            guard let input = try machine.enabledActions().randomElement(using: &random) else { break }
            let before = machine.snapshot
            machine = try run.input(input, to: machine).machine
            log.append(CommittedStep(input: input, before: before, after: machine.snapshot))
            // The fault: no inside step before the next input.
        }
    }
}

@Suite("A running model takes only steps its check took")
struct RunsStayInCheckTests {
    /// Every shape that works: its recorded runs are paths of its check.
    @Test(arguments: compiledShapes.filter { $0.gap == nil })
    func recordedRunsArePathsOfTheCheck(_ shape: CompiledShape) async throws {
        let verdict = try await shape.confirmRuns(RunsStayInCheck.seeds, .machineActor)
        #expect(verdict.outside.isEmpty && verdict.stopped.isEmpty, "\(shape.name): \(verdict)")
        #expect(verdict.steps > 0, "\(shape.name) took no step: the test confirmed nothing")
    }

    /// The test can fail: a runtime that takes the next input before the model has taken its inside steps is caught.
    @Test(arguments: ["T_O1_PNN", "WO_O1_PNN"])
    func aRuntimeThatTakesInputsEarlyIsCaught(_ name: String) async throws {
        let shape = try #require(compiledShapes.first { $0.name == name })
        let verdict = try await shape.confirmRuns(RunsStayInCheck.seeds, .plantedEarlyInput)
        #expect(!verdict.outside.isEmpty, "\(name): the planted runtime was not caught: \(verdict)")
    }
}
