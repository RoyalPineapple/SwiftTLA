import Foundation
import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLACompiler
import Testing

/// The fair scheduler's decision: only an enabled process runs, the order stays a permutation, a process that stays
/// enabled runs under either rule, and oldest first bounds how often an enabled process is passed over. The runtime's
/// scheduler makes the model's picks step for step.
struct FairSchedulingTests {
    private typealias Machine = FairScheduling.Machine

    private static func scenario(count: Int, oldestFirst: Bool) -> Machine.ValidationScenario {
        .run("\(oldestFirst ? "OldestFirst" : "RoundRobin")\(count)",
             configuration: .init(count: count, oldestFirst: oldestFirst),
             checking: Set(Machine.Property.allCases))
    }

    @Test("Every reachable state keeps the claims, and a process that stays enabled runs",
          arguments: [1, 2, 3], [false, true])
    func everyReachableStateKeepsTheClaims(count: Int, oldestFirst: Bool) throws {
        let report = try Self.scenario(count: count, oldestFirst: oldestFirst).checkReport(maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        #expect(graph.temporalResults[.enabledProcessRuns]?.status == .satisfied)
        let states = graph.transitions.keys.map(\.state)
        // Every action is taken somewhere and every enabled set is reached: the model is not vacuous.
        let taken = Set(graph.transitions.values.flatMap { edges in edges.map { $0.action } })
        let inputs = (1...count).flatMap { process -> [Machine.Action] in
            [.enable(process: process), .disable(process: process)]
        }
        #expect(taken == Set(inputs + [.pick]))
        #expect(Set(states.map(\.enabled)).count == 1 << count)
        // Oldest first passes a process over at most count - 1 times, and that bound is reached. Round robin
        // keeps it for two processes and loses it from three on: the counter reaches its cap.
        let overtaken = Set(states.map { $0.overtaken.max() ?? 0 })
        let expected = oldestFirst || count < 3 ? Set(0..<count) : Set(0...count)
        #expect(overtaken == expected)
        print("FairScheduling: \(count) processes, \(oldestFirst ? "oldest first" : "round robin"), "
            + "\(graph.transitions.count) states")
    }

    /// Sends the steps to a fresh machine for three processes.
    private func replay(_ steps: [Machine.Action], oldestFirst: Bool) throws -> FairScheduling.State {
        var machine = try Machine.makeMachine(configuration: .init(count: 3, oldestFirst: oldestFirst))
        for step in steps { try machine.send(step) }
        return machine.state
    }

    @Test("Round robin lets the environment pass a process over again and again; oldest first does not")
    func roundRobinIsNotStronglyFair() throws {
        // Process 1 is enabled at every pick that runs 3 and disabled at every pick that runs 2.
        let start: [Machine.Action] = [.enable(process: 2), .pick, .enable(process: 1), .enable(process: 3)]
        let round: [Machine.Action] = [.pick, .disable(process: 1), .pick, .enable(process: 1)]
        let robin = try replay(start + round + round + round, oldestFirst: false)
        #expect(robin.ran == 2)
        #expect(robin.overtaken[0] == 3)
        // Oldest first runs process 1 at the first pick at which it is enabled: it has never run.
        let oldest = try replay(start + [.pick], oldestFirst: true)
        #expect(oldest.ran == 1)
        #expect(oldest.overtaken[0] == 0)
    }

    @Test("Nothing is picked while no process is enabled")
    func nothingIsPickedWhileNoneIsEnabled() throws {
        #expect(throws: (any Error).self) { _ = try replay([.pick], oldestFirst: true) }
        #expect(throws: (any Error).self) { _ = try replay([.enable(process: 1), .disable(process: 1), .pick], oldestFirst: false) }
    }

    /// Every ordering of `1...count`.
    private static func permutations(_ count: Int) -> [[Int]] {
        guard count > 0 else { return [[]] }
        return permutations(count - 1).flatMap { shorter in
            (0...shorter.count).map { place in
                var longer = shorter
                longer.insert(count, at: place)
                return longer
            }
        }
    }

    @Test("The decision is the rule written out by hand, for every order and enabled set of up to four processes",
          arguments: 1...4)
    func decisionIsTheRule(count: Int) {
        let subsets = (1..<(1 << count)).map { bits in Set((1...count).filter { bits & (1 << ($0 - 1)) != 0 }) }
        for order in Self.permutations(count) {
            for enabled in subsets {
                // Oldest first: the enabled process earliest in the order.
                let oldest = order.first { enabled.contains($0) }
                #expect(FairScheduling.nextToRun(order: order, enabled: enabled, oldestFirst: true) == oldest)
                // Round robin: the smallest enabled number above the last to run, else the smallest enabled number.
                let last = order[count - 1]
                let robin = enabled.filter { $0 > last }.min() ?? enabled.min()
                #expect(FairScheduling.nextToRun(order: order, enabled: enabled, oldestFirst: false) == robin)
            }
        }
    }

    @Test("The runtime scheduler makes the model's picks step for step", arguments: [false, true])
    func runtimeSchedulerMakesTheModelsPicks(oldestFirst: Bool) throws {
        let count = 4
        var machine = try Machine.makeMachine(configuration: .init(count: count, oldestFirst: oldestFirst))
        var scheduler = FairProcessScheduler(count: count, rule: oldestFirst ? .oldestFirst : .roundRobin)
        // A fixed linear congruential sequence of enabled sets, so the run is the same every time.
        var seed: UInt64 = 0x5eed
        for _ in 0..<500 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let bits = Int(seed >> 59) & ((1 << count) - 1)
            let enabled = Set((1...count).filter { bits & (1 << ($0 - 1)) != 0 })
            for process in 1...count where enabled.contains(process) != machine.state.enabled.contains(process) {
                try machine.send(enabled.contains(process) ? .enable(process: process) : .disable(process: process))
            }
            let picked = scheduler.pick(among: enabled)
            if enabled.isEmpty {
                #expect(picked == nil)
                #expect(try !machine.isEnabled(.pick))
            } else {
                try machine.send(.pick)
                #expect(picked == machine.state.ran)
            }
            #expect(scheduler.order == machine.state.order)
        }
    }

    @Test("The model renders to TLA+ with every claim", arguments: [false, true])
    func modelRendersToTLA(oldestFirst: Bool) throws {
        let source = packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/FairScheduling.swift")
        let rendered = try CompiledModel(contentsOf: source, declarationNamed: "FairScheduling")
            .render(validation: Self.scenario(count: 3, oldestFirst: oldestFirst))
        let bundle = try rendered.tlaBundle(checking: rendered.checkNames, checkDeadlock: false)
        #expect(bundle.root.tla.contains("enabledProcessRuns"))
        #expect(bundle.root.tla.contains("boundedOvertaking"))
    }

    /// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
    @Test("TLC checks every claim of the exported model and finds the states our checker finds",
          .enabled(if: pinnedTLCIsInstalled),
          arguments: [2, 3], [false, true])
    func tlcChecksTheClaims(count: Int, oldestFirst: Bool) throws {
        let scenario = Self.scenario(count: count, oldestFirst: oldestFirst)
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let source = packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/FairScheduling.swift")
        let rendered = try CompiledModel(contentsOf: source, declarationNamed: "FairScheduling")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(
            rendered, id: "fair-scheduling-\(count)-\(oldestFirst ? "oldest" : "robin")")
        #expect(distinct == graph.transitions.count, "TLC and the native checker disagree on the state count\n\(stdout)")
    }
}
