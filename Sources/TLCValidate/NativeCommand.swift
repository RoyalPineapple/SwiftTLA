import Foundation
import SwiftTLA
import UpstreamParity

private enum NativeCommandError: Error, CustomStringConvertible {
    case usage
    case unknownScenario(String)
    case outputExists(String)

    var description: String {
        switch self {
        case .usage:
            return "Usage: tlc-validate native list | native run --case <id-or-all> --output <directory> --maximum-states <positive-integer>"
        case .unknownScenario(let id): return "unknown scenario: \(id)"
        case .outputExists(let path): return "output already exists: \(path)"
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
        guard arguments.count == 7, arguments[0] == "run", arguments[1] == "--case",
              arguments[3] == "--output", arguments[5] == "--maximum-states",
              let maximumStates = Int(arguments[6]), maximumStates > 0 else {
            throw NativeCommandError.usage
        }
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
                    rendered: batch.render(scenario), maximumStates: maximumStates, to: output.appendingPathComponent(id))
                let summary: String
                switch scenario.checkingMode {
                case .exhaustive: summary = "complete graph"
                case .decisiveCounterexample: summary = "decisive result"
                case .simulation:
                    summary = result.properties.values.contains(.violated)
                        ? "sampled counterexample" : "inconclusive simulation"
                }
                print("native \(id): \(summary)")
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
