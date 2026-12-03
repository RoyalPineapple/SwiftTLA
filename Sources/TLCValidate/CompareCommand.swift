import Foundation
import SwiftTLA
import UpstreamParity

private enum CompareCommandError: Error, CustomStringConvertible {
    case usage
    case unknownScenario(String)
    case outputExists(String)

    var description: String {
        switch self {
        case .usage:
            "Usage: tlc-validate compare run --case <id-or-all> --native <directory> --oracle <directory> --output <directory>"
        case .unknownScenario(let id): "unknown scenario: \(id)"
        case .outputExists(let path): "output already exists: \(path)"
        }
    }
}

func runCompare(arguments: [String]) -> Never {
    do {
        if arguments.count == 9, arguments[0] == "spool-tlc",
           arguments[1] == "--kind", arguments[3] == "--case",
           arguments[5] == "--input", arguments[7] == "--output",
           ["native", "upstream", "reference"].contains(arguments[2]) {
            let actions = try spoolActions(caseID: arguments[4], kind: arguments[2])
            try ValidationEvidenceComparison.writeTLCSpool(
                URL(fileURLWithPath: arguments[6]).standardizedFileURL,
                caseID: arguments[4], actions: actions, includeSourceNames: arguments[2] == "reference",
                in: URL(fileURLWithPath: arguments[8]).standardizedFileURL)
            exit(0)
        }
        if arguments.count == 9, arguments[0] == "spool-native",
           arguments[1] == "--case", arguments[3] == "--input",
           arguments[5] == "--complete", arguments[7] == "--output",
           ["true", "false"].contains(arguments[6]) {
            let actions = try spoolActions(caseID: arguments[2], kind: "native")
            try ValidationEvidenceComparison.writeNativeSpool(
                URL(fileURLWithPath: arguments[4]).standardizedFileURL,
                caseID: arguments[2], expectedComplete: arguments[6] == "true", actions: actions,
                in: URL(fileURLWithPath: arguments[8]).standardizedFileURL)
            exit(0)
        }
        guard arguments.count == 9, arguments[0] == "run", arguments[1] == "--case",
              arguments[3] == "--native", arguments[5] == "--oracle",
              arguments[7] == "--output" else { throw CompareCommandError.usage }
        let scenarios = try modelValidationScenarios()
        let assumptions = try assumptionValidationScenarios()
        let selected = scenarios.filter { arguments[2] == "all" || $0.id == arguments[2] }
        let selectedAssumptions = assumptions.filter { arguments[2] == "all" || $0.id == arguments[2] }
        guard !selected.isEmpty || !selectedAssumptions.isEmpty else {
            throw CompareCommandError.unknownScenario(arguments[2])
        }
        let native = URL(fileURLWithPath: arguments[4]).standardizedFileURL
        let oracle = URL(fileURLWithPath: arguments[6]).standardizedFileURL
        let output = URL(fileURLWithPath: arguments[8]).standardizedFileURL
        guard !FileManager.default.fileExists(atPath: output.path) else {
            throw CompareCommandError.outputExists(output.path)
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var failures = 0
        for (id, scenario) in selected {
            do {
                let result = try compareScenario(scenario, id: id,
                    native: native.appendingPathComponent(id),
                    oracle: oracle.appendingPathComponent(id),
                    output: output.appendingPathComponent(id))
                print("compare \(id): \(result.result)")
                if result.result != "exact" { failures += 1 }
            } catch {
                failures += 1
                writeDiagnostic("compare \(id): \(error)\n")
            }
        }
        for (id, _) in selectedAssumptions {
            do {
                let result = try AssumptionValidationEvidence.compareNative(
                    id: id, native: native.appendingPathComponent(id),
                    oracle: oracle.appendingPathComponent(id),
                    to: output.appendingPathComponent(id))
                print("compare \(id): \(result.result)")
                if result.result != "exact" { failures += 1 }
            } catch {
                failures += 1
                writeDiagnostic("compare \(id): \(error)\n")
            }
        }
        exit(failures == 0 ? 0 : 2)
    } catch {
        writeDiagnostic("compare: \(error)\n")
        exit(2)
    }
}

private func compareScenario<Scenario: ModelValidationScenario>(
    _ scenario: Scenario, id: String, native: URL, oracle: URL, output: URL
) throws -> ValidationEvidenceComparisonReport {
    let rendered = try renderCorpusValidation(scenario)
    return try ScenarioEvidenceComparison.compare(
        scenario: scenario, caseID: id, native: native, oracle: oracle,
        rendered: rendered, to: output, spoolExecutable: validationExecutableURL())
}

private func spoolActions(caseID: String, kind: String) throws -> [RenderedAction] {
    if kind == "native" {
        guard let scenario = try modelValidationScenarios().first(where: { $0.id == caseID }) else {
            throw CompareCommandError.unknownScenario(caseID)
        }
        return try renderCorpusValidation(scenario.scenario).actions
    }
    let root = try RetainedFiles.projectRoot(
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    let manifest = try decode(FiniteGraphManifest.self,
        at: root.appendingPathComponent("Verification/FiniteGraph/cases.json"))
    guard let declaration = manifest.cases.first(where: { $0.id == caseID }) else {
        throw CompareCommandError.unknownScenario(caseID)
    }
    return try declaration.renderModel().actions
}
