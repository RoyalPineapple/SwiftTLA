import Foundation
import SwiftTLA
import UpstreamParity

public enum PortChecker {
    public static func run(_ arguments: [String], catalog: PortCatalog) -> Never {
        PortCatalog.$current.withValue(catalog) {
            switch arguments.first {
            case "comparison-inputs" where arguments.count == 1:
                do {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                    print(String(decoding: try encoder.encode(CorpusRenderBatch().comparisonInputs()), as: UTF8.self))
                    exit(0)
                } catch { writeDiagnostic("comparison-inputs: \(error)\n"); exit(2) }
            case "reference":
                do { try runReference(arguments: Array(arguments.dropFirst())); exit(0) } catch {
                    writeDiagnostic("reference: \(error)\n"); exit(2)
                }
            case "native": runNative(arguments: Array(arguments.dropFirst()))
            case "oracle": runOracle(arguments: Array(arguments.dropFirst()))
            case "compare": runCompare(arguments: Array(arguments.dropFirst()))
            case "upstream": runUpstream(arguments: Array(arguments.dropFirst()))
            case "temporal-symmetry": runTemporalSymmetry(arguments: Array(arguments.dropFirst()))
            default:
                writeDiagnostic("""
                Usage: tlc-validate <command>
                  comparison-inputs
                  reference capture|compare --case <id> --module <root.tla> --config <model.cfg> --output <new-directory>
                    [--native <directory>] [Importer=path/to/Import.tla ...]
                  native list | run --case <id-or-all> --output <directory> --maximum-states <positive-integer>
                  native report --case <id-or-all> --maximum-states <positive-integer> [--comparison exact|fingerprint64] [--all-starts]
                    [--require-exact [--require-property <formal-name> ...]]
                  oracle run --case <id-or-all> --output <directory> --maximum-states <positive-integer>
                  oracle export --case <id> --output <new-directory>
                  oracle cache-key --case <id> --maximum-states <positive-integer>
                  compare run --case <id-or-all> --native <directory> --oracle <directory> --output <directory>
                  upstream list | run --case <id-or-all> --output <directory> | cache-key --case <id>
                  temporal-symmetry run --output <directory>
                """)
                exit(1)
            }
        }
    }
}

func validationExecutableURL() -> URL {
    let argument = CommandLine.arguments[0]
    if argument.hasPrefix("/") { return URL(fileURLWithPath: argument).standardizedFileURL }
    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent(argument).standardizedFileURL
}

private enum TemporalSymmetryCLIError: Error, CustomStringConvertible {
    case usage
    case missingToolRoot

    var description: String {
        switch self {
        case .usage: "Usage: tlc-validate temporal-symmetry run --output <directory>"
        case .missingToolRoot: "FINITE_GRAPH_TOOL_ROOT is required"
        }
    }
}

private func runTemporalSymmetry(arguments: [String]) -> Never {
    guard arguments.count == 3, arguments[0] == "run",
          arguments[1] == "--output", !arguments[2].isEmpty else {
        failTemporalSymmetry(TemporalSymmetryCLIError.usage)
    }
    do {
        let projectRoot = try RetainedFiles.projectRoot(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        let environment = ProcessInfo.processInfo.environment
        let casesURL = environment["TEMPORAL_SYMMETRY_CASES"].flatMap { path in
            path.isEmpty ? nil : URL(fileURLWithPath: path).standardizedFileURL
        } ?? projectRoot.appendingPathComponent("Verification/TemporalSymmetryConformance/cases.json")
        guard let toolRoot = environment["FINITE_GRAPH_TOOL_ROOT"].map(URL.init(fileURLWithPath:)) else {
            throw TemporalSymmetryCLIError.missingToolRoot
        }
        let lock = try decode(PinnedTLCToolchain.self,
            at: projectRoot.appendingPathComponent("Verification/FiniteGraph/toolchain.json"))
        guard lock.schema == "TLCReferencePin" else {
            throw ValidationCLIError.invalidManifest("unsupported toolchain schema")
        }
        let architecture = try normalizedArchitecture()
        guard let javaArchive = lock.java.archives[architecture] else {
            throw ValidationCLIError.invalidManifest("no locked archive for \(architecture)")
        }
        let records = try TemporalSymmetryCheck().run(.init(
            manifest: try decode(TemporalSymmetryManifest.self, at: casesURL),
            projectRoot: projectRoot,
            outputDirectory: URL(fileURLWithPath: arguments[2]).standardizedFileURL,
            toolRoot: toolRoot,
            referencePin: try referencePin(from: lock, javaArchive: javaArchive, toolRoot: toolRoot)))
        for record in records {
            print("temporal-symmetry \(record.caseID): \(record.outcome.rawValue) \(record.diagnostic)")
        }
        if records.contains(where: { $0.outcome == .unavailable }) { exit(2) }
        if records.contains(where: { $0.outcome == .difference }) { exit(1) }
        exit(0)
    } catch {
        failTemporalSymmetry(error)
    }
}

private func failTemporalSymmetry(_ error: Error) -> Never {
    writeDiagnostic("temporal-symmetry: \(error)\n")
    exit(2)
}
