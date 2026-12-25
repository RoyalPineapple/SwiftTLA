import Foundation
import SwiftTLA
import GateRecordFixtures
#if canImport(PortRegistry)
import PortRegistry
import UpstreamParity
#endif

/// SPREAD=1: times today's checker and the composed Checker on a spread of models, safety claims only, each alone.
/// REPS runs each (default 3) and prints the fastest. SIDE=today or SIDE=composed runs one side only, and the last line
/// gives the process's peak memory. PORTS=id,id picks ports (with SWIFTTLA_UPSTREAM_EXAMPLES=1); the default is a few.
enum Spread {
    static func run() throws {
        let environment = ProcessInfo.processInfo.environment
        let budget = Int(environment["BUDGET"] ?? "") ?? 2_000_000
        let reps = Int(environment["REPS"] ?? "") ?? 3
        let side = environment["SIDE"]
        func time(_ body: () throws -> Void) rethrows -> Double {
            let start = Date()
            try body()
            return Date().timeIntervalSince(start)
        }
        func measure<Machine: StateMachine>(_ name: String, _ machines: [Machine], _ checking: ModelChecks<Machine.Property>,
                                            identify: ((Machine, Int) throws -> AnyHashable)? = nil) throws {
            guard let first = machines.first else { return }
            let temporal = Set(try first.temporalProperties(checking: checking.properties).keys)
            let safety = ModelChecks(properties: checking.properties.subtracting(temporal),
                                     checkDeadlock: checking.checkDeadlock, globalFreeze: checking.globalFreeze)
            var today = Double.infinity, composed = Double.infinity
            var states = 0, verdict = "", todayVerdict = ""
            for _ in 0..<reps {
                if side != "composed" {
                    today = min(today, try time {
                        let report = try CheckReport(initial: machines, checking: safety, maximumStates: budget,
                            behavior: .specification, fairness: nil,
                            search: (identity: .fullSnapshot, viewOperator: nil,
                                     run: ReachabilityGraph.search(machines, maximumStates: budget)))
                        switch report.outcome {
                        case .exhausted(let graph): todayVerdict = "holds \(graph.stateCount)"
                        case .counterexample(let example):
                            todayVerdict = example.violations.contains(.deadlock) ? "deadlock" : "broken"
                        case .incomplete: todayVerdict = "undecided"
                        }
                    })
                }
                if side != "today" {
                    composed = min(composed, try time {
                        let run = try ComposedRun(machines, properties: safety.properties, budget: budget,
                                                  checkDeadlock: safety.checkDeadlock, identify: identify,
                                                  freeze: safety.globalFreeze)
                        states = run.stored.count
                        verdict = "\(run.verdict ?? "none") \(run.verdict == "holds" ? "\(states)" : "")"
                    })
                }
            }
            func seconds(_ value: Double) -> String { value.isFinite ? String(format: "%.3f s", value) : "-" }
            print("\(name): today \(seconds(today)) [\(todayVerdict)], composed \(seconds(composed)) [\(verdict)]"
                + (identify == nil ? "" : " (view: today ignores it)"))
        }
        func scenario<Scenario: ModelValidationScenario>(_ scenario: Scenario, port: String) throws {
            guard scenario.behavior == .specification, scenario.checkingMode == .exhaustive,
                  !scenario.usesSampledInitialStates else { return }
            let identify: ((Scenario.Machine, Int) throws -> AnyHashable)? = scenario.usesView ? { machine, level in
                AnyHashable(try scenario.formalIdentityProjection(of: machine.snapshot, using: machine, atLevel: level))
            } : nil
            try measure("\(port)/\(scenario.name)", try scenario.initialMachines(), scenario.checking, identify: identify)
        }
        let only = environment["ONLY"]
        if only == nil || only == "Deli" {
            try measure("Deli", [try Deli.Machine.makeMachine()],
                        .init(properties: Set(Deli.Machine.Property.allCases), checkDeadlock: false))
        }
        if only == nil || only == "ComposedGrid" {
            try measure("ComposedGrid", [try ComposedGrid.Machine.makeMachine()],
                        .init(properties: Set(ComposedGrid.Machine.Property.allCases), checkDeadlock: true))
        }
        #if canImport(PortRegistry)
        let picked = Set((environment["PORTS"] ?? "boulanger,bakery,kvsnap,n-queens,multicar-elevator,die-hardest,dining-philosophers").split(separator: ",").map(String.init))
        for port in publishedPorts().models where picked.contains(port.id) || picked.contains("all") {
            for each in try port.scenarios() {
                do { try scenario(each, port: port.id) } catch { print("FAILED \(port.id)/\(each.name): \(error)") }
            }
        }
        #endif
        if let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8),
           let peak = status.split(separator: "\n").first(where: { $0.hasPrefix("VmHWM") }) {
            print("peak memory (\(side ?? "both")): \(peak.dropFirst(6).trimmingCharacters(in: .whitespaces))")
        }
    }
}
