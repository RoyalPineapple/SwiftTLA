import Foundation
import SwiftTLA
import UpstreamParity

private enum UpstreamCommandError: Error, CustomStringConvertible {
    case usage
    case unknownCase(String)
    case invalidToolchain
    case outputExists(String)

    var description: String {
        switch self {
        case .usage:
            "Usage: tlc-validate upstream list | upstream run --case <id-or-all> --output <directory> [--oracle <candidate-capture> | --exact-oracle <exact-capture>] [--native <native-case>] | upstream cache-key --case <id> | upstream recompare --case <id> --evidence <directory> | upstream compare-retained-graphs --case <id> --evidence <directory> --output <directory> | upstream annotate --case <id> --evidence <directory>"
        case .unknownCase(let id): "unknown upstream case: \(id)"
        case .invalidToolchain: "invalid pinned TLC toolchain"
        case .outputExists(let path): "output already exists: \(path)"
        }
    }
}

func runUpstream(arguments: [String]) -> Never {
    do {
        let root = try RetainedFiles.projectRoot(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        let manifest = try decode(FiniteGraphManifest.self,
            at: root.appendingPathComponent("Verification/FiniteGraph/cases.json"))
        if arguments == ["list"] {
            print(String(decoding: try JSONEncoder().encode(manifest.cases.map(\.id)), as: UTF8.self))
            exit(0)
        }
        if arguments.count == 7, arguments[0] == "compare-retained-graphs",
           arguments[1] == "--case", arguments[3] == "--evidence",
           arguments[5] == "--output" {
            guard let declaration = manifest.cases.first(where: { $0.id == arguments[2] }) else {
                throw UpstreamCommandError.unknownCase(arguments[2])
            }
            guard declaration.comparisonMode == .exhaustive,
                  try declaration.resolveAssumptionScenario() == nil else {
                throw UpstreamTLCParityError.invalidOutcome("complete graph replay: \(declaration.id)")
            }
            let evidence = URL(fileURLWithPath: arguments[4]).standardizedFileURL
                .appendingPathComponent(declaration.id)
            let output = URL(fileURLWithPath: arguments[6]).standardizedFileURL
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let difference = try UpstreamTLCParity.compareRetainedGraphs(
                id: declaration.id, actions: try declaration.renderModel().actions,
                maximumStates: declaration.exploration.maximumStateLimit, in: evidence, to: output,
                spoolExecutable: validationExecutableURL())
            let result = ComparisonResult(difference: difference)
            let report: [String: Any] = [
                "schema": "swifttla.retained-tlc-graph-replay",
                "caseID": declaration.id, "result": result.rawValue,
                "graphCompared": true, "difference": (difference as Any?) ?? NSNull()
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
                .write(to: output.appendingPathComponent("comparison.json"), options: .atomic)
            print("upstream graph \(declaration.id): \(result.rawValue)")
            exit(difference == nil ? 0 : 2)
        }
        if arguments.count == 5, arguments[0] == "annotate", arguments[1] == "--case",
           arguments[3] == "--evidence" {
            guard let declaration = manifest.cases.first(where: { $0.id == arguments[2] }) else {
                throw UpstreamCommandError.unknownCase(arguments[2])
            }
            if let scenario = try declaration.resolveScenario() {
                let report = URL(fileURLWithPath: arguments[4]).standardizedFileURL
                    .appendingPathComponent(declaration.id).appendingPathComponent("comparison.json")
                try ScenarioCheckCoverage.annotateUpstream(scenario, caseID: declaration.id, reportURL: report)
            }
            exit(0)
        }
        if arguments.count == 5, arguments[0] == "recompare", arguments[1] == "--case",
           arguments[3] == "--evidence" {
            guard let declaration = manifest.cases.first(where: { $0.id == arguments[2] }) else {
                throw UpstreamCommandError.unknownCase(arguments[2])
            }
            if try declaration.resolveAssumptionScenario() == nil {
                let directory = URL(fileURLWithPath: arguments[4]).standardizedFileURL
                    .appendingPathComponent(declaration.id)
                if declaration.comparisonMode == .simulation {
                    guard let scenario = try declaration.resolveScenario(),
                          case .simulation(let traces, let maximumDepth) = scenario.checkingMode else {
                        throw UpstreamTLCParityError.configurationMismatch(declaration.id)
                    }
                    let environment = ProcessInfo.processInfo.environment
                    let toolRoot = URL(fileURLWithPath: try requiredEnvironment("FINITE_GRAPH_TOOL_ROOT", environment))
                    let inputRoot = try requiredEnvironment("FINITE_GRAPH_INPUT_ROOT", environment)
                    let lock = try decode(PinnedTLCToolchain.self,
                        at: root.appendingPathComponent("Verification/FiniteGraph/toolchain.json"))
                    guard lock.schema == "TLCReferencePin",
                          let archive = lock.java.archives[try normalizedArchitecture()] else {
                        throw UpstreamCommandError.invalidToolchain
                    }
                    let pin = try referencePin(from: lock, javaArchive: archive, toolRoot: toolRoot)
                    let tools = try ResolvedTLCToolchain(toolRoot: toolRoot, projectRoot: root, pin: pin)
                    let reference = try TLCProcessRequest.declaredBundle(
                        root: inputPath(declaration.module, within: inputRoot),
                        configuration: inputPath(declaration.configuration, within: inputRoot),
                        imports: try declaration.imports.map { try inputPath($0, within: inputRoot) },
                        dependencies: declaration.dependencies.enumerated().map { index, edge in
                            .init(importingModule: edge.importingModule,
                                  importedModule: edge.importedModule,
                                  structuralPath: [declaration.id, "dependencies", String(index)])
                        })
                    let report = try UpstreamTLCParity.recompareCachedSampled(
                        id: declaration.id, rendered: declaration.renderModel(), reference: reference,
                        expectedModuleSHA256: declaration.moduleSHA256,
                        expectedCFGSHA256: declaration.cfgSHA256,
                        maximumStates: declaration.exploration.maximumStateLimit,
                        timeout: declaration.timeoutSeconds, traces: traces,
                        maximumDepth: maximumDepth, tools: tools, pin: pin, in: directory)
                    print("upstream \(declaration.id): \(report.result)")
                    exit(report.result == .exact ? 0 : 2)
                }
                let report = try UpstreamTLCParity.recompareCached(
                    id: declaration.id, decisive: declaration.comparisonMode == .decisiveCounterexample,
                    actions: declaration.renderModel().actions, maximumStates: declaration.exploration.maximumStateLimit,
                    in: directory, spoolExecutable: validationExecutableURL())
                guard (report.notCovered ?? []) == declaration.notCoveredChecks.sorted() else {
                    throw UpstreamTLCParityError.invalidOutcome("cached not-covered checks: \(declaration.id)")
                }
                let notCovered = report.notCovered.map { "; not covered: " + $0.joined(separator: ", ") } ?? ""
                print("upstream \(declaration.id): \(report.result)\(notCovered)")
                exit(report.result == .exact ? 0 : 2)
            }
            exit(0)
        }
        if arguments.count == 3, arguments[0] == "cache-key", arguments[1] == "--case" {
            guard let declaration = manifest.cases.first(where: { $0.id == arguments[2] }) else {
                throw UpstreamCommandError.unknownCase(arguments[2])
            }
            let environment = ProcessInfo.processInfo.environment
            let toolRoot = URL(fileURLWithPath: try requiredEnvironment("FINITE_GRAPH_TOOL_ROOT", environment))
            let inputRoot = try requiredEnvironment("FINITE_GRAPH_INPUT_ROOT", environment)
            let lock = try decode(PinnedTLCToolchain.self,
                at: root.appendingPathComponent("Verification/FiniteGraph/toolchain.json"))
            guard lock.schema == "TLCReferencePin",
                  let archive = lock.java.archives[try normalizedArchitecture()] else {
                throw UpstreamCommandError.invalidToolchain
            }
            let pin = try referencePin(from: lock, javaArchive: archive, toolRoot: toolRoot)
            let supplementalJar = try referenceSupplement(for: declaration, projectRoot: root, toolsRoot: toolRoot)
            let rendered = try declaration.renderModel()
            let reference = try TLCProcessRequest.declaredBundle(
                root: inputPath(declaration.module, within: inputRoot),
                configuration: inputPath(declaration.configuration, within: inputRoot),
                imports: try declaration.imports.map { try inputPath($0, within: inputRoot) },
                dependencies: declaration.dependencies.enumerated().map { index, edge in
                    .init(importingModule: edge.importingModule,
                          importedModule: edge.importedModule,
                          structuralPath: [declaration.id, "dependencies", String(index)])
                })
            if let assumption = try declaration.resolveAssumptionScenario() {
                guard let expected = declaration.assumptionExpectation else {
                    throw EvidenceFormatError.invalidField(record: declaration.id, field: "assumption expectation")
                }
                print(try AssumptionValidationEvidence.upstreamCacheKey(
                    id: declaration.id, scenario: assumption, reference: reference,
                    expectedModuleSHA256: declaration.moduleSHA256,
                    expectedCFGSHA256: declaration.cfgSHA256,
                    expectedVerdict: expected,
                    maximumStates: declaration.exploration.maximumStateLimit, pin: pin))
            } else {
                if declaration.comparisonMode == .simulation {
                    guard let scenario = try declaration.resolveScenario(),
                          case .simulation(let traces, let maximumDepth) = scenario.checkingMode else {
                        throw UpstreamTLCParityError.configurationMismatch(declaration.id)
                    }
                    print(try UpstreamTLCParity.sampledCacheKey(
                        id: declaration.id, rendered: rendered, reference: reference,
                        expectedModuleSHA256: declaration.moduleSHA256,
                        expectedCFGSHA256: declaration.cfgSHA256,
                        maximumStates: declaration.exploration.maximumStateLimit,
                        traces: traces, maximumDepth: maximumDepth, pin: pin))
                } else {
                    print(try UpstreamTLCParity.cacheKey(id: declaration.id, rendered: rendered,
                        reference: reference, expectedModuleSHA256: declaration.moduleSHA256,
                        expectedCFGSHA256: declaration.cfgSHA256,
                        maximumStates: declaration.exploration.maximumStateLimit,
                        decisive: declaration.comparisonMode == .decisiveCounterexample, pin: pin,
                        referenceSupplement: supplementalJar, notCovered: Set(declaration.notCoveredChecks)))
                }
            }
            exit(0)
        }
        guard [5, 7, 9].contains(arguments.count),
              arguments[0] == "run", arguments[1] == "--case",
              arguments[3] == "--output",
              arguments.count == 5 || ["--oracle", "--exact-oracle"].contains(arguments[5]),
              arguments.count != 9 || arguments[7] == "--native" else {
            throw UpstreamCommandError.usage
        }
        let selected = manifest.cases.filter { arguments[2] == "all" || $0.id == arguments[2] }
        guard !selected.isEmpty else { throw UpstreamCommandError.unknownCase(arguments[2]) }
        guard arguments.count == 5 || selected.count == 1 else { throw UpstreamCommandError.usage }
        let generatedOracle = arguments.count >= 7
            ? URL(fileURLWithPath: arguments[6]).standardizedFileURL : nil
        let output = URL(fileURLWithPath: arguments[4]).standardizedFileURL
        guard !FileManager.default.fileExists(atPath: output.path) else {
            throw UpstreamCommandError.outputExists(output.path)
        }
        let environment = ProcessInfo.processInfo.environment
        let toolRoot = URL(fileURLWithPath: try requiredEnvironment("FINITE_GRAPH_TOOL_ROOT", environment))
        let inputRoot = try requiredEnvironment("FINITE_GRAPH_INPUT_ROOT", environment)
        let lock = try decode(PinnedTLCToolchain.self,
            at: root.appendingPathComponent("Verification/FiniteGraph/toolchain.json"))
        guard lock.schema == "TLCReferencePin",
              let archive = lock.java.archives[try normalizedArchitecture()] else {
            throw UpstreamCommandError.invalidToolchain
        }
        let pin = try referencePin(from: lock, javaArchive: archive, toolRoot: toolRoot)
        let tools = try ResolvedTLCToolchain(toolRoot: toolRoot, projectRoot: root, pin: pin)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var batch = CorpusRenderBatch(root: root)
        var failures = 0
        for declaration in selected {
            do {
                let supplementalJar = try referenceSupplement(for: declaration, projectRoot: root, toolsRoot: toolRoot)
                let reference = try TLCProcessRequest.declaredBundle(
                    root: inputPath(declaration.module, within: inputRoot),
                    configuration: inputPath(declaration.configuration, within: inputRoot),
                    imports: try declaration.imports.map { try inputPath($0, within: inputRoot) },
                    dependencies: declaration.dependencies.enumerated().map { index, edge in
                        .init(importingModule: edge.importingModule,
                              importedModule: edge.importedModule,
                              structuralPath: [declaration.id, "dependencies", String(index)])
                    })
                if let assumption = try declaration.resolveAssumptionScenario() {
                    guard generatedOracle == nil else { throw UpstreamCommandError.usage }
                    guard let expected = declaration.assumptionExpectation else {
                        throw EvidenceFormatError.invalidField(record: declaration.id, field: "assumption expectation")
                    }
                    let report = try AssumptionValidationEvidence.compareUpstream(
                        id: declaration.id, scenario: assumption, reference: reference,
                        expectedModuleSHA256: declaration.moduleSHA256,
                        expectedCFGSHA256: declaration.cfgSHA256,
                        expectedVerdict: expected,
                        maximumStates: declaration.exploration.maximumStateLimit,
                        timeout: declaration.timeoutSeconds, tools: tools, pin: pin,
                        to: output.appendingPathComponent(declaration.id), batch: &batch)
                    print("upstream \(declaration.id): \(report.result)")
                    if report.result != .exact { failures += 1 }
                } else if declaration.comparisonMode == .simulation {
                    guard generatedOracle == nil,
                          let scenario = try declaration.resolveScenario(),
                          case .simulation(let traces, let maximumDepth) = scenario.checkingMode else {
                        throw UpstreamTLCParityError.configurationMismatch(declaration.id)
                    }
                    let report = try UpstreamTLCParity.runSampled(
                        id: declaration.id, rendered: declaration.renderModel(in: &batch), reference: reference,
                        expectedModuleSHA256: declaration.moduleSHA256,
                        expectedCFGSHA256: declaration.cfgSHA256,
                        maximumStates: declaration.exploration.maximumStateLimit,
                        timeout: declaration.timeoutSeconds, traces: traces,
                        maximumDepth: maximumDepth, tools: tools, pin: pin,
                        to: output.appendingPathComponent(declaration.id))
                    print("upstream \(declaration.id): \(report.result)")
                    if report.result != .exact { failures += 1 }
                } else {
                    let rendered = try declaration.renderModel(in: &batch)
                    let workspace = output.appendingPathComponent(".generated-spool-" + UUID().uuidString)
                    var prepared: ValidationEvidenceComparison.GeneratedSpool?
                    defer { if arguments.count == 9 { try? FileManager.default.removeItem(at: workspace) } }
                    if arguments.count == 9 {
                        guard let generatedOracle, declaration.comparisonMode != .decisiveCounterexample,
                              let scenario = try declaration.resolveScenario() else { throw UpstreamCommandError.usage }
                        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                        let nativeModel = try renderCorpusValidation(scenario, rendered: batch.render(scenario))
                        let nativeEvidence = URL(fileURLWithPath: arguments[8]).standardizedFileURL
                        prepared = try .init(native: nativeEvidence, oracle: generatedOracle, caseID: declaration.id,
                            maximumStates: declaration.exploration.maximumStateLimit, actions: nativeModel.actions,
                            position: nativeModel.positionProjection, directory: workspace, executable: validationExecutableURL())
                        let comparisons = output.appendingPathComponent("native-comparison")
                        try FileManager.default.createDirectory(at: comparisons, withIntermediateDirectories: false)
                        let native = try ScenarioEvidenceComparison.compare(scenario: scenario, caseID: declaration.id,
                            native: nativeEvidence, oracle: generatedOracle,
                            rendered: nativeModel, to: comparisons.appendingPathComponent(declaration.id),
                            spoolExecutable: validationExecutableURL(), prepared: prepared)
                        print("compare \(declaration.id): \(native.result)")
                        if native.result != .exact { failures += 1 }
                    }
                    let report = try UpstreamTLCParity.run(
                        id: declaration.id, rendered: rendered, reference: reference,
                        expectedModuleSHA256: declaration.moduleSHA256,
                        expectedCFGSHA256: declaration.cfgSHA256,
                        maximumStates: declaration.exploration.maximumStateLimit,
                        timeout: declaration.timeoutSeconds,
                        decisive: declaration.comparisonMode == .decisiveCounterexample,
                        tools: tools, pin: pin, to: output.appendingPathComponent(declaration.id),
                        spoolExecutable: validationExecutableURL(),
                        generatedOracle: generatedOracle, requireOracleMatch: generatedOracle != nil && arguments[5] == "--exact-oracle",
                        prepared: prepared, referenceSupplement: supplementalJar,
                        notCovered: Set(declaration.notCoveredChecks))
                    let notCovered = report.notCovered.map { "; not covered: " + $0.joined(separator: ", ") } ?? ""
                    print("upstream \(declaration.id): \(report.result)\(notCovered)")
                    if report.result != .exact { failures += 1 }
                }
            } catch {
                failures += 1
                writeDiagnostic("upstream \(declaration.id): \(error)\n")
            }
        }
        exit(failures == 0 ? 0 : 2)
    } catch {
        writeDiagnostic("upstream: \(error)\n")
        exit(2)
    }
}

private func referenceSupplement(for declaration: FiniteGraphManifest.Case, projectRoot: URL,
                                 toolsRoot: URL) throws -> PinnedTLCModuleJar? {
    guard declaration.referenceCommunityModules else { return nil }
    guard declaration.comparisonMode == .exhaustive || declaration.comparisonMode == .decisiveCounterexample else {
        throw ValidationCLIError.invalidManifest("unsupported Community Modules comparison mode for \(declaration.id)")
    }
    return try pinnedReferenceCommunityJar(projectRoot: projectRoot, toolsRoot: toolsRoot)
}
