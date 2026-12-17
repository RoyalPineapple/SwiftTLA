import Dispatch
import Foundation
import SwiftTLA
import UpstreamParity

private enum NativeCommandError: Error, CustomStringConvertible {
    case usage
    case invalidComparison
    case unknownScenario(String)
    case unknownRequiredProperty(String)
    case outputExists(String)
    case noStateSearch(String)

    var description: String {
        switch self {
        case .usage:
            return "Usage: tlc-validate native list"
                + " | native run --case <id-or-all> --output <directory> --maximum-states <positive-integer> [--comparison exact|fingerprint64]"
                + " | native check --case <id-or-all> --maximum-states <positive-integer> [--comparison exact|fingerprint64]"
                + " | native report --case <id-or-all> --maximum-states <positive-integer> [--comparison exact|fingerprint64] [--all-starts]"
                + " [--require-exact [--require-property <formal-name> ...]]"
        case .invalidComparison: return "expected --comparison exact|fingerprint64"
        case .unknownScenario(let id): return "unknown scenario: \(id)"
        case .unknownRequiredProperty(let name): return "unknown required property: \(name)"
        case .outputExists(let path): return "output already exists: \(path)"
        case .noStateSearch(let id): return "\(id) checks assumptions only; it has no state search to check"
        }
    }
}

func runNative(arguments: [String]) -> Never {
    do {
        if arguments == ["list"] {
            let scenarios = try modelValidationScenarios()
            let assumptions = try assumptionValidationScenarios()
            print(String(decoding: try JSONEncoder().encode(scenarios.map(\.id) + assumptions.map(\.id)), as: UTF8.self))
            exit(0)
        }
        if arguments.first == "check" { runNativeCheck(arguments: arguments) }
        if arguments.first == "report" {
            exit(runNativeReport(arguments: arguments, output: { print($0) }, diagnostic: writeDiagnostic))
        }
        guard arguments.count >= 7, arguments[0] == "run", arguments[1] == "--case",
              arguments[3] == "--output", arguments[5] == "--maximum-states",
              let maximumStates = Int(arguments[6]), maximumStates > 0 else {
            throw NativeCommandError.usage
        }
        let comparison = try requestedNativeComparison(arguments.dropFirst(7))
        let caseID = arguments[2] == "all" ? nil : arguments[2]
        let selected = try modelValidationScenarios(caseID: caseID)
        let selectedAssumptions = try assumptionValidationScenarios(caseID: caseID)
        guard !selected.isEmpty || !selectedAssumptions.isEmpty else {
            throw NativeCommandError.unknownScenario(arguments[2])
        }
        let output = URL(fileURLWithPath: arguments[4]).standardizedFileURL
        guard !FileManager.default.fileExists(atPath: output.path) else {
            throw NativeCommandError.outputExists(output.path)
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var batch = CorpusRenderBatch()
        var failures = 0
        for (id, scenario) in selected {
            do {
                let result = try NativeValidationRunner.run(scenario: scenario, caseID: id,
                    rendered: batch.render(scenario), maximumStates: maximumStates,
                    stateComparison: comparison, to: output.appendingPathComponent(id))
                let summary: String
                switch scenario.checkingMode {
                case .exhaustive: summary = "search exhausted"
                case .decisiveCounterexample: summary = "decisive result"
                case .simulation:
                    summary = result.properties.values.contains(.violated)
                        ? "sampled counterexample" : "inconclusive simulation"
                }
                print("native \(id): \(summary); \(nativeComparisonDescription(result)) \(nativeCoverageDescription(result))")
            } catch {
                failures += 1
                writeDiagnostic("native \(id): \(error)\n")
            }
        }
        for (id, scenario) in selectedAssumptions {
            do {
                let report = try AssumptionValidationEvidence.native(
                    scenario: scenario, id: id, to: output.appendingPathComponent(id), batch: &batch)
                print("native \(id): assumption \(report.verdict)")
            } catch {
                failures += 1
                writeDiagnostic("native \(id): \(error)\n")
            }
        }
        exit(failures == 0 ? 0 : 2)
    } catch {
        writeDiagnostic("native: \(error)\n")
        exit(2)
    }
}

private struct NativeSearchOptions {
    let scenario: String
    let maximumStates: Int
    let comparison: NativeStateComparison?
    let allStarts: Bool
    let requireExact: Bool
    let requiredProperties: Set<String>

    init(_ arguments: [String]) throws {
        guard arguments.count >= 5, arguments[1] == "--case", arguments[3] == "--maximum-states",
              let limit = Int(arguments[4]), limit > 0 else {
            throw NativeCommandError.usage
        }
        scenario = arguments[2]
        maximumStates = limit
        var options = arguments.dropFirst(5).makeIterator()
        var requested: NativeStateComparison?
        var listStarts = false
        var exact = false
        var properties: Set<String> = []
        while let option = options.next() {
            switch option {
            case "--comparison" where requested == nil:
                guard let value = options.next(), let comparison = NativeStateComparison(rawValue: value) else {
                    throw NativeCommandError.usage
                }
                requested = comparison
            case "--all-starts" where arguments[0] == "report" && !listStarts:
                listStarts = true
            case "--require-exact" where arguments[0] == "report" && !exact:
                exact = true
            case "--require-property" where arguments[0] == "report":
                guard let name = options.next(), !name.hasPrefix("--"), properties.insert(name).inserted else {
                    throw NativeCommandError.usage
                }
            default: throw NativeCommandError.usage
            }
        }
        // Only equality can substantiate exact completion. A named comparison is run and then refused, never replaced.
        comparison = requested ?? (exact ? .exact : nil)
        allStarts = listStarts
        guard exact || properties.isEmpty else { throw NativeCommandError.usage }
        requireExact = exact
        requiredProperties = properties
    }
}

/// The exhaustive search without evidence: one line per case with the verdicts, the counts and the
/// search's own wall time. Scenario construction and rendering are reported separately.
private func runNativeCheck(arguments: [String]) -> Never {
    do {
        let options = try NativeSearchOptions(arguments)
        let loadStartedAt = DispatchTime.now().uptimeNanoseconds
        let selected = try nativeSearchScenarios(options.scenario)
        let loadNanoseconds = DispatchTime.now().uptimeNanoseconds - loadStartedAt
        print("native check: scenarios loaded in \(seconds(loadNanoseconds)) s")
        var batch = CorpusRenderBatch()
        var failures = 0
        for (id, scenario) in selected {
            do {
                let renderStartedAt = DispatchTime.now().uptimeNanoseconds
                let rendered = try batch.render(scenario)
                let renderNanoseconds = DispatchTime.now().uptimeNanoseconds - renderStartedAt
                let measured = try NativeValidationRunner.check(scenario: scenario, rendered: rendered,
                    maximumStates: options.maximumStates, stateComparison: options.comparison)
                print("native check \(id): \(nativeCheckVerdicts(measured.report)); "
                    + "states=\(measured.report.states) edges=\(measured.report.edges) "
                    + nativeComparisonDescription(measured.report) + " " + nativeCoverageDescription(measured.report) + "; search exhausted; "
                    + "search=\(seconds(measured.searchNanoseconds)) s "
                    + "prepare=\(seconds(renderNanoseconds + measured.preparationNanoseconds)) s")
            } catch {
                failures += 1
                writeDiagnostic("native check \(id): \(error)\n")
            }
        }
        exit(failures == 0 ? 0 : 2)
    } catch {
        writeDiagnostic("native: \(error)\n")
        exit(2)
    }
}

package func runNativeReport(arguments: [String], output: (String) -> Void, diagnostic: (String) -> Void) -> Int32 {
    do {
        let options = try NativeSearchOptions(arguments)
        func present(_ scenario: some ModelValidationScenario, id: String) throws -> Bool {
            var required = scenario.checking.properties
            for name in options.requiredProperties.sorted() {
                guard let property = scenario.formalPropertyNames.first(where: { $0.value == name })?.key else {
                    throw NativeCommandError.unknownRequiredProperty(name)
                }
                required.insert(property)
            }
            let report = try scenario.checkReport(maximumStates: options.maximumStates, stateComparison: options.comparison)
            output("native report \(id)\n\(report.coverage.oneLineSummary)\n\(report)")
            if options.allStarts {
                output("All starting candidates")
                for snapshot in try report.startingSnapshotDescriptions() { output(snapshot) }
            }
            guard options.requireExact else { return true }
            switch report.coverage.exactExplorationEvidence(requiring: required, checkDeadlock: scenario.checking.checkDeadlock) {
            case .complete(let evidence):
                let summary = evidence.coverage.selectionSummary
                guard summary == .metWithinScope || summary == .noRequirements else {
                    diagnostic("native report \(id): exact exploration completed without meeting selected requirements.\n")
                    return false
                }
                output("Exact exploration requirement met.")
                return true
            case .insufficient(let reasons):
                let explanations = reasons.map { reason in
                    switch reason {
                    case .projectedSearch: "the search used a VIEW"
                    case .fingerprintComparison: "the search compared fingerprints"
                    case .startsNotExhaustive: "the search did not enumerate all legal starts"
                    case .searchStopped(.stateLimit): "the search reached its state limit"
                    case .searchStopped(.counterexample): "the search stopped on a counterexample"
                    case .searchStopped: "the search did not establish exhaustion"
                    case .traversalUnavailable: "traversal evidence is unavailable"
                    case .excludedCandidates: "the search excluded candidates"
                    case .queueCapacityRejections: "a full message queue rejected steps"
                    case .traversalDependentBehavior: "behavior may depend on the traversal"
                    case .propertiesNotSelected(let missing):
                        "required checks were omitted: " + missing.compactMap { scenario.formalPropertyNames[$0] }
                            .sorted().joined(separator: ", ")
                    case .propertiesUndetermined(let undecided):
                        "required checks are undetermined: " + undecided.compactMap { scenario.formalPropertyNames[$0] }
                            .sorted().joined(separator: ", ")
                    case .deadlockNotSelected: "deadlock checking was omitted"
                    case .deadlockUndetermined: "deadlock checking is undetermined"
                    case .fairnessUnavailable: "the scenario's fairness could not be evaluated"
                    case .stateLimitIgnored: "the search visited more states than its limit allows"
                    }
                }
                diagnostic("native report \(id): exact exploration requirement unmet. \(explanations.joined(separator: ", ")).\n")
                return false
            }
        }
        var failures = 0
        for (id, scenario) in try nativeSearchScenarios(options.scenario) {
            do {
                if try !present(scenario, id: id) { failures += 1 }
            } catch {
                failures += 1
                diagnostic("native report \(id): \(error)\n")
            }
        }
        return failures == 0 ? 0 : 2
    } catch {
        diagnostic("native: \(error)\n")
        return 2
    }
}

private func nativeSearchScenarios(_ requestedCase: String) throws -> [(id: String, scenario: any ModelValidationScenario)] {
    let selected = try modelValidationScenarios(caseID: requestedCase == "all" ? nil : requestedCase)
    if !selected.isEmpty { return selected }
    if requestedCase != "all", try !assumptionValidationScenarios(caseID: requestedCase).isEmpty {
        throw NativeCommandError.noStateSearch(requestedCase)
    }
    throw NativeCommandError.unknownScenario(requestedCase)
}

private func seconds(_ nanoseconds: UInt64) -> String {
    String(format: "%.3f", Double(nanoseconds) / 1_000_000_000)
}

private func nativeCheckVerdicts(_ report: NativeValidationReport) -> String {
    var parts = report.properties.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.rawValue)" }
    if let deadlock = report.deadlock { parts.append("deadlock=\(deadlock.rawValue)") }
    if let name = report.postconditionName, let verdict = report.postcondition {
        parts.append("\(name)=\(verdict.rawValue)")
    }
    if let initial = report.initialEvaluationFailure { parts.append("initialEvaluationFailure=\(initial.rawValue)") }
    return parts.isEmpty ? "no checks selected" : parts.joined(separator: " ")
}

func requestedNativeComparison(_ options: ArraySlice<String>) throws -> NativeStateComparison? {
    guard !options.isEmpty else { return nil }
    guard options.count == 2, options.first == "--comparison", let value = options.last,
          let comparison = NativeStateComparison(rawValue: value) else {
        throw NativeCommandError.invalidComparison
    }
    return comparison
}

package func nativeComparisonDescription(_ report: NativeValidationReport) -> String {
    guard let search = report.search else { return "scope=simulation" }
    let identity = search.identity == .view ? "view" : "full-snapshot"
    switch search.comparison {
    case .exact: return "identity=\(identity) comparison=exact"
    case .fingerprint64:
        // The retained count is an illustration, not a bound on how many states were missed.
        let count = report.states
        let n = Double(count)
        let estimate = String(format: "%.1e", -expm1(-n * (n - 1) / 0x1p65))
        return "identity=\(identity) comparison=fingerprint64 fingerprint-collision-estimate=\(estimate) "
            + "(sample=\(count) retained identities, assuming uniform independent 64-bit hashes)"
    }
}

/// The starts, exclusions and expectations the report records, on one line.
package func nativeCoverageDescription(_ report: NativeValidationReport) -> String {
    guard let coverage = report.coverage else { return "coverage=unavailable" }
    let source = coverage.startingSelection.sourceDescription(
        enumeratingAllInitialStates: coverage.enumeratesAllInitialStates)
    var parts = ["starting-candidates=\(coverage.startingCandidates) (\(source))"]
    if let exclusions = coverage.exclusions {
        parts.append("excluded-candidates=(\(exclusions.constraintCounts))")
        if exclusions.frozenCandidates > 0 { parts.append("frozen-moves=\(exclusions.frozenCandidates)") }
    } else {
        parts.append("excluded-candidates=unavailable")
    }
    if let rejected = coverage.queueCapacityRejections { parts.append("queue-capacity-rejections=\(rejected)") }
    var expectedViolations = coverage.expectations.filter { $0.value == .violated }.map(\.key).sorted()
    if coverage.deadlockExpectation == .violated { expectedViolations.append("deadlock") }
    if coverage.postconditionExpectation == .violated, let name = report.postconditionName { expectedViolations.append(name) }
    if !expectedViolations.isEmpty { parts.append("expected-violations=" + expectedViolations.joined(separator: ",")) }
    parts.append("requirements=(\(coverage.selectedRequirements))")
    return parts.joined(separator: " ")
}
