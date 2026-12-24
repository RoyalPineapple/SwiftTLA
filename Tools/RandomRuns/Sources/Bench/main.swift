import DeliMenu
import Foundation
import SwiftTLA

// bench complete <menu> <plant> <maxStates>
// bench random <menu> <plant> <picker> <seed> <budgetSeconds> <maxDepth>
// menu: letters b g r h (blt, grilledCheese, reuben, hotDog), e.g. "bgrh" for the whole menu.
typealias M = Deli.Machine
let args = CommandLine.arguments
func menu(_ letters: String) -> Set<MenuItem> {
    Set(letters.compactMap { ["b": .blt, "g": .grilledCheese, "r": .reuben, "h": .hotDog][$0] })
}
func seconds(_ d: Duration) -> Double { Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18 }
let starts = try M.initialMachines(configuration: .init(menu: menu(args[2]), plant: Int(args[3])!))
let claims = Set(M.invariantProperties)


switch args[1] {
case "complete":
    let clock = ContinuousClock()
    let began = clock.now
    // A plain breadth-first search over the same successor function: every state, shortest finding first.
    var seen: Set<M.Snapshot> = Set(starts.map(\.snapshot))
    var level = starts
    var depth = 0
    var summary = ""
    let limit = Int(args[4])!
    search: while !level.isEmpty {
        var next: [M] = []
        for machine in level {
            for (_, successor) in try machine.successors() where seen.insert(successor.snapshot).inserted {
                let broken = try successor.violatedInvariants(checking: claims, atLevel: depth + 2)
                if !broken.isEmpty {
                    summary = "violated \(broken.map { M.formalPropertyNames[$0] ?? "\($0)" }) at depth \(depth + 1), \(seen.count) states seen"
                    break search
                }
                next.append(successor)
                if seen.count >= limit { summary = "stopped at \(seen.count) states, depth \(depth + 1)"; break search }
            }
        }
        level = next
        depth += 1
    }
    if summary.isEmpty { summary = "held, \(seen.count) states, depth \(depth - 1)" }
    print("complete menu=\(args[2]) plant=\(args[3]): \(summary) in \(String(format: "%.1f", seconds(clock.now - began))) s")
case "random":
    let picker = Picker(rawValue: args[4])!
    let runs = RandomRuns(starts: starts, claims: claims, picker: picker, seed: UInt64(args[5])!,
                          maximumDepth: Int(args[7])!)
    let report = try runs.run(budgetSeconds: Double(args[6])!)
    var line = "random menu=\(args[2]) plant=\(args[3]) picker=\(picker) seed=\(args[5]): "
    line += "runs=\(report.runs) steps=\(report.steps) distinct=\(report.distinctStates) "
    line += String(format: "time=%.2f ", report.seconds)
    if let finding = report.finding {
        let names = finding.claims.map { M.formalPropertyNames[$0] ?? "\($0)" }
        line += "FOUND \(names) run=\(finding.run) length=\(finding.steps.count)"
        let clock = ContinuousClock()
        let began = clock.now
        var shortener = Shortener<M>(claims: claims)
        let short = try shortener.shorten(finding)
        line += String(format: " shortened=%d replays=%d shortenTime=%.2f", short.count, shortener.replays, seconds(clock.now - began))
        print(line); fflush(nil)
        if args.count > 8 {
            for step in short { print("  ", step.action) }
        }
    } else {
        line += "nothing found"
        print(line); fflush(nil)
    }
case "live":
    // bench live <menu> <plant> <seed> <traces> <maxDepth>: the library's MachineSimulator, judging the
    // "every buzzer comes back" claim on each run's own loops.
    let property = M.Property.allCases.first { (M.formalPropertyNames[$0] ?? "\($0)").contains("everyBuzzerComesBack") }!
    var random = SplitMix64(seed: UInt64(args[4])!)
    let clock = ContinuousClock()
    let began = clock.now
    let result = try MachineSimulator.run(initialMachines: starts, maximumDepth: Int(args[6])!, traceCount: Int(args[5])!,
                                          checking: ModelChecks(properties: [property], checkDeadlock: false), using: &random)
    let verdict: String
    switch result {
    case .temporalCounterexample(_, _, let trace): verdict = "FOUND loop, trace length \(trace.count)"
    case .counterexample(let c): verdict = "safety \(c.violations)"
    case .inconclusive(let trace, let reason): verdict = "nothing (last trace \(trace.count), \(reason))"
    }
    print("live menu=\(args[2]) plant=\(args[3]) seed=\(args[4]): \(verdict) in \(String(format: "%.1f", seconds(clock.now - began))) s")
default:
    print("unknown mode")
}
