import Foundation
import Testing

/// Compares generated `@TLAModel` machines with an independent reference semantics.
///
/// `Tools/ReferenceSemantics` generates random programs in a small core of the DSL and
/// records, in `Tests/Fixtures/ReferenceSemantics/corpus.json`, each program's Swift source
/// and what a deliberately simple Python interpreter says the program means. This suite
/// compiles the sources as an external client of the public API, explores each generated
/// machine with `MachineValidator` and `ReachabilityGraph`, and compares the results.
/// States are compared by their application-visible `State`; hidden control state enters
/// only through the number of complete snapshots. See `Documentation/ReferenceSemantics.md`.
@Suite("Reference semantics differential corpus")
struct ReferenceSemanticsDifferentialTests {
    @Test("Each generated machine explores the graph the reference semantics gives its program")
    func generatedMachinesMatchReferenceSemantics() throws {
        let corpus = try ReferenceSemanticsCorpusFile.load()
        try #require(corpus.models.count == corpus.generator.count)
        try #require(!corpus.models.isEmpty)
        let batch = try runReferenceSemanticsObserver(corpus.models)
        if batch.status == 0 {
            compare(corpus.models, with: batch.output)
            return
        }
        // One model the compiler rejects must not hide the verdicts of the others.
        Issue.record("The combined corpus did not compile or run; checking each model alone.\n\(batch.output)")
        for model in corpus.models {
            let single = try runReferenceSemanticsObserver([model])
            if single.status == 0 {
                compare([model], with: single.output)
            } else {
                Issue.record("\(model.name) did not compile or run as a generated client:\n\(single.output)")
            }
        }
    }

    @Test("The committed corpus is the generator output for its recorded seed and the reference passes its unit tests")
    func committedCorpusMatchesGenerator() throws {
        for command in ["check", "selftest"] {
            let result = try runReferenceSemanticsTool(command)
            #expect(result.status == 0, "refsem.py \(command) failed:\n\(result.output)")
        }
    }

    /// A known product defect, kept visible. The emitter writes `x0 <= Int.max` as
    /// `guard (state.state.x0 <= 9223372036854775807) else { return }`, and Swift reports the
    /// `else` as "will never be executed", which is an error when warnings are errors. The
    /// generator avoids such comparisons until the emitter is fixed. This expectation starts
    /// failing when the model compiles, which is the signal to remove the known-issue mark.
    @Test("A model that compares a field with Int.max compiles without warnings")
    func boundaryComparisonCompilesWithoutWarnings() throws {
        let source = referenceSemanticsObserverPrelude + boundaryComparisonModel
            + "\n\n@main\nstruct ReferenceSemanticsObserver {\n    static func main() {}\n}\n"
        let result = try runExternalGeneratedConsumer(source)
        withKnownIssue("the emitted guard is decided by Swift at compile time") {
            #expect(result.status == 0, "\(result.output)")
        }
    }

    private func compare(_ models: [ReferenceSemanticsCorpusFile.Model], with output: String) {
        let prefix = "REFSEM "
        var reports: [String: ReferenceSemanticsReport] = [:]
        for line in output.split(separator: "\n") where line.hasPrefix(prefix) {
            do {
                let report = try JSONDecoder().decode(ReferenceSemanticsReport.self,
                    from: Data(line.dropFirst(prefix.count).utf8))
                reports[report.name] = report
            } catch {
                Issue.record("Unreadable observer line \(line): \(error)")
            }
        }
        for model in models {
            guard let report = reports[model.name] else {
                Issue.record("\(model.name): the observer printed no report.\n\(output)")
                continue
            }
            let expected = model.reference
            let reference = ReferenceSemanticsObservation(expected: expected)
            if let validator = report.validator {
                #expect(validator == reference,
                    "\(model.name) MachineValidator differs from the reference:\n\(reference.differences(from: validator))\n\(model.swiftSource)")
            } else {
                Issue.record("\(model.name): MachineValidator threw \(report.validatorError ?? "no error text")")
            }
            if let graph = report.graph {
                #expect(expected.failures.isEmpty,
                    "\(model.name): ReachabilityGraph completed, but the reference reports evaluation failures \(expected.failures)")
                #expect(graph == reference,
                    "\(model.name) ReachabilityGraph differs from the reference:\n\(reference.differences(from: graph))\n\(model.swiftSource)")
            } else {
                // ReachabilityGraph stops at the first evaluation failure by design.
                #expect(!expected.failures.isEmpty,
                    "\(model.name): ReachabilityGraph threw \(report.graphError ?? "no error text"), but the reference reports no evaluation failure")
            }
        }
    }
}

/// What one exploration reports, with every state spelled `field=value,...` in declaration order.
struct ReferenceSemanticsObservation: Codable, Equatable {
    var fullStateCount = 0
    var initialStates: Set<String> = []
    var states: Set<String> = []
    var edges: Set<String> = []
    var failures: Set<String> = []
    var deadlocks: Set<String> = []
    var violations: [String: Set<String>] = [:]
    var exhausted = false

    init(expected: ReferenceSemanticsCorpusFile.Expected) {
        fullStateCount = expected.fullStateCount
        initialStates = Set(expected.initialStates)
        states = Set(expected.states)
        edges = Set(expected.edges)
        failures = Set(expected.failures)
        // A stuck state with an evaluation failure reports the failure, not a deadlock.
        deadlocks = Set(expected.deadlocks)
        violations = expected.invariants.filter { !$0.value.violatingStates.isEmpty }
            .mapValues { Set($0.violatingStates) }
        exhausted = expected.failures.isEmpty
    }

    func differences(from observed: Self) -> String {
        var lines: [String] = []
        func compare(_ name: String, _ expected: Set<String>, _ actual: Set<String>) {
            let missing = expected.subtracting(actual).sorted()
            let extra = actual.subtracting(expected).sorted()
            if !missing.isEmpty { lines.append("  \(name) only in reference: \(missing)") }
            if !extra.isEmpty { lines.append("  \(name) only in machine: \(extra)") }
        }
        if fullStateCount != observed.fullStateCount {
            lines.append("  complete snapshots: reference \(fullStateCount), machine \(observed.fullStateCount)")
        }
        compare("initial states", initialStates, observed.initialStates)
        compare("states", states, observed.states)
        compare("edges", edges, observed.edges)
        compare("evaluation failures", failures, observed.failures)
        compare("deadlocks", deadlocks, observed.deadlocks)
        for name in Set(violations.keys).union(observed.violations.keys).sorted() {
            compare("violations of \(name)", violations[name] ?? [], observed.violations[name] ?? [])
        }
        if exhausted != observed.exhausted {
            lines.append("  exhausted without failure: reference \(exhausted), machine \(observed.exhausted)")
        }
        return lines.joined(separator: "\n")
    }
}

/// One line printed by the generated observer client.
struct ReferenceSemanticsReport: Decodable {
    let name: String
    let validator: ReferenceSemanticsObservation?
    let graph: ReferenceSemanticsObservation?
    let validatorError: String?
    let graphError: String?
}

/// The reference results and model sources recorded by the generator.
struct ReferenceSemanticsCorpusFile: Decodable {
    struct Generator: Decodable {
        let seed: Int
        let count: Int
    }

    struct Invariant: Decodable {
        let holds: Bool
        let violatingStates: [String]
    }

    struct Expected: Decodable {
        let fullStateCount: Int
        let initialStates: [String]
        let states: [String]
        let edges: [String]
        let failures: [String]
        let deadlocks: [String]
        let stuckWithFailure: [String]
        let invariants: [String: Invariant]
    }

    struct Model: Decodable {
        let name: String
        let reference: Expected
        let swiftSource: String
        let swiftObserve: String
    }

    let generator: Generator
    let models: [Model]

    static func load() throws -> Self {
        let url = packageRoot().appendingPathComponent("Tests/Fixtures/ReferenceSemantics/corpus.json")
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

/// Builds and runs one external client containing the given models and the observer harness.
private func runReferenceSemanticsObserver(
    _ models: [ReferenceSemanticsCorpusFile.Model]
) throws -> (status: Int32, output: String) {
    let calls = models.map { "        " + $0.swiftObserve }.joined(separator: "\n")
    let source = referenceSemanticsObserverPrelude
        + models.map(\.swiftSource).joined(separator: "\n\n")
        + "\n\n@main\nstruct ReferenceSemanticsObserver {\n    static func main() {\n\(calls)\n    }\n}\n"
    return try runExternalGeneratedConsumer(source)
}

/// Public-API exploration shared by every generated model in the observer client.
/// The comparison keys are the application `State` and the action's raw value.
private let referenceSemanticsObserverPrelude = #"""
import Foundation
import SwiftTLA
import SwiftTLAMacros

struct ReferenceSemanticsObservation: Encodable {
    var fullStateCount = 0
    var initialStates: Set<String> = []
    var states: Set<String> = []
    var edges: Set<String> = []
    var failures: Set<String> = []
    var deadlocks: Set<String> = []
    var violations: [String: Set<String>] = [:]
    var exhausted = false
}

struct ReferenceSemanticsReport: Encodable {
    let name: String
    var validator: ReferenceSemanticsObservation?
    var graph: ReferenceSemanticsObservation?
    var validatorError: String?
    var graphError: String?
}

let referenceSemanticsStateLimit = 1_000

func referenceSemanticsPropertyName<Machine: StateMachine>(_ property: Machine.Property, of _: Machine.Type) -> String {
    Machine.formalPropertyNames[property] ?? String(describing: property)
}

func referenceSemanticsValidator<Machine: StateMachine>(
    _ initialMachines: [Machine], key: (Machine.Snapshot) -> String, action: (Machine.Action) -> String
) throws -> ReferenceSemanticsObservation {
    var observed = ReferenceSemanticsObservation()
    var keys: [Int: String] = [:]
    let summary = try MachineValidator.run(initialMachines: initialMachines, maximumStates: referenceSemanticsStateLimit,
        checking: ModelChecks(properties: Set(Machine.Property.allCases), checkDeadlock: true),
        stopOnViolation: false) { event in
        switch event {
        case .state(let id, let snapshot, let initial, _, _):
            let name = key(snapshot)
            keys[id] = name
            observed.fullStateCount += 1
            observed.states.insert(name)
            if initial { observed.initialStates.insert(name) }
        case .edge(let source, let label, let target):
            observed.edges.insert("\(keys[source] ?? "?") | \(action(label)) | \(keys[target] ?? "?")")
        case .invariantFailure(let property, let snapshot, _, _):
            observed.violations[referenceSemanticsPropertyName(property, of: Machine.self), default: []].insert(key(snapshot))
        case .deadlock(let state):
            observed.deadlocks.insert(keys[state] ?? "?")
        case .reachability:
            break
        case .evaluationFailure(let source, let label, _):
            observed.failures.insert("\(keys[source] ?? "?") | \(action(label))")
        }
    }
    observed.exhausted = summary.completion == .exhausted
    return observed
}

func referenceSemanticsGraph<Machine: StateMachine>(
    _ initialMachines: [Machine], key: (Machine.Snapshot) -> String, action: (Machine.Action) -> String
) throws -> ReferenceSemanticsObservation {
    let explored = try ReachabilityGraph(initialMachines: initialMachines, maximumStates: referenceSemanticsStateLimit)
    var observed = ReferenceSemanticsObservation()
    observed.fullStateCount = explored.transitions.count
    for snapshot in explored.initialStates {
        observed.initialStates.insert(key(snapshot))
    }
    for (source, outgoing) in explored.transitions {
        let sourceKey = key(source)
        observed.states.insert(sourceKey)
        for edge in outgoing {
            observed.edges.insert("\(sourceKey) | \(action(edge.action)) | \(key(edge.target))")
        }
    }
    for snapshot in explored.deadlockedStates {
        observed.deadlocks.insert(key(snapshot))
    }
    for (snapshot, violations) in explored.safetyViolations {
        for violation in violations {
            if case .invariant(let property) = violation {
                observed.violations[referenceSemanticsPropertyName(property, of: Machine.self), default: []].insert(key(snapshot))
            }
        }
    }
    observed.exhausted = true
    return observed
}

func observeReferenceSemantics<Machine: StateMachine>(
    _ name: String, _ initialMachines: () throws -> [Machine],
    key: (Machine.Snapshot) -> String, action: (Machine.Action) -> String
) {
    var report = ReferenceSemanticsReport(name: name)
    do {
        let machines = try initialMachines()
        do { report.validator = try referenceSemanticsValidator(machines, key: key, action: action) }
        catch { report.validatorError = String(describing: error) }
        do { report.graph = try referenceSemanticsGraph(machines, key: key, action: action) }
        catch { report.graphError = String(describing: error) }
    } catch {
        report.validatorError = "initialMachines() threw \(error)"
        report.graphError = report.validatorError
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    if let data = try? encoder.encode(report) {
        print("REFSEM " + String(decoding: data, as: UTF8.self))
    } else {
        print("REFSEM-UNENCODABLE " + name)
    }
}


"""#

private func runReferenceSemanticsTool(_ command: String) throws -> (status: Int32, output: String) {
    let script = packageRoot().appendingPathComponent("Tools/ReferenceSemantics/refsem.py")
    let output = Pipe()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["python3", "-B", script.path, command]
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let outputData = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(data: outputData, encoding: .utf8) ?? "")
}

/// The generated model that first showed the defect (seed 2026, model 2, before the generator
/// stopped producing comparisons against `Int.max`).
private let boundaryComparisonModel = #"""
@TLAModel
enum BoundaryComparisonModel {
    struct State {
        var x0: Int = 3
        var x1: Int = 1
    }

    enum Action: String, CaseIterable, Sendable {
        case tick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("program") {
                Loop(Action.tick) {
                    Either {
                        When(state.x1 == 3, state.x0 <= 9223372036854775807) {
                            state.x0 += state.x1
                        }
                        When(state.x0 != 4, state.x1 != 3) {
                            state.x1.set(state.x0)
                            state.x0 += state.x1 + 2
                        }
                        When(0 == state.x1) {
                            state.x1 += 1
                            state.x0 += 1
                        }
                    }
                    state.x1 += state.x0
                    state.x1.set((state.x1 + state.x0) * state.x0)
                }
            }

            Invariant("inv0") {
                state.x1 <= 3
            }
        }
    }
}
"""#
